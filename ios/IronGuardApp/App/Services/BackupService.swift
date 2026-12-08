import BackupCore
import Foundation
import IGCore
import ProtectionCore
import UIKit

/// Encrypted backups (format IGBK v1: AES-256-GCM, key = HKDF(recovery code)).
///
/// Anti-tamper guarantees (enforced by BackupCore.RestorePlanner, tested with shared vectors):
///  - a restore can only EXTEND a lock or ADD layers, never shorten or remove;
///  - "verified protection" days come only from server-signed receipts; edited ones are dropped;
///  - the gambling-free start is the user's own record and is restored as-is (it is self-reported).
/// Backups stay available during a lock: creating or exporting one changes no protection.
struct BackupService {
    static let iCloudFolder = "IronGuard"
    static let keepICloudCopies = 3

    // MARK: recovery code

    static func recoveryCode(createIfMissing: Bool, sync: Bool) -> RecoveryCode? {
        if let d = Keychain.get(.recoveryCode), let s = String(data: d, encoding: .utf8), let c = try? RecoveryCode(parsing: s) { return c }
        guard createIfMissing else { return nil }
        let c = RecoveryCode.generate()
        try? Keychain.set(Data(c.formatted.utf8), .recoveryCode, synchronizable: sync)
        return c
    }

    static func replaceRecoveryCode(sync: Bool) -> RecoveryCode {
        let c = RecoveryCode.generate()
        try? Keychain.set(Data(c.formatted.utf8), .recoveryCode, synchronizable: sync)
        return c
    }

    // MARK: create

    static func payload(from d: AppData, now: Date) -> BackupPayload {
        var images: [String: Data] = [:]
        for g in d.goals { if let f = g.imageFileName, let u = IGShared.imageURL(f), let img = try? Data(contentsOf: u) { images[f] = img } }
        return BackupPayload(
            createdAt: now,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
            deviceID: d.deviceID, goals: d.goals, goalImages: images, journal: d.journal,
            protectionReceipts: d.receipts, lockSessionEnvelope: d.lockEnvelope, lockSessionLocal: d.lockSession,
            selectedLayers: d.selectedLayers, settings: d.settings, achievementsEarned: d.achievementsEarned,
            policyVersion: d.policy?.version, journalEntries: d.journalEntries)
    }

    static func seal(_ d: AppData, code: RecoveryCode, now: Date = .now) throws -> Data {
        let json = try BackupPayload.encoder.encode(payload(from: d, now: now))
        return try BackupCrypto.seal(json: json, code: code)
    }

    /// File for the share sheet / Files export.
    static func exportFile(_ blob: Data, now: Date = .now) throws -> URL {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd-HHmm"; f.locale = Locale(identifier: "en_US_POSIX")
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("IronGuard-\(f.string(from: now)).igbackup")
        try blob.write(to: u, options: [.atomic, .completeFileProtection])
        return u
    }

    /// Automatic iCloud Drive copy (app's ubiquity container; not visible to other apps).
    static func writeICloud(_ blob: Data) async -> Bool {
        await Task.detached(priority: .utility) { () -> Bool in
            guard let root = FileManager.default.url(forUbiquityContainerIdentifier: nil) else { return false }
            let dir = root.appendingPathComponent("Documents").appendingPathComponent(iCloudFolder)
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let fm = FileManager.default
                // rotate latest -> 1 -> 2 (keep a few in case the newest one is damaged)
                for i in stride(from: keepICloudCopies - 1, through: 1, by: -1) {
                    let src = dir.appendingPathComponent(i == 1 ? "latest.igbackup" : "previous-\(i - 1).igbackup")
                    let dst = dir.appendingPathComponent("previous-\(i).igbackup")
                    if fm.fileExists(atPath: src.path) { try? fm.removeItem(at: dst); try? fm.copyItem(at: src, to: dst) }
                }
                try blob.write(to: dir.appendingPathComponent("latest.igbackup"), options: .atomic)
                return true
            } catch { return false }
        }.value
    }

    static func readICloudLatest() async -> Data? {
        await Task.detached(priority: .userInitiated) { () -> Data? in
            guard let root = FileManager.default.url(forUbiquityContainerIdentifier: nil) else { return nil }
            let u = root.appendingPathComponent("Documents").appendingPathComponent(iCloudFolder).appendingPathComponent("latest.igbackup")
            try? FileManager.default.startDownloadingUbiquitousItem(at: u)
            var result: Data?
            NSFileCoordinator().coordinate(readingItemAt: u, options: [], error: nil) { url in result = try? Data(contentsOf: url) }
            return result
        }.value
    }

    // MARK: restore

    enum RestoreError: Error, Equatable { case wrongCode, notABackup, newerFormat, corrupted }

    static func open(_ blob: Data, codeText: String) throws -> BackupPayload {
        let code: RecoveryCode
        do { code = try RecoveryCode(parsing: codeText) } catch { throw RestoreError.wrongCode }
        let json: Data
        do { json = try BackupCrypto.open(blob, code: code) }
        catch BackupCrypto.Failure.notABackup { throw RestoreError.notABackup }
        catch BackupCrypto.Failure.unsupportedVersion { throw RestoreError.newerFormat }
        catch { throw RestoreError.wrongCode }
        guard let p = try? BackupPayload.decoder.decode(BackupPayload.self, from: json), p.schema == BackupPayload.schema else {
            throw RestoreError.corrupted
        }
        return p
    }

    /// Applies a restore plan to local data. Returns notes to show the user.
    static func apply(_ backup: BackupPayload, plan: RestorePlan, to d: inout AppData, now: Date) -> [String] {
        d.lockSession = plan.lock
        if let env = backup.lockSessionEnvelope, plan.lock?.id != nil, d.lockEnvelope == nil { d.lockEnvelope = env }
        d.selectedLayers = plan.layers
        d.goals = plan.goals
        d.journal = plan.journal
        d.journal.restoredFromBackupAt = now
        d.receipts = plan.validReceipts
        d.settings = backup.settings
        d.achievementsEarned.merge(backup.achievementsEarned) { a, b in min(a, b) }
        let existing = Set(d.journalEntries.map(\.id))
        d.journalEntries += backup.journalEntries.filter { !existing.contains($0.id) }
        for (name, data) in backup.goalImages {
            guard name.range(of: #"^[A-Za-z0-9_-]{1,64}\.jpg$"#, options: .regularExpression) != nil,
                  UIImage(data: data) != nil, let u = IGShared.imageURL(name) else { continue }
            IGShared.writeData(data, to: u)
        }
        d.restoredAt = now
        d.onboarded = true
        var notes = plan.notes
        if plan.droppedReceipts > 0 { notes.append("restore.receipts_dropped") }
        if !plan.needsReauthorization.isEmpty { notes.append("restore.reauthorize_layers") }
        return notes
    }
}

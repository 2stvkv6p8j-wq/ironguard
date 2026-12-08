import Foundation
import IGCore
import ProtectionCore
import RecoveryCore
import SavingsCore

/// Everything needed to restore a user's progress after re-signing or reinstalling.
/// Deliberately NOT included: Screen Time passcode, Apple Account data, FamilyControls
/// tokens (opaque and device-bound - the user re-picks apps), device private keys.
public struct BackupPayload: Codable, Sendable {
    public static let schema = "ironguard.backup/1"

    public var schema: String = BackupPayload.schema
    public var createdAt: Date
    public var appVersion: String
    public var deviceID: String?                  // server registration (key itself is not portable)
    public var goals: [SavingsGoal]
    public var goalImages: [String: Data]         // fileName -> JPEG (downscaled)
    public var journal: RecoveryJournal
    public var protectionReceipts: [SignedEnvelope]   // server-signed; the only basis for "verified" stats
    public var lockSessionEnvelope: SignedEnvelope?   // last server-signed session record
    public var lockSessionLocal: LockSession?         // local mirror (can only extend on restore)
    public var selectedLayers: [String]
    public var settings: AppSettingsSnapshot
    public var achievementsEarned: [String: Date]
    public var policyVersion: String?
    public var journalEntries: [JournalEntry]     // private journal (encrypted inside the backup only)

    public init(createdAt: Date, appVersion: String, deviceID: String?, goals: [SavingsGoal], goalImages: [String: Data],
                journal: RecoveryJournal, protectionReceipts: [SignedEnvelope], lockSessionEnvelope: SignedEnvelope?,
                lockSessionLocal: LockSession?, selectedLayers: [String], settings: AppSettingsSnapshot,
                achievementsEarned: [String: Date], policyVersion: String?, journalEntries: [JournalEntry]) {
        self.createdAt = createdAt; self.appVersion = appVersion; self.deviceID = deviceID; self.goals = goals
        self.goalImages = goalImages; self.journal = journal; self.protectionReceipts = protectionReceipts
        self.lockSessionEnvelope = lockSessionEnvelope; self.lockSessionLocal = lockSessionLocal
        self.selectedLayers = selectedLayers; self.settings = settings; self.achievementsEarned = achievementsEarned
        self.policyVersion = policyVersion; self.journalEntries = journalEntries
    }

    public static let encoder: JSONEncoder = {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys]; return e
    }()
    public static let decoder: JSONDecoder = {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d
    }()
}

public struct JournalEntry: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var at: Date
    public var mood: Int        // 1...5
    public var text: String
    public init(id: UUID = UUID(), at: Date, mood: Int, text: String) { self.id = id; self.at = at; self.mood = mood; self.text = text }
}

public struct AppSettingsSnapshot: Codable, Sendable, Hashable {
    public var currency: String = "EUR"
    public var language: String?
    public var savingsReminderHour: Int? = 19
    public var savingsReminderWeekdays: [Int] = [1, 4]   // Sunday=1 ... Saturday=7
    public var behindScheduleAlerts: Bool = true
    public var checkInReminder: Bool = false
    public var hideDetailsOnLockScreen: Bool = true
    public var telemetryOptIn: Bool = false
    public var reduceCelebrations: Bool = false
    public var autoBackupToICloud: Bool = true
    public init() {}
}

/// How a restore is applied. Anti-tamper rules:
/// 1. The lock session can only become stricter (later end, more layers) - LockMerge.
/// 2. "Verified protection" comes only from receipts that verify against the pinned server key.
/// 3. Self-reported data (journey, goals, journal) is restored as-is and marked as restored.
/// 4. Settings that would weaken an active lock (layer selection) are unioned, never reduced.
public struct RestorePlan: Sendable {
    public var lock: LockSession?
    public var layers: [String]
    public var goals: [SavingsGoal]
    public var journal: RecoveryJournal
    public var validReceipts: [SignedEnvelope]
    public var droppedReceipts: Int
    public var needsReauthorization: [ProtectionLayer]
    public var notes: [String]   // localization keys explaining what happened
}

public enum RestorePlanner {
    public static func plan(backup: BackupPayload, localLock: LockSession?, localLayers: [String], localGoals: [SavingsGoal],
                            localJournal: RecoveryJournal, serverLock: LockSession?, serverKeys: [TrustedKey],
                            now: Date) -> RestorePlan {
        var notes: [String] = []
        let signedBackupLock = backup.lockSessionEnvelope.flatMap { try? $0.verified(SessionEnvelopePayload.self, keys: serverKeys).session }
        if backup.lockSessionEnvelope != nil && signedBackupLock == nil { notes.append("restore.lock_signature_invalid") }
        // Unsigned local copies are still accepted: by LockMerge's rules they can only EXTEND a lock.
        let backupLock = signedBackupLock ?? backup.lockSessionLocal
        var lock = LockMerge.merge(local: localLock?.reconciled(at: now), backup: backupLock?.reconciled(at: now),
                                   server: serverLock?.reconciled(at: now))
        // Without a server verdict, a restore must never turn a running local lock off.
        if serverLock == nil, let l = lock, !l.state.isLocked,
           let local = localLock?.reconciled(at: now), local.state.isLocked { lock = local }
        if let l = lock, l.state.isLocked { notes.append("restore.lock_restored") }

        let layers = lock?.state.isLocked == true
            ? Array(Set(localLayers).union(backup.selectedLayers)).sorted()
            : (localLayers.isEmpty ? backup.selectedLayers : localLayers)

        var receipts: [SignedEnvelope] = []
        var dropped = 0
        for r in backup.protectionReceipts {
            if (try? r.verified(ProtectionReceiptPayload.self, keys: serverKeys)) != nil { receipts.append(r) } else { dropped += 1 }
        }
        if dropped > 0 { notes.append("restore.receipts_dropped") }

        // Goals: union by id; for conflicts keep the most recently updated copy.
        var byID = Dictionary(uniqueKeysWithValues: localGoals.map { ($0.id, $0) })
        for g in backup.goals where (byID[g.id]?.updatedAt ?? .distantPast) < g.updatedAt { byID[g.id] = g }

        // Journey: keep the EARLIER start (the user's longer journey) and union episodes.
        var journal = localJournal
        if let b = backup.journal.gamblingFreeSince {
            journal.gamblingFreeSince = min(journal.gamblingFreeSince ?? b, b)
        }
        let known = Set(journal.episodes.map(\.id))
        journal.episodes += backup.journal.episodes.filter { !known.contains($0.id) }
        journal.previousWeeklySpend = journal.previousWeeklySpend ?? backup.journal.previousWeeklySpend
        journal.restoredFromBackupAt = now

        let deviceBound: Set<ProtectionLayer> = [.screenTimeApps, .screenTimeWeb, .installRestriction,
                                                 .removalRestriction, .urlFilter, .dns, .safari]
        let reauth = layers.compactMap(ProtectionLayer.init(rawValue:)).filter { deviceBound.contains($0) }
        return RestorePlan(lock: lock, layers: layers, goals: byID.values.sorted { $0.createdDay < $1.createdDay },
                           journal: journal, validReceipts: receipts, droppedReceipts: dropped,
                           needsReauthorization: reauth, notes: notes)
    }
}

public struct SessionEnvelopePayload: Codable, Sendable {
    public let session: LockSession?
    public let server_time: Double
}

import BackupCore
import Foundation
import IGCore
import ProtectionCore
import RecoveryCore
import SavingsCore

/// Everything the app persists locally. One JSON document, written atomically with file
/// protection. Extensions never read this file (they read the App Group mirrors instead).
struct AppData: Codable, Sendable {
    var schema = 1
    var onboarded = false
    var deviceID: String?

    // Protection
    var lockSession: LockSession?
    var lockEnvelope: SignedEnvelope?          // last server-signed session document
    var selectedLayers: [String] = []
    var layerStates: [LayerState] = []
    var policy: PolicyStatus?
    var time = TimeAuthority()
    var receipts: [SignedEnvelope] = []        // server-signed daily health receipts
    var interruptions: [Interruption] = []
    var lastAliveAt: Date?
    var financialChecklist: [String: Bool] = [:]
    var guardianPaired = false
    var labTestsPassed = 0
    var locksCompleted = 0
    var longestLockDays = 0
    var dnsAlwaysOn = false
    var cleanedSessionID: String?           // lock whose settings were already removed
    var hideGoalOnShield = false

    // Savings
    var goals: [SavingsGoal] = []

    // Journey
    var journal = RecoveryJournal()
    var journalEntries: [JournalEntry] = []
    var breathingSessions = 0
    var achievementsEarned: [String: Date] = [:]

    // Settings & continuity
    var settings = AppSettingsSnapshot()
    var lastBackupAt: Date?
    var lastICloudBackupAt: Date?
    var backupCreated = false
    var restoredAt: Date?

    enum CodingKeys: String, CodingKey { case schema, onboarded, deviceID, lockSession, lockEnvelope, selectedLayers, layerStates, policy, time, receipts, interruptions, lastAliveAt, financialChecklist, guardianPaired, labTestsPassed, locksCompleted, longestLockDays, dnsAlwaysOn, cleanedSessionID, hideGoalOnShield, goals, journal, journalEntries, breathingSessions, achievementsEarned, settings, lastBackupAt, lastICloudBackupAt, backupCreated, restoredAt }

    init() {}

    /// Tolerant decoding: fields added in later versions fall back to their defaults, so an
    /// app update never discards a user's data.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppData()
        self.schema = (try? c.decodeIfPresent(type(of: d.schema), forKey: .schema)) ?? d.schema
        self.onboarded = (try? c.decodeIfPresent(type(of: d.onboarded), forKey: .onboarded)) ?? d.onboarded
        self.deviceID = (try? c.decodeIfPresent(type(of: d.deviceID), forKey: .deviceID)) ?? d.deviceID
        self.lockSession = (try? c.decodeIfPresent(type(of: d.lockSession), forKey: .lockSession)) ?? d.lockSession
        self.lockEnvelope = (try? c.decodeIfPresent(type(of: d.lockEnvelope), forKey: .lockEnvelope)) ?? d.lockEnvelope
        self.selectedLayers = (try? c.decodeIfPresent(type(of: d.selectedLayers), forKey: .selectedLayers)) ?? d.selectedLayers
        self.layerStates = (try? c.decodeIfPresent(type(of: d.layerStates), forKey: .layerStates)) ?? d.layerStates
        self.policy = (try? c.decodeIfPresent(type(of: d.policy), forKey: .policy)) ?? d.policy
        self.time = (try? c.decodeIfPresent(type(of: d.time), forKey: .time)) ?? d.time
        self.receipts = (try? c.decodeIfPresent(type(of: d.receipts), forKey: .receipts)) ?? d.receipts
        self.interruptions = (try? c.decodeIfPresent(type(of: d.interruptions), forKey: .interruptions)) ?? d.interruptions
        self.lastAliveAt = (try? c.decodeIfPresent(type(of: d.lastAliveAt), forKey: .lastAliveAt)) ?? d.lastAliveAt
        self.financialChecklist = (try? c.decodeIfPresent(type(of: d.financialChecklist), forKey: .financialChecklist)) ?? d.financialChecklist
        self.guardianPaired = (try? c.decodeIfPresent(type(of: d.guardianPaired), forKey: .guardianPaired)) ?? d.guardianPaired
        self.labTestsPassed = (try? c.decodeIfPresent(type(of: d.labTestsPassed), forKey: .labTestsPassed)) ?? d.labTestsPassed
        self.locksCompleted = (try? c.decodeIfPresent(type(of: d.locksCompleted), forKey: .locksCompleted)) ?? d.locksCompleted
        self.longestLockDays = (try? c.decodeIfPresent(type(of: d.longestLockDays), forKey: .longestLockDays)) ?? d.longestLockDays
        self.dnsAlwaysOn = (try? c.decodeIfPresent(type(of: d.dnsAlwaysOn), forKey: .dnsAlwaysOn)) ?? d.dnsAlwaysOn
        self.cleanedSessionID = (try? c.decodeIfPresent(type(of: d.cleanedSessionID), forKey: .cleanedSessionID)) ?? d.cleanedSessionID
        self.hideGoalOnShield = (try? c.decodeIfPresent(type(of: d.hideGoalOnShield), forKey: .hideGoalOnShield)) ?? d.hideGoalOnShield
        self.goals = (try? c.decodeIfPresent(type(of: d.goals), forKey: .goals)) ?? d.goals
        self.journal = (try? c.decodeIfPresent(type(of: d.journal), forKey: .journal)) ?? d.journal
        self.journalEntries = (try? c.decodeIfPresent(type(of: d.journalEntries), forKey: .journalEntries)) ?? d.journalEntries
        self.breathingSessions = (try? c.decodeIfPresent(type(of: d.breathingSessions), forKey: .breathingSessions)) ?? d.breathingSessions
        self.achievementsEarned = (try? c.decodeIfPresent(type(of: d.achievementsEarned), forKey: .achievementsEarned)) ?? d.achievementsEarned
        self.settings = (try? c.decodeIfPresent(type(of: d.settings), forKey: .settings)) ?? d.settings
        self.lastBackupAt = (try? c.decodeIfPresent(type(of: d.lastBackupAt), forKey: .lastBackupAt)) ?? d.lastBackupAt
        self.lastICloudBackupAt = (try? c.decodeIfPresent(type(of: d.lastICloudBackupAt), forKey: .lastICloudBackupAt)) ?? d.lastICloudBackupAt
        self.backupCreated = (try? c.decodeIfPresent(type(of: d.backupCreated), forKey: .backupCreated)) ?? d.backupCreated
        self.restoredAt = (try? c.decodeIfPresent(type(of: d.restoredAt), forKey: .restoredAt)) ?? d.restoredAt
    }
}

/// A period where IronGuard could not confirm protection. Recorded for honesty; it NEVER
/// changes the self-reported gambling-free streak.
struct Interruption: Codable, Sendable, Hashable, Identifiable {
    enum Kind: String, Codable, Sendable { case appNotRunning, reinstall, layerFailed, signingExpired, clockAnomaly }
    var id = UUID()
    var kind: Kind
    var from: Date
    var to: Date?
    var layer: String?
}

enum Persistence {
    static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("ironguard.json")
    }

    static func load() -> AppData? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return try? BackupPayload.decoder.decode(AppData.self, from: d)
    }

    static func save(_ data: AppData) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let d = try BackupPayload.encoder.encode(data)
            try d.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            // Disk full or similar: keep running from memory; the next save retries.
        }
    }
}

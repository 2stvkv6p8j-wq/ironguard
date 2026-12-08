import Foundation
import IGCore

/// Deterministic, non-monetary achievements. No randomness, no loot, no streak
/// "repairs" for sale, nothing that penalises a lapse. Achievements celebrate
/// deliberate actions and milestones - never app opens or blocked-request counts.
public struct Achievement: Identifiable, Hashable, Sendable {
    public enum Family: String, Sendable { case journey, protection, savings, care }
    public let id: String
    public let family: Family
    public let icon: String          // IronGuard icon asset name
    public let titleKey: String      // localization keys
    public let bodyKey: String
}

public struct AchievementInputs: Sendable {
    public var gamblingFreeDays: Int
    public var longestGamblingFreeDays: Int
    public var verifiedProtectionLongest: Int
    public var completedLabTests: Int
    public var locksCompleted: Int
    public var longestLockDays: Int
    public var goalsCreated: Int
    public var goalsCompleted: Int
    public var savingStreakLongestWeeks: Int
    public var savingsMilestonesReached: Int       // count of reached 25/50/75/100 milestones
    public var financialChecklistDone: Int
    public var breathingSessions: Int
    public var backupCreated: Bool

    public init(gamblingFreeDays: Int = 0, longestGamblingFreeDays: Int = 0, verifiedProtectionLongest: Int = 0,
                completedLabTests: Int = 0, locksCompleted: Int = 0, longestLockDays: Int = 0, goalsCreated: Int = 0,
                goalsCompleted: Int = 0, savingStreakLongestWeeks: Int = 0, savingsMilestonesReached: Int = 0,
                financialChecklistDone: Int = 0, breathingSessions: Int = 0, backupCreated: Bool = false) {
        self.gamblingFreeDays = gamblingFreeDays; self.longestGamblingFreeDays = longestGamblingFreeDays
        self.verifiedProtectionLongest = verifiedProtectionLongest; self.completedLabTests = completedLabTests
        self.locksCompleted = locksCompleted; self.longestLockDays = longestLockDays; self.goalsCreated = goalsCreated
        self.goalsCompleted = goalsCompleted; self.savingStreakLongestWeeks = savingStreakLongestWeeks
        self.savingsMilestonesReached = savingsMilestonesReached; self.financialChecklistDone = financialChecklistDone
        self.breathingSessions = breathingSessions; self.backupCreated = backupCreated
    }
}

public enum AchievementCatalog {
    private static func a(_ id: String, _ f: Achievement.Family, _ icon: String) -> Achievement {
        Achievement(id: id, family: f, icon: icon, titleKey: "ach.\(id).title", bodyKey: "ach.\(id).body")
    }

    /// Earned once, kept forever (uses LONGEST values, so an episode never takes one away).
    public static func earned(_ i: AchievementInputs) -> [Achievement] {
        var out: [Achievement] = []
        for d in RecoveryEngine.milestoneDays where i.longestGamblingFreeDays >= d {
            out.append(a("free_\(d)d", .journey, "badge.sunrise"))
        }
        if i.locksCompleted >= 1 { out.append(a("first_lock", .protection, "badge.shield")) }
        if i.longestLockDays >= 30 { out.append(a("lock_30", .protection, "badge.shield.star")) }
        if i.verifiedProtectionLongest >= 7 { out.append(a("verified_week", .protection, "badge.check.week")) }
        if i.verifiedProtectionLongest >= 30 { out.append(a("verified_month", .protection, "badge.check.month")) }
        if i.completedLabTests >= 1 { out.append(a("lab_scientist", .protection, "badge.flask")) }
        if i.financialChecklistDone >= 3 { out.append(a("money_walls", .protection, "badge.vault")) }
        if i.goalsCreated >= 1 { out.append(a("first_goal", .savings, "badge.target")) }
        if i.savingsMilestonesReached >= 1 { out.append(a("first_quarter", .savings, "badge.stack")) }
        if i.goalsCompleted >= 1 { out.append(a("goal_complete", .savings, "badge.trophy")) }
        if i.savingStreakLongestWeeks >= 4 { out.append(a("habit_month", .savings, "badge.calendar")) }
        if i.savingStreakLongestWeeks >= 12 { out.append(a("habit_quarter", .savings, "badge.calendar.star")) }
        if i.breathingSessions >= 1 { out.append(a("first_breath", .care, "badge.leaf")) }
        if i.backupCreated { out.append(a("safe_keeper", .care, "badge.key")) }
        return out
    }
}

/// Mascot lines are chosen deterministically from state (not random, not variable reward).
public enum MascotMessage {
    public enum Mood: String, Sendable { case welcome, proud, calm, concerned, celebrating, resting }

    public static func pick(gamblingFreeDays: Int?, protectionHealthy: Bool, justReachedMilestone: Bool,
                            goalProgressX100: Int?, hourOfDay: Int) -> (Mood, String) {
        if justReachedMilestone { return (.celebrating, "mascot.milestone") }
        if !protectionHealthy { return (.concerned, "mascot.repair") }
        if let p = goalProgressX100, p >= 5_000, p < 10_000 { return (.proud, "mascot.goal_halfway") }
        if let d = gamblingFreeDays, d == 0 { return (.calm, "mascot.fresh_start") }
        if hourOfDay >= 22 || hourOfDay < 6 { return (.resting, "mascot.night") }
        if let d = gamblingFreeDays { return (.proud, d < 7 ? "mascot.early_days" : "mascot.steady") }
        return (.welcome, "mascot.hello")
    }
}

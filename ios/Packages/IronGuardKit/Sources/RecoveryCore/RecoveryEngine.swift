import Foundation
import IGCore

/// Self-reported gambling-free journey. Two streaks are kept strictly apart:
///  * gambling-free time: from the user's own start date; only a user-reported
///    episode restarts it. A BLOCKED attempt never resets it (the barrier worked).
///  * verified protection: days with a server-signed health receipt in which all
///    required layers were verified. Certificate expiry or reinstall can interrupt
///    THIS streak (shown as "could not verify"), never the gambling-free one.
public struct RecoveryJournal: Codable, Sendable, Hashable {
    public struct Episode: Codable, Sendable, Hashable, Identifiable {
        public var id: UUID
        public var at: Date
        public var note: String?   // local only, never uploaded
        public init(id: UUID = UUID(), at: Date, note: String? = nil) { self.id = id; self.at = at; self.note = note }
    }

    public var gamblingFreeSince: Date?
    public var episodes: [Episode]
    public var previousWeeklySpend: Money?        // optional, for clearly-labelled estimates only
    public var restoredFromBackupAt: Date?        // shown in history for transparency

    public init(gamblingFreeSince: Date? = nil, episodes: [Episode] = [], previousWeeklySpend: Money? = nil) {
        self.gamblingFreeSince = gamblingFreeSince; self.episodes = episodes; self.previousWeeklySpend = previousWeeklySpend
    }
}

public struct GamblingFreeSummary: Equatable, Sendable {
    public var currentSeconds: Int
    public var days: Int, hours: Int, minutes: Int
    public var longestSeconds: Int
    public var episodeCount: Int
    public var currentStart: Date
}

public enum RecoveryEngine {
    public static func summary(_ j: RecoveryJournal, now: Date) -> GamblingFreeSummary? {
        guard let start = j.gamblingFreeSince else { return nil }
        let s = Int(start.timeIntervalSince1970), n = Int(now.timeIntervalSince1970)
        let marks = ([s] + j.episodes.map { Int($0.at.timeIntervalSince1970) }.filter { $0 >= s && $0 <= n }).sorted()
        let ends = Array(marks.dropFirst()) + [n]
        let longest = zip(marks, ends).map { $1 - $0 }.max() ?? 0
        let cur = max(0, n - marks.last!)
        return GamblingFreeSummary(currentSeconds: cur, days: cur / 86_400, hours: (cur % 86_400) / 3_600,
                                   minutes: (cur % 3_600) / 60, longestSeconds: longest,
                                   episodeCount: marks.count - 1,
                                   currentStart: Date(timeIntervalSince1970: TimeInterval(marks.last!)))
    }

    public static let milestoneDays = [1, 3, 7, 14, 30, 60, 90, 180, 365, 730, 1095]

    public static func nextMilestone(after days: Int) -> Int? { milestoneDays.first { $0 > days } }

    /// ESTIMATE only, labelled as such in UI: the user's own past weekly spend x weeks free.
    public static func moneyNotGambledEstimate(_ j: RecoveryJournal, now: Date) -> Money? {
        guard let w = j.previousWeeklySpend, let s = summary(j, now: now) else { return nil }
        return Money(minorUnits: w.minorUnits * s.currentSeconds / (7 * 86_400), currency: w.currency)
    }
}

// MARK: - Verified protection

public struct ProtectionReceiptPayload: Codable, Sendable, Hashable {
    public let kind: String
    public let device_id: String
    public let issued_at: Double
    public let utc_day: Int
    public let layers: [String: String]
    public let session_id: String?
}

public enum ProtectionStats {
    /// UTC days on which every required layer was verified, from receipts that verify
    /// against the pinned server key. Anything else is ignored for "verified" stats.
    public static func verifiedDays(_ receipts: [SignedEnvelope], keys: [TrustedKey], required: Set<String>) -> Set<Int> {
        var out = Set<Int>()
        for r in receipts {
            guard let p = try? r.verified(ProtectionReceiptPayload.self, keys: keys), p.kind == "health_receipt" else { continue }
            if required.allSatisfy({ p.layers[$0] == "verified" }) { out.insert(p.utc_day) }
        }
        return out
    }

    public struct Streak: Equatable, Sendable { public var currentDays: Int; public var longestDays: Int }

    public static func streak(_ days: Set<Int>, today: Int) -> Streak {
        var d = days.contains(today) ? today : today - 1
        var cur = 0
        while days.contains(d) { cur += 1; d -= 1 }
        var longest = 0, run = 0
        var prev: Int?
        for x in days.sorted() {
            run = (prev != nil && x == prev! + 1) ? run + 1 : 1
            longest = max(longest, run); prev = x
        }
        return Streak(currentDays: cur, longestDays: longest)
    }

    public struct Uptime: Equatable, Sendable {
        public var x100: Int
        public var gaps: [ClosedRange<Int>]
    }

    public static func uptime(verified: Set<Int>, sessionDays: [Int]) -> Uptime {
        let sd = Array(Set(sessionDays)).sorted()
        guard !sd.isEmpty else { return Uptime(x100: 0, gaps: []) }
        let ok = sd.filter { verified.contains($0) }.count
        var gaps: [ClosedRange<Int>] = []
        var start: Int?
        for d in sd {
            if !verified.contains(d) && start == nil { start = d }
            if verified.contains(d), let s = start { gaps.append(s...(d - 1)); start = nil }
        }
        if let s = start { gaps.append(s...sd.last!) }
        return Uptime(x100: ok * 10_000 / sd.count, gaps: gaps)
    }
}

// MARK: - Calendar

public struct RecoveryDayStatus: Equatable, Sendable {
    public enum Protection: Sendable, Equatable { case verified, notVerified, noLock }
    public var day: CalendarDay
    public var gamblingFree: Bool?        // nil = before the journey started / future
    public var episode: Bool
    public var protection: Protection
    public var savedAmount: Int           // net deposits across goals that day
}

public enum RecoveryCalendar {
    public static func month(year: Int, month: Int, journal: RecoveryJournal, timeZone: TimeZone,
                             verifiedUTCDays: Set<Int>, lockedDays: Set<Int>, deposits: [CalendarDay: Int],
                             today: CalendarDay) -> [RecoveryDayStatus] {
        let first = CalendarDay(year: year, month: month, day: 1)
        let count = CalendarDay.daysInMonth(year: year, month: month)
        let startDay = journal.gamblingFreeSince.map { CalendarDay(date: $0, timeZone: timeZone) }
        let episodeDays = Set(journal.episodes.map { CalendarDay(date: $0.at, timeZone: timeZone) })
        return (0..<count).map { i in
            let d = first + i
            let future = d > today
            let gf: Bool? = (future || startDay == nil || d < startDay!) ? nil : !episodeDays.contains(d)
            // receipts are keyed by UTC day; local-day mapping uses the UTC day containing local noon
            let utcNoon = CalendarDay.utc(d.startDate(in: timeZone).addingTimeInterval(12 * 3600)).index
            let prot: RecoveryDayStatus.Protection = !lockedDays.contains(utcNoon) ? .noLock
                : (verifiedUTCDays.contains(utcNoon) ? .verified : .notVerified)
            return RecoveryDayStatus(day: d, gamblingFree: gf, episode: episodeDays.contains(d),
                                     protection: future ? .noLock : prot, savedAmount: deposits[d] ?? 0)
        }
    }
}

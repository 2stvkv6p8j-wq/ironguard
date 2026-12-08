import Foundation

/// A civil calendar day, stored as days since 1970-01-01 (proleptic Gregorian).
/// Conversion uses Howard Hinnant's civil-from-days algorithm, so results do not
/// depend on `Calendar` settings and match the Python reference exactly.
public struct CalendarDay: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let index: Int

    public init(index: Int) { self.index = index }

    public init(year: Int, month: Int, day: Int) {
        let y = month <= 2 ? year - 1 : year
        let era = IntMath.floorDiv(y, 400)
        let yoe = y - era * 400
        let mp = (month + 9) % 12
        let doy = (153 * mp + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        index = era * 146_097 + doe - 719_468
    }

    public init?(iso: String) {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        self.init(year: parts[0], month: parts[1], day: parts[2])
        let c = civil // rejects impossible dates such as 2026-02-30
        guard c.year == parts[0], c.month == parts[1], c.day == parts[2] else { return nil }
    }

    /// The local calendar day that contains `date` in `timeZone`.
    public init(date: Date, timeZone: TimeZone) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year!, month: c.month!, day: c.day!)
    }

    public var civil: (year: Int, month: Int, day: Int) {
        let z = index + 719_468
        let era = IntMath.floorDiv(z, 146_097)
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, d)
    }

    public var iso: String {
        let c = civil
        return String(format: "%04d-%02d-%02d", c.year, c.month, c.day)
    }

    public var description: String { iso }

    public static func daysInMonth(year: Int, month: Int) -> Int {
        let next = month == 12 ? CalendarDay(year: year + 1, month: 1, day: 1) : CalendarDay(year: year, month: month + 1, day: 1)
        return next.index - CalendarDay(year: year, month: month, day: 1).index
    }

    /// ISO week bucket (weeks start Monday). 1970-01-01 was a Thursday.
    public var weekIndex: Int { IntMath.floorDiv(index + 3, 7) }

    public static func + (lhs: CalendarDay, rhs: Int) -> CalendarDay { CalendarDay(index: lhs.index + rhs) }
    public static func - (lhs: CalendarDay, rhs: Int) -> CalendarDay { CalendarDay(index: lhs.index - rhs) }
    public static func - (lhs: CalendarDay, rhs: CalendarDay) -> Int { lhs.index - rhs.index }
    public static func < (lhs: CalendarDay, rhs: CalendarDay) -> Bool { lhs.index < rhs.index }

    /// Start of this day in `timeZone` (handles DST: uses the calendar, not 86 400 s arithmetic).
    public func startDate(in timeZone: TimeZone) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = civil
        return cal.date(from: DateComponents(year: c.year, month: c.month, day: c.day))!
    }

    public static func utc(_ date: Date) -> CalendarDay {
        CalendarDay(index: Int((date.timeIntervalSince1970 / 86_400).rounded(.down)))
    }
}

public enum IntMath {
    /// Floor division (Python `//`), correct for negative operands.
    @inlinable public static func floorDiv(_ a: Int, _ b: Int) -> Int {
        let q = a / b
        return (a % b != 0 && ((a < 0) != (b < 0))) ? q - 1 : q
    }

    @inlinable public static func ceilDiv(_ a: Int, _ b: Int) -> Int { -floorDiv(-a, b) }

    /// floor(x + 0.5), matching the Python reference's half-up rounding.
    @inlinable public static func roundHalfUp(_ x: Double) -> Int { Int((x + 0.5).rounded(.down)) }
}

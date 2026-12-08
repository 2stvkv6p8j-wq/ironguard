import Foundation
import IGCore

public struct SavingsTransaction: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var day: CalendarDay
    /// Positive = deposit, negative = withdrawal (minor units of the goal's currency).
    public var amount: Int
    public var note: String?
    public var createdAt: Date

    public init(id: UUID = UUID(), day: CalendarDay, amount: Int, note: String? = nil, createdAt: Date = .now) {
        self.id = id; self.day = day; self.amount = amount; self.note = note; self.createdAt = createdAt
    }
}

public struct ExpectedIncome: Codable, Sendable, Hashable, Identifiable {
    public enum Recurrence: String, Codable, Sendable, CaseIterable { case none, weekly, biweekly, monthly }

    public var id: UUID
    public var label: String
    public var amount: Int               // per occurrence
    public var firstDay: CalendarDay
    public var recurrence: Recurrence
    public var allocationPercent: Int    // share of this income the user plans to save toward the goal
    public var endDay: CalendarDay?

    public init(id: UUID = UUID(), label: String, amount: Int, firstDay: CalendarDay, recurrence: Recurrence,
                allocationPercent: Int, endDay: CalendarDay? = nil) {
        self.id = id; self.label = label; self.amount = amount; self.firstDay = firstDay
        self.recurrence = recurrence; self.allocationPercent = min(100, max(0, allocationPercent)); self.endDay = endDay
    }

    /// Occurrence days d with after < d <= until (mirrors `Income.occurrences`).
    public func occurrences(after: CalendarDay, until: CalendarDay) -> [CalendarDay] {
        var out: [CalendarDay] = []
        switch recurrence {
        case .none:
            if after < firstDay && firstDay <= until { out.append(firstDay) }
        case .weekly, .biweekly:
            let step = recurrence == .weekly ? 7 : 14
            var d = firstDay.index
            if d <= after.index { d += (IntMath.floorDiv(after.index - d, step) + 1) * step }
            while d <= until.index && (endDay == nil || d <= endDay!.index) {
                out.append(CalendarDay(index: d)); d += step
            }
        case .monthly:
            let base = firstDay.civil
            var k = 0
            while true {
                let total = base.month - 1 + k
                let yy = base.year + IntMath.floorDiv(total, 12)
                let mm = total - IntMath.floorDiv(total, 12) * 12 + 1
                let dd = min(base.day, CalendarDay.daysInMonth(year: yy, month: mm))
                let d = CalendarDay(year: yy, month: mm, day: dd)
                if d > until || (endDay != nil && d > endDay!) { return out }
                if d > after { out.append(d) }
                k += 1
            }
        }
        return out
    }

    public func planned(after: CalendarDay, until: CalendarDay) -> Int {
        occurrences(after: after, until: until).count * (amount * allocationPercent / 100)
    }
}

public struct SavingsGoal: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    public var currency: String
    public var target: Int
    public var startingBalance: Int
    public var createdDay: CalendarDay
    public var deadline: CalendarDay?
    public var imageFileName: String?    // stored in the App Group container (shown on shield screens)
    public var symbol: String            // fallback IronGuard icon name
    public var transactions: [SavingsTransaction]
    public var incomes: [ExpectedIncome]
    public var archived: Bool
    public var updatedAt: Date

    public init(id: UUID = UUID(), name: String, currency: String = "EUR", target: Int, startingBalance: Int = 0,
                createdDay: CalendarDay, deadline: CalendarDay? = nil, imageFileName: String? = nil,
                symbol: String = "goal.star", transactions: [SavingsTransaction] = [], incomes: [ExpectedIncome] = [],
                archived: Bool = false, updatedAt: Date = .now) {
        self.id = id; self.name = name; self.currency = currency; self.target = target
        self.startingBalance = startingBalance; self.createdDay = createdDay; self.deadline = deadline
        self.imageFileName = imageFileName; self.symbol = symbol; self.transactions = transactions
        self.incomes = incomes; self.archived = archived; self.updatedAt = updatedAt
    }

    public enum ValidationError: Error, Equatable { case emptyName, targetNotPositive, targetTooLarge, deadlineBeforeCreation, startingNegative }

    public func validate() throws {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw ValidationError.emptyName }
        if target <= 0 { throw ValidationError.targetNotPositive }
        if target > Money.maxMinorUnits { throw ValidationError.targetTooLarge }
        if startingBalance < 0 { throw ValidationError.startingNegative }
        if let d = deadline, d <= createdDay { throw ValidationError.deadlineBeforeCreation }
    }

    public func balance(on day: CalendarDay) -> Int {
        startingBalance + transactions.lazy.filter { $0.day <= day }.reduce(0) { $0 + $1.amount }
    }

    /// Withdrawals cannot take the balance below zero on that day.
    public func canWithdraw(_ amount: Int, on day: CalendarDay) -> Bool { amount > 0 && balance(on: day) >= amount }
}

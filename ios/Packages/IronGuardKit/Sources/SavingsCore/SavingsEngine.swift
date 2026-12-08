import Foundation
import IGCore

/// All savings maths. Pure and deterministic; mirrors tests/reference/igref.py and is
/// checked against tests/fixtures/savings_vectors.json.
public struct SavingsSummary: Equatable, Sendable {
    public var balance: Int
    public var remaining: Int
    public var percentX100: Int
    public var completed: Bool
    // requirement from today (recalculated on every change)
    public var daysLeft: Int?
    public var plannedIncomeUntilDeadline: Int?
    public var requiredDaily: Int?
    public var requiredWeekly: Int?
    public var requiredMonthly: Int?
    // schedule
    public var plannedBalance: Int?
    public var aheadCents: Int?
    public var aheadDaysX10: Int?
    // habit-based prediction
    public var observedDailyRate: Int?
    public var predictedCompletion: CalendarDay?
    public var hasPrediction: Bool       // false when < 7 days of history
}

public enum SavingsEngine {
    public static let observationWindow = 30
    public static let minimumObservedDays = 7
    public static let simulationHorizon = 3650

    public static func summary(_ g: SavingsGoal, today: CalendarDay, window: Int = observationWindow) -> SavingsSummary {
        let bal = g.balance(on: today)
        let remaining = max(0, g.target - bal)
        var s = SavingsSummary(balance: bal, remaining: remaining,
                               percentX100: g.target > 0 ? min(10_000, IntMath.floorDiv(bal * 10_000, g.target)) : 0,
                               completed: bal >= g.target, hasPrediction: false)
        if let deadline = g.deadline, remaining > 0 {
            let daysLeft = max(1, deadline - today)
            let income = g.incomes.reduce(0) { $0 + $1.planned(after: today, until: deadline) }
            let need = max(0, remaining - income)
            s.daysLeft = daysLeft
            s.plannedIncomeUntilDeadline = income
            s.requiredDaily = IntMath.ceilDiv(need, daysLeft)
            s.requiredWeekly = daysLeft >= 7 ? IntMath.ceilDiv(need * 7, daysLeft) : need
            s.requiredMonthly = daysLeft <= 30 ? need : IntMath.ceilDiv(need * 30_436_875, daysLeft * 1_000_000)
        }
        if let deadline = g.deadline, deadline > g.createdDay {
            let span = deadline - g.createdDay
            let elapsed = min(max(0, today - g.createdDay), span)
            let planned = g.startingBalance + IntMath.floorDiv((g.target - g.startingBalance) * elapsed, span)
            let ahead = bal - planned
            let denom = g.target - g.startingBalance
            s.plannedBalance = planned
            s.aheadCents = ahead
            s.aheadDaysX10 = denom > 0 ? IntMath.floorDiv(2 * ahead * span * 10 + denom, 2 * denom) : 0
        }
        let start = max(g.createdDay, today - window)
        let observed = today - start
        if observed >= minimumObservedDays {
            let delta = bal - g.balance(on: start)
            let rate = Double(delta) / Double(observed)
            s.observedDailyRate = IntMath.roundHalfUp(rate)
            s.hasPrediction = true
            s.predictedCompletion = remaining == 0 ? today : simulate(g, today: today, balance: bal, rate: rate)
        }
        return s
    }

    static func simulate(_ g: SavingsGoal, today: CalendarDay, balance: Int, rate: Double) -> CalendarDay? {
        var acc = Double(balance)
        let r = max(rate, 0)
        for k in 1...simulationHorizon {
            let d = today + k
            acc += r
            acc += Double(g.incomes.reduce(0) { $0 + $1.planned(after: d - 1, until: d) })
            if acc >= Double(g.target) { return d }
        }
        return nil
    }

    /// Daily projected balance for charts (habit rate + planned income).
    public static func projection(_ g: SavingsGoal, today: CalendarDay, days: Int, rate: Double) -> [Int] {
        var acc = Double(g.balance(on: today))
        let r = max(rate, 0)
        return (1...max(1, days)).map { k in
            let d = today + k
            acc += r
            acc += Double(g.incomes.reduce(0) { $0 + $1.planned(after: d - 1, until: d) })
            return IntMath.roundHalfUp(acc)
        }
    }

    /// Daily balance history (for the area chart), from creation to `today`.
    public static func history(_ g: SavingsGoal, through today: CalendarDay) -> [(CalendarDay, Int)] {
        guard today >= g.createdDay else { return [] }
        var byDay: [Int: Int] = [:]
        for t in g.transactions { byDay[t.day.index, default: 0] += t.amount }
        var bal = g.startingBalance + g.transactions.filter { $0.day < g.createdDay }.reduce(0) { $0 + $1.amount }
        return (g.createdDay.index...today.index).map { i in
            bal += i >= g.createdDay.index ? (byDay[i] ?? 0) : 0
            return (CalendarDay(index: i), bal)
        }
    }

    public static let milestonePercents = [10, 25, 50, 75, 100]

    public static func milestones(_ g: SavingsGoal) -> [Int: CalendarDay?] {
        var events = [(g.createdDay.index, 0)] + g.transactions.map { ($0.day.index, $0.amount) }
        events.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 } // same order as Python tuple sort
        var out: [Int: CalendarDay?] = [:]
        for p in milestonePercents {
            let threshold = IntMath.ceilDiv(g.target * p, 100)
            var bal = g.startingBalance
            var hit: Int? = bal >= threshold ? g.createdDay.index : nil
            if hit == nil {
                for (d, a) in events {
                    bal += a
                    if bal >= threshold { hit = d; break }
                }
            }
            out[p] = hit.map(CalendarDay.init(index:))
        }
        return out
    }

    public struct Streak: Equatable, Sendable { public var currentWeeks: Int; public var longestWeeks: Int; public var thisWeekCounted: Bool }

    /// Weekly saving streak: a week counts when its net deposits are positive. Weekly (not
    /// daily) on purpose: it rewards a sustainable habit without daily compulsion, and the
    /// in-progress week never breaks a streak.
    public static func streak(_ txs: [SavingsTransaction], today: CalendarDay) -> Streak {
        var net: [Int: Int] = [:]
        for t in txs where t.day <= today { net[t.day.weekIndex, default: 0] += t.amount }
        let good = Set(net.filter { $0.value > 0 }.map(\.key))
        let cur = today.weekIndex
        var w = good.contains(cur) ? cur : cur - 1
        var current = 0
        while good.contains(w) { current += 1; w -= 1 }
        var longest = 0, run = 0
        var prev: Int?
        for wk in good.sorted() {
            run = (prev != nil && wk == prev! + 1) ? run + 1 : 1
            longest = max(longest, run); prev = wk
        }
        return Streak(currentWeeks: current, longestWeeks: longest, thisWeekCounted: good.contains(cur))
    }

    public struct Statistics: Equatable, Sendable {
        public var totalDeposited: Int
        public var totalWithdrawn: Int
        public var averageDepositPerActiveWeek: Int
        public var averageNetPerMonth: Int
        public var depositCount: Int
    }

    public static func statistics(_ g: SavingsGoal, today: CalendarDay) -> Statistics {
        let txs = g.transactions.filter { $0.day <= today }
        let dep = txs.filter { $0.amount > 0 }
        let wd = txs.filter { $0.amount < 0 }
        let weeks = Set(dep.map(\.day.weekIndex)).count
        let days = max(1, today - g.createdDay)
        let net = txs.reduce(0) { $0 + $1.amount }
        return Statistics(totalDeposited: dep.reduce(0) { $0 + $1.amount },
                          totalWithdrawn: -wd.reduce(0) { $0 + $1.amount },
                          averageDepositPerActiveWeek: weeks > 0 ? IntMath.roundHalfUp(Double(dep.reduce(0) { $0 + $1.amount }) / Double(weeks)) : 0,
                          averageNetPerMonth: IntMath.roundHalfUp(Double(net) / Double(days) * 30.436875),
                          depositCount: dep.count)
    }
}

import Charts
import DesignSystem
import IGCore
import SavingsCore
import SwiftUI

struct GoalDetailView: View {
    @Environment(AppModel.self) private var model
    let goalID: UUID
    @State private var txKind: TransactionEditorView.Kind?
    @State private var editing = false
    @State private var addingIncome = false
    @State private var editIncome: ExpectedIncome?

    var body: some View {
        if let g = model.data.goals.first(where: { $0.id == goalID }) {
            let s = SavingsEngine.summary(g, today: model.today)
            ScrollView {
                VStack(alignment: .leading, spacing: IG.Space.l) {
                    header(g, s)
                    HStack(spacing: IG.Space.m) {
                        Button { txKind = .deposit } label: { Label { Text("tx.deposit") } icon: { IGIcon.plus.view(size: 16, color: .white) } }
                            .buttonStyle(ChunkyButtonStyle(color: IG.Palette.guardTeal))
                        Button { txKind = .withdrawal } label: { Label { Text("tx.withdraw") } icon: { IGIcon.minus.view(size: 16, color: IG.Palette.ink) } }
                            .buttonStyle(ChunkyButtonStyle(color: IG.Palette.surfaceAlt, foreground: IG.Palette.ink))
                    }
                    RequiredCard(goal: g, s: s)
                    GoalChart(goal: g, s: s)
                    MilestonesRow(goal: g)
                    StatsGrid(goal: g)
                    incomes(g)
                    transactions(g)
                }
                .padding()
            }
            .igBackground()
            .navigationTitle(Text(g.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Menu {
                    Button("goal.edit") { editing = true }
                    Button("goal.archive") { model.archiveGoal(g.id) }
                } label: { Image(systemName: "ellipsis.circle") }
            }
            .sheet(item: $txKind) { TransactionEditorView(goal: g, kind: $0) }
            .sheet(isPresented: $editing) { GoalEditorView(goal: g) }
            .sheet(isPresented: $addingIncome) { IncomeEditorView(goal: g, income: nil) }
            .sheet(item: $editIncome) { IncomeEditorView(goal: g, income: $0) }
        } else {
            EmptyStateView(mood: .calm, title: "goal.missing", message: "goal.missing.body")
        }
    }

    private func header(_ g: SavingsGoal, _ s: SavingsSummary) -> some View {
        VStack(spacing: IG.Space.m) {
            ZStack {
                ProgressRing(progress: Double(s.percentX100) / 10_000, lineWidth: 14)
                GoalImage(goal: g).frame(width: 150, height: 150).clipShape(Circle())
            }
            .frame(width: 190, height: 190)
            Text("\(money(s.balance, g.currency)) / \(money(g.target, g.currency))").font(IG.Font.title).monospacedDigit()
            ScheduleChip(summary: s, currency: g.currency)
            let streak = SavingsEngine.streak(g.transactions, today: model.today)
            if streak.currentWeeks > 0 {
                Label { Text("goal.streak \(streak.currentWeeks)") } icon: { IGIcon.flame.view(size: 16, color: IG.Palette.foxOrange) }
                    .font(IG.Font.callout)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func incomes(_ g: SavingsGoal) -> some View {
        VStack(alignment: .leading, spacing: IG.Space.s) {
            HStack { SectionTitle("income.title"); Button { addingIncome = true } label: { Image(systemName: "plus.circle") }.accessibilityLabel(Text("income.add")) }
            if g.incomes.isEmpty { Text("income.empty").font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted) }
            ForEach(g.incomes) { inc in
                Button { editIncome = inc } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(inc.label).font(IG.Font.body)
                            Text(LocalizedStringKey("recurrence.\(inc.recurrence.rawValue)")).font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
                        }
                        Spacer()
                        Text("income.share \(money(inc.amount * inc.allocationPercent / 100, g.currency)) \(inc.allocationPercent)").font(IG.Font.callout)
                    }
                }.buttonStyle(.plain)
            }
        }
    }

    private func transactions(_ g: SavingsGoal) -> some View {
        VStack(alignment: .leading, spacing: IG.Space.s) {
            SectionTitle("tx.history")
            ForEach(g.transactions.sorted { $0.day != $1.day ? $0.day > $1.day : $0.createdAt > $1.createdAt }) { t in
                HStack {
                    VStack(alignment: .leading) {
                        Text(t.day.startDate(in: .current), format: .dateTime.day().month().year()).font(IG.Font.callout)
                        if let n = t.note { Text(n).font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted) }
                    }
                    Spacer()
                    Text(money(t.amount, g.currency, sign: true)).font(IG.Font.headline).monospacedDigit()
                        .foregroundStyle(t.amount >= 0 ? IG.Palette.guardTeal : IG.Palette.ink)
                }
                .padding(.vertical, 4)
                .contextMenu { Button("common.delete", role: .destructive) { model.deleteTransaction(goal: g.id, tx: t.id) } }
            }
        }
    }
}

struct RequiredCard: View {
    let goal: SavingsGoal
    let s: SavingsSummary
    var body: some View {
        IGCard {
            VStack(alignment: .leading, spacing: IG.Space.m) {
                if let left = s.daysLeft, let deadline = goal.deadline {
                    Text("goal.deadline \(deadline.startDate(in: .current), format: .dateTime.day().month(.wide).year()) \(left)").font(IG.Font.callout)
                    HStack {
                        stat("goal.per_day", s.requiredDaily)
                        stat("goal.per_week", s.requiredWeekly)
                        stat("goal.per_month", s.requiredMonthly)
                    }
                    if let planned = s.plannedIncomeUntilDeadline, planned > 0 {
                        Text("goal.planned_income \(money(planned, goal.currency))").font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
                    }
                }
                if s.hasPrediction, let p = s.predictedCompletion {
                    Label { Text("goal.predicted \(p.startDate(in: .current), format: .dateTime.day().month(.wide).year())") }
                        icon: { IGIcon.sparkle.view(size: 16, color: IG.Palette.indigo) }
                        .font(IG.Font.callout)
                    Text("goal.prediction_basis").font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
                } else if !s.completed {
                    Text("goal.prediction_wait").font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
                }
            }
        }
    }
    private func stat(_ key: LocalizedStringKey, _ v: Int?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(v.map { money($0, goal.currency) } ?? "-").font(IG.Font.headline).monospacedDigit()
            Text(key).font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Actual balance (solid), habit-based projection (dashed) and the straight plan line to the deadline.
struct GoalChart: View {
    @Environment(AppModel.self) private var model
    let goal: SavingsGoal
    let s: SavingsSummary
    @State private var selected: Date?

    struct Point: Identifiable { let id = UUID(); let date: Date; let value: Double; let series: String }

    var points: [Point] {
        let tz = TimeZone.current
        var out = SavingsEngine.history(goal, through: model.today).map {
            Point(date: $0.0.startDate(in: tz), value: Double($0.1) / 100, series: "actual")
        }
        if let rate = s.observedDailyRate, s.hasPrediction, !s.completed {
            let horizon = min(365, (s.daysLeft ?? 120) + 30)
            let proj = SavingsEngine.projection(goal, today: model.today, days: horizon, rate: Double(rate))
            for (i, v) in proj.enumerated() where i % 3 == 0 {
                out.append(Point(date: (model.today + i + 1).startDate(in: tz), value: Double(v) / 100, series: "projection"))
            }
        }
        if let d = goal.deadline {
            out.append(Point(date: goal.createdDay.startDate(in: tz), value: Double(goal.startingBalance) / 100, series: "plan"))
            out.append(Point(date: d.startDate(in: tz), value: Double(goal.target) / 100, series: "plan"))
        }
        return out
    }

    var body: some View {
        IGCard {
            VStack(alignment: .leading, spacing: IG.Space.s) {
                Text("chart.title").font(IG.Font.headline)
                Chart {
                    ForEach(points) { p in
                        LineMark(x: .value("date", p.date), y: .value("amount", p.value))
                            .foregroundStyle(by: .value("series", String(localized: String.LocalizationValue("chart.\(p.series)"))))
                            .lineStyle(p.series == "actual" ? StrokeStyle(lineWidth: 3) : StrokeStyle(lineWidth: 2, dash: [5, 4]))
                            .interpolationMethod(p.series == "actual" ? .stepEnd : .linear)
                    }
                    RuleMark(y: .value("target", Double(goal.target) / 100))
                        .foregroundStyle(IG.Palette.gold)
                        .annotation(position: .top, alignment: .leading) { Text("chart.target").font(.caption2) }
                    if let selected {
                        RuleMark(x: .value("selected", selected)).foregroundStyle(IG.Palette.inkMuted.opacity(0.4))
                            .annotation(position: .top) {
                                let v = SavingsEngine.history(goal, through: model.today).last { $0.0.startDate(in: .current) <= selected }?.1
                                Text(v.map { money($0, goal.currency) } ?? "").font(.caption.bold()).padding(4)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(IG.Palette.surface))
                            }
                    }
                }
                .chartForegroundStyleScale([
                    String(localized: "chart.actual"): IG.Palette.guardTeal,
                    String(localized: "chart.projection"): IG.Palette.indigo,
                    String(localized: "chart.plan"): IG.Palette.inkMuted,
                ])
                .chartXSelection(value: $selected)
                .frame(height: 220)
                .accessibilityLabel(Text("chart.a11y \(s.percentX100 / 100)"))
            }
        }
    }
}

struct MilestonesRow: View {
    let goal: SavingsGoal
    var body: some View {
        let ms = SavingsEngine.milestones(goal)
        VStack(alignment: .leading, spacing: IG.Space.s) {
            SectionTitle("milestones.title")
            HStack {
                ForEach(SavingsEngine.milestonePercents, id: \.self) { p in
                    let reached = (ms[p] ?? nil) != nil
                    VStack(spacing: 4) {
                        ZStack {
                            IGShieldShape().fill(reached ? IG.Palette.gold : IG.Palette.surfaceAlt).frame(width: 40, height: 46)
                            Text("\(p)%").font(.caption2.bold()).foregroundStyle(reached ? .white : IG.Palette.inkMuted)
                        }
                        if let d = ms[p] ?? nil { Text(d.startDate(in: .current), format: .dateTime.day().month(.abbreviated)).font(.caption2) }
                        else { Text(" ").font(.caption2) }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(reached ? LocalizedStringKey("milestone.reached \(p)") : LocalizedStringKey("milestone.pending \(p)")))
                }
            }
        }
    }
}

struct StatsGrid: View {
    @Environment(AppModel.self) private var model
    let goal: SavingsGoal
    var body: some View {
        let st = SavingsEngine.statistics(goal, today: model.today)
        let streak = SavingsEngine.streak(goal.transactions, today: model.today)
        VStack(alignment: .leading, spacing: IG.Space.s) {
            SectionTitle("stats.title")
            Grid(horizontalSpacing: IG.Space.m, verticalSpacing: IG.Space.m) {
                GridRow {
                    StatTile(icon: .plus, value: Text(money(st.totalDeposited, goal.currency)), label: "stats.deposited", tint: IG.Palette.guardTeal)
                    StatTile(icon: .minus, value: Text(money(st.totalWithdrawn, goal.currency)), label: "stats.withdrawn", tint: IG.Palette.inkMuted)
                }
                GridRow {
                    StatTile(icon: .calendar, value: Text(money(st.averageNetPerMonth, goal.currency)), label: "stats.avg_month", tint: IG.Palette.indigo)
                    StatTile(icon: .flame, value: Text("\(streak.longestWeeks)"), label: "stats.longest_streak", tint: IG.Palette.foxOrange)
                }
            }
        }
    }
}

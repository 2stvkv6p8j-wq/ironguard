import DesignSystem
import IGCore
import SavingsCore
import SwiftUI

struct MoneyView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: SavingsGoal?
    @State private var creating = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: IG.Space.l) {
                    if model.activeGoals.isEmpty {
                        EmptyStateView(mood: .welcome, title: "money.empty.title", message: "money.empty.body",
                                       actionTitle: "money.add_goal") { creating = true }
                    } else {
                        TotalsCard()
                        ForEach(model.activeGoals) { g in
                            NavigationLink(value: g.id) { GoalCard(goal: g) }.buttonStyle(.plain)
                        }
                    }
                    NavigationLink { FinancialShieldView() } label: {
                        IGCard(tint: IG.Palette.amberFill) {
                            HStack(spacing: IG.Space.m) {
                                IGIcon.card.view(size: 28, color: IG.Palette.amber)
                                VStack(alignment: .leading) {
                                    Text("fin.title").font(IG.Font.headline)
                                    Text("fin.subtitle").font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
                                }
                                Spacer()
                                Text("\(model.data.financialChecklist.values.filter { $0 }.count)/\(FinancialShieldView.items.count)").font(IG.Font.headline)
                            }
                        }
                    }.buttonStyle(.plain)
                    if !model.data.goals.filter(\.archived).isEmpty {
                        NavigationLink("money.archived") { ArchivedGoalsView() }
                    }
                }
                .padding()
            }
            .igBackground()
            .navigationTitle(Text("tab.money"))
            .navigationDestination(for: UUID.self) { GoalDetailView(goalID: $0) }
            .toolbar { ToolbarItem(placement: .primaryAction) { Button { creating = true } label: { Image(systemName: "plus") }.accessibilityLabel(Text("money.add_goal")) } }
            .sheet(isPresented: $creating) { GoalEditorView(goal: nil) }
        }
    }
}

struct TotalsCard: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        // Totals are per currency: amounts in different currencies are never added together.
        let byCurrency = Dictionary(grouping: model.activeGoals, by: \.currency)
        HStack(spacing: IG.Space.m) {
            ForEach(byCurrency.keys.sorted(), id: \.self) { c in
                let goals = byCurrency[c]!
                let saved = goals.reduce(0) { $0 + SavingsEngine.summary($1, today: model.today).balance }
                let target = goals.reduce(0) { $0 + $1.target }
                StatTile(icon: .piggy, value: Text(money(saved, c)), label: "money.total_saved \(money(target, c))", tint: IG.Palette.gold)
            }
        }
    }
}

struct GoalCard: View {
    @Environment(AppModel.self) private var model
    let goal: SavingsGoal
    var body: some View {
        let s = SavingsEngine.summary(goal, today: model.today)
        IGCard {
            HStack(spacing: IG.Space.m) {
                ZStack {
                    ProgressRing(progress: Double(s.percentX100) / 10_000, lineWidth: 8)
                    GoalImage(goal: goal).frame(width: 48, height: 48).clipShape(Circle())
                }
                .frame(width: 70, height: 70)
                VStack(alignment: .leading, spacing: 4) {
                    Text(goal.name).font(IG.Font.headline)
                    Text("\(money(s.balance, goal.currency)) / \(money(goal.target, goal.currency))").font(IG.Font.callout).monospacedDigit()
                    ScheduleChip(summary: s, currency: goal.currency)
                }
                Spacer()
                Text("\(s.percentX100 / 100)%").font(IG.Font.number).foregroundStyle(IG.Palette.gold)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct GoalImage: View {
    let goal: SavingsGoal
    var body: some View {
        if let f = goal.imageFileName, let u = IGShared.imageURL(f), let img = UIImage(contentsOfFile: u.path) {
            Image(uiImage: img).resizable().scaledToFill().accessibilityHidden(true)
        } else {
            ZStack { IG.Palette.foxCream; IGIcon.flag.view(size: 22, color: IG.Palette.foxOrange) }
        }
    }
}

/// Ahead/behind in money AND days. Colour is never the only signal (icon + words).
struct ScheduleChip: View {
    let summary: SavingsSummary
    let currency: String
    var body: some View {
        if summary.completed {
            StatusPill(.verified, "goal.completed")
        } else if let a = summary.aheadCents, let d = summary.aheadDaysX10 {
            let daysText = (Double(abs(d)) / 10).formatted(.number.precision(.fractionLength(0...1)))
            if a >= 0 {
                StatusPill(.verified, "goal.ahead \(money(a, currency)) \(daysText)")
            } else {
                StatusPill(.action, "goal.behind \(money(-a, currency)) \(daysText)")
            }
        } else {
            StatusPill(.unknown, "goal.no_deadline")
        }
    }
}

struct ArchivedGoalsView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        List {
            ForEach(model.data.goals.filter(\.archived)) { g in
                Text(g.name).swipeActions {
                    Button("common.delete", role: .destructive) { model.deleteGoal(g.id) }
                    Button("goal.unarchive") { var x = g; x.archived = false; try? model.upsertGoal(x, image: nil) }
                }
            }
        }
        .navigationTitle(Text("money.archived"))
    }
}

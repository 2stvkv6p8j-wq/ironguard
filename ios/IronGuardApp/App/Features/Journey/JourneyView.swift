import DesignSystem
import IGCore
import RecoveryCore
import SwiftUI

/// Two separate stories, never mixed:
///  1. Gambling-free time: the user's own record. Only the user can change it ("I gambled").
///     A blocked attempt, an app interruption or an expired certificate never resets it.
///  2. Verified protection: days with a server-signed receipt showing the walls were verified.
struct JourneyView: View {
    @Environment(AppModel.self) private var model
    @State private var showStart = false
    @State private var showEpisode = false
    @State private var showBreathing = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: IG.Space.l) {
                    let mascot = model.mascot
                    SpeechBubble(mood: mascot.0.ferro, text: LocalizedStringKey(mascot.1))
                    FreeTimeCard(showStart: $showStart, showEpisode: $showEpisode)
                    MilestoneProgress()
                    ProtectionStatsCard()
                    MoneyEstimateCard()
                    HStack(spacing: IG.Space.m) {
                        tile("journey.breathe", .leaf, IG.Palette.guardTeal) { showBreathing = true }
                        NavigationLink { JournalView() } label: { tileLabel("journey.journal", .flag, IG.Palette.indigo) }.buttonStyle(.plain)
                    }
                    HStack(spacing: IG.Space.m) {
                        NavigationLink { RecoveryCalendarView() } label: { tileLabel("journey.calendar", .calendar, IG.Palette.foxOrange) }.buttonStyle(.plain)
                        NavigationLink { AchievementsView() } label: { tileLabel("journey.achievements", .sparkle, IG.Palette.gold) }.buttonStyle(.plain)
                    }
                    SupportCard()
                }
                .padding()
            }
            .igBackground()
            .navigationTitle(Text("tab.journey"))
            .sheet(isPresented: $showStart) { StartDateSheet() }
            .sheet(isPresented: $showEpisode) { EpisodeSheet() }
            .sheet(isPresented: $showBreathing) { BreathingView() }
        }
    }

    private func tile(_ key: LocalizedStringKey, _ icon: IGIcon, _ c: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) { tileLabel(key, icon, c) }.buttonStyle(.plain)
    }
    private func tileLabel(_ key: LocalizedStringKey, _ icon: IGIcon, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: IG.Space.s) {
            icon.view(size: 26, color: c)
            Text(key).font(IG.Font.headline).foregroundStyle(IG.Palette.ink)
        }
        .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
        .padding(IG.Space.l)
        .background(RoundedRectangle(cornerRadius: IG.Radius.card).fill(c.opacity(0.12)))
    }
}

struct FreeTimeCard: View {
    @Environment(AppModel.self) private var model
    @Binding var showStart: Bool
    @Binding var showEpisode: Bool
    var body: some View {
        IGCard(tint: IG.Palette.mint) {
            if model.data.journal.gamblingFreeSince == nil {
                VStack(alignment: .leading, spacing: IG.Space.m) {
                    Text("journey.start.title").font(IG.Font.title)
                    Text("journey.start.body").font(IG.Font.callout)
                    Button("journey.start.button") { showStart = true }.buttonStyle(ChunkyButtonStyle(color: IG.Palette.guardTeal))
                }
            } else {
                // Updates every minute; the counter is computed, never stored.
                TimelineView(.periodic(from: .now, by: 60)) { ctx in
                    let s = RecoveryEngine.summary(model.data.journal, now: ctx.date)
                    VStack(alignment: .leading, spacing: IG.Space.s) {
                        Text("journey.free_for").font(IG.Font.callout).foregroundStyle(IG.Palette.inkMuted)
                        HStack(alignment: .firstTextBaseline, spacing: IG.Space.m) {
                            unit(s?.days ?? 0, "unit.days")
                            unit(s?.hours ?? 0, "unit.hours")
                            unit(s?.minutes ?? 0, "unit.minutes")
                        }
                        if let s {
                            Text("journey.since \(s.currentStart, format: .dateTime.day().month(.wide).year().hour().minute())")
                                .font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
                            Text("journey.longest \(s.longestSeconds / 86_400)").font(IG.Font.callout)
                        }
                        HStack {
                            Button("journey.edit_start") { showStart = true }.font(IG.Font.caption)
                            Spacer()
                            Button("journey.i_gambled") { showEpisode = true }.font(IG.Font.caption.weight(.semibold)).foregroundStyle(IG.Palette.inkMuted)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
    private func unit(_ v: Int, _ key: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(v)").font(IG.Font.bigNumber).foregroundStyle(IG.Palette.guardTeal).contentTransition(.numericText())
            Text(key).font(IG.Font.caption)
        }
    }
}

struct MilestoneProgress: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let s = model.gamblingFree, let next = RecoveryEngine.nextMilestone(after: s.days) {
            let prev = RecoveryEngine.milestoneDays.last { $0 <= s.days } ?? 0
            let p = Double(s.currentSeconds - prev * 86_400) / Double((next - prev) * 86_400)
            IGCard {
                VStack(alignment: .leading, spacing: IG.Space.s) {
                    Text("journey.next_milestone \(next)").font(IG.Font.headline)
                    ProgressView(value: min(max(p, 0), 1)).tint(IG.Palette.gold)
                }
            }
        }
    }
}

struct ProtectionStatsCard: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let streak = model.protectionStreak
        let up = model.uptime
        VStack(alignment: .leading, spacing: IG.Space.s) {
            SectionTitle("journey.protection")
            HStack(spacing: IG.Space.m) {
                StatTile(icon: .checkShield, value: Text("\(streak.currentDays)"), label: "journey.verified_streak", tint: IG.Palette.guardTeal)
                StatTile(icon: .checkShield, value: Text("\(streak.longestDays)"), label: "journey.verified_longest", tint: IG.Palette.indigo)
            }
            if !model.lockedUTCDays.isEmpty {
                StatTile(icon: .pulse, value: Text("\((Double(up.x100) / 100).formatted(.number.precision(.fractionLength(0...1))))%"),
                         label: "journey.uptime", tint: up.x100 >= 9_500 ? IG.Palette.guardTeal : IG.Palette.amber)
            }
            if !model.data.interruptions.isEmpty {
                NavigationLink { InterruptionsView() } label: {
                    Text("journey.interruptions \(model.data.interruptions.count)").font(IG.Font.callout)
                }
            }
            Text("journey.protection.note").font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
        }
    }
}

struct MoneyEstimateCard: View {
    @Environment(AppModel.self) private var model
    @State private var editing = false
    @State private var text = ""
    var body: some View {
        IGCard {
            VStack(alignment: .leading, spacing: IG.Space.s) {
                HStack { IGIcon.piggy.view(size: 22, color: IG.Palette.gold); Text("estimate.title").font(IG.Font.headline) }
                if let m = RecoveryEngine.moneyNotGambledEstimate(model.data.journal, now: model.now) {
                    Text(m.formatted()).font(IG.Font.number).foregroundStyle(IG.Palette.gold)
                    Text("estimate.label").font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
                } else {
                    Text("estimate.explain").font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
                }
                Button(model.data.journal.previousWeeklySpend == nil ? "estimate.set" : "estimate.change") { editing = true }.font(IG.Font.callout)
            }
        }
        .alert(Text("estimate.prompt"), isPresented: $editing) {
            TextField("estimate.weekly", text: $text).keyboardType(.decimalPad)
            Button("common.save") { model.setPreviousWeeklySpend(Money.parse(text, currency: model.currency)) }
            Button("estimate.remove", role: .destructive) { model.setPreviousWeeklySpend(nil) }
            Button("common.cancel", role: .cancel) {}
        } message: { Text("estimate.prompt.body") }
    }
}

struct SupportCard: View {
    var body: some View {
        IGCard(tint: IG.Palette.sky) {
            VStack(alignment: .leading, spacing: IG.Space.s) {
                Text("support.title").font(IG.Font.headline)
                Text("support.body").font(IG.Font.callout)
                Link(destination: URL(string: "tel:112")!) { Text("support.emergency") }.font(IG.Font.callout.weight(.semibold))
            }
        }
    }
}

struct InterruptionsView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        List {
            Section { Text("interruptions.explain").font(IG.Font.caption) }
            ForEach(model.data.interruptions.sorted { $0.from > $1.from }) { i in
                VStack(alignment: .leading, spacing: 4) {
                    Text(LocalizedStringKey("interruption.\(i.kind.rawValue)")).font(IG.Font.headline)
                    if let l = i.layer, let layer = ProtectionLayerName(l) { Text(layer) .font(IG.Font.caption) }
                    HStack {
                        Text(i.from, format: .dateTime.day().month().hour().minute())
                        Text("-")
                        if let to = i.to { Text(to, format: .dateTime.day().month().hour().minute()) } else { Text("interruption.ongoing") }
                    }
                    .font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
                }
            }
        }
        .navigationTitle(Text("interruptions.title"))
    }
}

func ProtectionLayerName(_ raw: String) -> LocalizedStringKey? { LocalizedStringKey("layer.\(raw).title") }

struct StartDateSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()
    var body: some View {
        NavigationStack {
            Form {
                Section { Text("start.explain") }
                DatePicker("start.date", selection: $date, in: ...Date())
                Button("start.now") { model.setGamblingFreeStart(.now); dismiss() }
                Button("common.save") { model.setGamblingFreeStart(date); dismiss() }
            }
            .navigationTitle(Text("journey.start.title"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("common.cancel") { dismiss() } } }
            .onAppear { date = model.data.journal.gamblingFreeSince ?? .now }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Compassionate "I gambled" flow. Records the moment (optional private note); keeps the
/// longest streak and every achievement; offers support. No shaming copy, no red alarms.
struct EpisodeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var when = Date()
    @State private var note = ""
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SpeechBubble(mood: .calm, text: "episode.ferro")
                }
                Section {
                    DatePicker("episode.when", selection: $when, in: ...Date())
                    TextField("episode.note", text: $note, axis: .vertical)
                    Text("episode.private").font(IG.Font.caption)
                }
                Section {
                    Button("episode.save") { model.recordEpisode(at: when, note: note.isEmpty ? nil : note); dismiss() }
                    Text("episode.keeps").font(IG.Font.caption)
                }
            }
            .navigationTitle(Text("episode.title"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("common.cancel") { dismiss() } } }
        }
    }
}

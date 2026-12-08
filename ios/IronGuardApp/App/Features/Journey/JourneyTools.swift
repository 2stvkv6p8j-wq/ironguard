import DesignSystem
import IGCore
import RecoveryCore
import SavingsCore
import SwiftUI

struct RecoveryCalendarView: View {
    @Environment(AppModel.self) private var model
    @State private var month = Calendar.current.dateComponents([.year, .month], from: .now)

    var body: some View {
        let y = month.year ?? 2026, m = month.month ?? 1
        var deposits: [CalendarDay: Int] = [:]
        for g in model.data.goals { for t in g.transactions where t.amount > 0 { deposits[t.day, default: 0] += t.amount } }
        let days = RecoveryCalendar.month(year: y, month: m, journal: model.data.journal, timeZone: .current,
                                          verifiedUTCDays: model.verifiedDays, lockedDays: Set(model.lockedUTCDays),
                                          deposits: deposits, today: model.today)
        let first = CalendarDay(year: y, month: m, day: 1)
        // Monday-first grid: weekday offset of the 1st (CalendarDay index 0 = 1970-01-01, a Thursday).
        let offset = ((first.index % 7) + 7 + 3) % 7
        return ScrollView {
            VStack(spacing: IG.Space.l) {
                HStack {
                    Button { shift(-1) } label: { Image(systemName: "chevron.left") }.accessibilityLabel(Text("calendar.prev"))
                    Spacer()
                    Text(first.startDate(in: .current), format: .dateTime.month(.wide).year()).font(IG.Font.title)
                    Spacer()
                    Button { shift(1) } label: { Image(systemName: "chevron.right") }.accessibilityLabel(Text("calendar.next"))
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                    ForEach(0..<offset, id: \.self) { _ in Color.clear.frame(height: 48) }
                    ForEach(days, id: \.day) { d in DayCell(d: d) }
                }
                Legend()
            }
            .padding()
        }
        .igBackground()
        .navigationTitle(Text("journey.calendar"))
    }

    private func shift(_ k: Int) {
        var mm = (month.month ?? 1) + k, yy = month.year ?? 2026
        if mm < 1 { mm = 12; yy -= 1 } else if mm > 12 { mm = 1; yy += 1 }
        month = DateComponents(year: yy, month: mm)
    }
}

struct DayCell: View {
    let d: RecoveryDayStatus
    var body: some View {
        let free = d.gamblingFree == true
        VStack(spacing: 2) {
            Text("\(d.day.civil.day)").font(.caption.bold())
            HStack(spacing: 2) {
                if d.protection == .verified { Circle().fill(IG.Palette.guardTeal).frame(width: 6, height: 6) }
                if d.savedAmount > 0 { Circle().fill(IG.Palette.gold).frame(width: 6, height: 6) }
                if d.episode { Circle().stroke(IG.Palette.inkMuted, lineWidth: 1).frame(width: 6, height: 6) }
            }.frame(height: 8)
        }
        .frame(maxWidth: .infinity, minHeight: 48)
        .background(RoundedRectangle(cornerRadius: 10).fill(free ? IG.Palette.mint : IG.Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(d.protection == .notVerified ? IG.Palette.amber.opacity(0.6) : .clear, lineWidth: 1.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(d.day.startDate(in: .current), format: .dateTime.day().month(.wide)))
        .accessibilityValue(Text(LocalizedStringKey(free ? "calendar.a11y.free" : (d.gamblingFree == false ? "calendar.a11y.episode" : "calendar.a11y.none"))))
    }
}

struct Legend: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            row(IG.Palette.mint, "calendar.legend.free", filled: true)
            row(IG.Palette.guardTeal, "calendar.legend.verified", filled: true)
            row(IG.Palette.gold, "calendar.legend.saved", filled: true)
            row(IG.Palette.amber, "calendar.legend.unverified", filled: false)
        }
        .font(IG.Font.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func row(_ c: Color, _ k: LocalizedStringKey, filled: Bool) -> some View {
        HStack { (filled ? AnyView(Circle().fill(c)) : AnyView(Circle().stroke(c, lineWidth: 2))).frame(width: 12, height: 12); Text(k) }
    }
}

/// Box breathing 4-4-4-4, two minutes. Respects Reduce Motion (text-only cues).
struct BreathingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase = 0
    @State private var cycles = 0
    @State private var running = false
    private let total = 8
    private let phases: [LocalizedStringKey] = ["breathe.in", "breathe.hold", "breathe.out", "breathe.hold"]

    var body: some View {
        VStack(spacing: IG.Space.xl) {
            Text("breathe.title").font(IG.Font.title)
            ZStack {
                Circle().fill(IG.Palette.mint)
                    .scaleEffect(reduceMotion ? 0.8 : (phase == 0 || phase == 1 ? 1.0 : 0.55))
                    .animation(.easeInOut(duration: 4), value: phase)
                FerroMascot(mood: .calm, size: 120)
            }
            .frame(width: 260, height: 260)
            Text(phases[phase]).font(IG.Font.hero).contentTransition(.opacity).accessibilityAddTraits(.updatesFrequently)
            Text("breathe.cycle \(min(cycles + 1, total)) \(total)").font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
            Button(running ? "breathe.stop" : "breathe.start") { running.toggle() }
                .buttonStyle(ChunkyButtonStyle(color: IG.Palette.guardTeal)).padding(.horizontal, IG.Space.xl)
        }
        .padding()
        .task(id: running) {
            guard running else { return }
            while running && cycles < total {
                try? await Task.sleep(for: .seconds(4))
                guard running else { return }
                phase = (phase + 1) % 4
                if phase == 0 { cycles += 1 }
            }
            if cycles >= total { running = false; model.breathingCompleted(); Haptics.success(); dismiss() }
        }
    }
}

struct JournalView: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var mood = 3
    var body: some View {
        List {
            Section {
                Picker("journal.mood", selection: $mood) {
                    ForEach(1...5, id: \.self) { Text(LocalizedStringKey("journal.mood.\($0)")).tag($0) }
                }
                .pickerStyle(.segmented)
                TextField("journal.placeholder", text: $text, axis: .vertical).lineLimit(3...8)
                Button("journal.add") { model.addJournalEntry(mood: mood, text: text); text = "" }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } footer: { Text("journal.private") }
            ForEach(model.data.journalEntries.sorted { $0.at > $1.at }) { e in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(LocalizedStringKey("journal.mood.\(e.mood)")).font(IG.Font.caption.weight(.semibold))
                        Spacer()
                        Text(e.at, format: .dateTime.day().month().hour().minute()).font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
                    }
                    Text(e.text)
                }
                .swipeActions { Button("common.delete", role: .destructive) { model.deleteJournalEntry(e.id) } }
            }
        }
        .navigationTitle(Text("journey.journal"))
    }
}

struct AchievementsView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let all = AchievementCatalog.earned(AchievementInputs(
            gamblingFreeDays: 10_000, longestGamblingFreeDays: 10_000, verifiedProtectionLongest: 10_000,
            completedLabTests: 1, locksCompleted: 1, longestLockDays: 10_000, goalsCreated: 1, goalsCompleted: 1,
            savingStreakLongestWeeks: 10_000, savingsMilestonesReached: 1, financialChecklistDone: 10, breathingSessions: 1,
            backupCreated: true))
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: IG.Space.m)], spacing: IG.Space.m) {
                ForEach(all) { a in
                    let earned = model.data.achievementsEarned[a.id]
                    VStack(spacing: IG.Space.s) {
                        ZStack {
                            IGShieldShape().fill(earned != nil ? IG.Palette.gold : IG.Palette.surfaceAlt).frame(width: 64, height: 74)
                            IGIcon.sparkle.view(size: 26, color: earned != nil ? .white : IG.Palette.inkMuted)
                        }
                        Text(LocalizedStringKey(a.titleKey)).font(IG.Font.headline).multilineTextAlignment(.center)
                        Text(LocalizedStringKey(a.bodyKey)).font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted).multilineTextAlignment(.center)
                        if let earned { Text(earned, format: .dateTime.day().month().year()).font(.caption2) }
                    }
                    .padding(IG.Space.m)
                    .frame(maxWidth: .infinity, minHeight: 190)
                    .background(RoundedRectangle(cornerRadius: IG.Radius.card).fill(IG.Palette.surface))
                    .opacity(earned == nil ? 0.6 : 1)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding()
            Text("achievements.note").font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted).padding()
        }
        .igBackground()
        .navigationTitle(Text("journey.achievements"))
    }
}

import DesignSystem
import ProtectionCore
import SwiftUI

struct ProtectView: View {
    @Environment(AppModel.self) private var model
    @State private var showSetup = false
    @State private var showRecovery = false
    @State private var showExtend = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: IG.Space.l) {
                    let mascot = model.mascot
                    SpeechBubble(mood: mascot.0.ferro, text: LocalizedStringKey(mascot.1))

                    hero

                    switch model.lock.phase {
                    case .unconfigured, .ready, .expired:
                        LockButton("lock.button", subtitle: "lock.button.sub") { showSetup = true }
                        HonestyNote()
                    case .activating(let step, let done, let total):
                        ActivationCard(step: step, done: done, total: total)
                    case .failed(let f):
                        FailureCard(failure: f)
                    default:
                        LockedCard(showExtend: $showExtend, showRecovery: $showRecovery)
                        LayersCard()
                    }

                    NavigationLink { ProtectionLabView() } label: {
                        IGCard { HStack { IGIcon.sparkle.view(size: 22, color: IG.Palette.indigo); Text("lab.title").font(IG.Font.headline); Spacer(); Image(systemName: "chevron.right") } }
                    }.buttonStyle(.plain)

                    ActivityCard()
                    PolicyLine()
                }
                .padding()
            }
            .igBackground()
            .navigationTitle(Text("tab.protect"))
            .refreshable { await model.onForeground() }
            .sheet(isPresented: $showSetup) { LockSetupView() }
            .sheet(isPresented: $showRecovery) { RecoveryRequestView() }
            .sheet(isPresented: $showExtend) { ExtendView() }
        }
    }

    private var hero: some View {
        let layers = ProtectionLayer.activationOrder.filter { model.selected.contains($0) || !model.isLocked }
        let states = Dictionary(model.data.layerStates.map { ($0.layer, $0.health) }, uniquingKeysWith: { a, _ in a })
        let segs = layers.prefix(9).map { l in
            ShieldRings.Segment(id: l.rawValue, color: l.color,
                                engaged: model.isLocked && (states[l]?.countsAsProtecting == true || states[l] == .userConfirmed))
        }
        return VStack(spacing: IG.Space.s) {
            ZStack {
                ShieldRings(segments: Array(segs), breathing: model.isLocked)
                VStack(spacing: 4) {
                    (model.isLocked ? IGIcon.checkShield : IGIcon.lock).view(size: 40, color: model.isLocked ? model.overall.color : IG.Palette.inkMuted)
                    Text(model.isLocked ? model.overall.key : "status.unlocked").font(IG.Font.title).multilineTextAlignment(.center)
                }
            }
            .frame(height: 230)
            if model.isLocked { Text(model.overall.explainKey).font(IG.Font.callout).foregroundStyle(IG.Palette.inkMuted).multilineTextAlignment(.center) }
        }
        .accessibilityElement(children: .combine)
    }
}

struct HonestyNote: View {
    var body: some View {
        HStack(alignment: .top, spacing: IG.Space.s) {
            IGIcon.question.view(size: 18, color: IG.Palette.inkMuted)
            Text("lock.honesty").font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
        }
    }
}

struct ActivationCard: View {
    let step: ProtectionLayer?
    let done: Int
    let total: Int
    var body: some View {
        IGCard(tint: IG.Palette.mint) {
            HStack(spacing: IG.Space.m) {
                FerroMascot(mood: .activating, size: 72)
                VStack(alignment: .leading, spacing: 6) {
                    Text("lock.activating").font(IG.Font.headline)
                    if let step { Text(step.titleKey).font(IG.Font.callout) }
                    ProgressView(value: Double(done), total: Double(max(total, 1))).tint(IG.Palette.guardTeal)
                    Text("lock.activating.keep_open").font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
                }
            }
        }
    }
}

struct FailureCard: View {
    @Environment(AppModel.self) private var model
    let failure: LockFailure
    var body: some View {
        IGCard(tint: IG.Palette.amberFill) {
            VStack(alignment: .leading, spacing: IG.Space.s) {
                HStack { FerroMascot(mood: .concerned, size: 56); Text("lock.failed.title").font(IG.Font.headline) }
                Group {
                    switch failure {
                    case .offlineCannotCreate: Text("lock.failed.offline")
                    case .noLayerActivated: Text("lock.failed.no_layer")
                    case .serverRejected(let code): Text(LocalizedStringKey("server.\(code)"))
                    }
                }.font(IG.Font.callout)
                Button("common.ok") { model.acknowledgeFailure() }.buttonStyle(ChunkyButtonStyle(color: IG.Palette.amber))
            }
        }
    }
}

struct LockedCard: View {
    @Environment(AppModel.self) private var model
    @Binding var showExtend: Bool
    @Binding var showRecovery: Bool
    var body: some View {
        if let s = model.data.lockSession {
            IGCard {
                VStack(alignment: .leading, spacing: IG.Space.m) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("lock.until").font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
                            Text(s.endDate, format: .dateTime.weekday(.wide).day().month(.wide).hour().minute()).font(IG.Font.headline)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 4) {
                            Text("lock.remaining").font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
                            Text(remainingText(s.remaining(at: model.now))).font(IG.Font.number).foregroundStyle(IG.Palette.guardTeal)
                        }
                    }
                    if s.state == .recoveryPending, let eff = s.recovery?.effectiveAt {
                        Label {
                            Text("recovery.pending \(Date(timeIntervalSince1970: eff), format: .dateTime.day().month().hour().minute())")
                        } icon: { IGIcon.unlockClock.view(size: 18, color: IG.Palette.amber) }
                        .font(IG.Font.callout)
                        Button("recovery.cancel") { Task { await model.cancelRecovery() } }.buttonStyle(ChunkyButtonStyle(color: IG.Palette.guardTeal))
                    }
                    HStack(spacing: IG.Space.m) {
                        Button("lock.extend") { showExtend = true }.buttonStyle(ChunkyButtonStyle(color: IG.Palette.guardTeal))
                        if s.state == .active {
                            Button("recovery.request") { showRecovery = true }
                                .buttonStyle(ChunkyButtonStyle(color: IG.Palette.surfaceAlt, foreground: IG.Palette.ink))
                        }
                    }
                    Text(s.commitment.kind == "guardian" ? LocalizedStringKey("lock.commitment.guardian") : LocalizedStringKey("lock.commitment.cooldown \(s.commitment.cooldownHours ?? 0)"))
                        .font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
                }
            }
        }
    }
}

struct LayersCard: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: IG.Space.s) {
            SectionTitle("layers.title")
            ForEach(ProtectionLayer.activationOrder.filter { model.selected.contains($0) }) { l in
                let st = model.data.layerStates.first { $0.layer == l }
                NavigationLink { LayerDetailView(layer: l) } label: {
                    HStack(spacing: IG.Space.m) {
                        l.icon.view(size: 22, color: l.color)
                        Text(l.titleKey).font(IG.Font.body).foregroundStyle(IG.Palette.ink)
                        Spacer()
                        StatusPill((st?.health ?? .unknown).pill, (st?.health ?? .unknown).key)
                    }
                    .padding(IG.Space.m)
                    .background(RoundedRectangle(cornerRadius: IG.Radius.chip).fill(IG.Palette.surface))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct ActivityCard: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let ev = model.shieldEvents
        let today = Int(model.now.timeIntervalSince1970 / 86_400)
        let week = (0..<7).reduce(0) { $0 + (ev.byDay[today - $1]?.shown ?? 0) }
        let openGaps = model.data.interruptions.filter { $0.to == nil }.count
        VStack(alignment: .leading, spacing: IG.Space.s) {
            SectionTitle("activity.title")
            HStack(spacing: IG.Space.m) {
                StatTile(icon: .appGrid, value: Text("\(ev.byDay[today]?.shown ?? 0)"), label: "activity.shields_today", tint: IG.Palette.foxOrange)
                StatTile(icon: .chart, value: Text("\(week)"), label: "activity.shields_week", tint: IG.Palette.indigo)
            }
            HStack(spacing: IG.Space.m) {
                StatTile(icon: .checkShield, value: Text("\(model.protectionStreak.currentDays)"), label: "activity.verified_streak", tint: IG.Palette.guardTeal)
                StatTile(icon: .alert, value: Text("\(openGaps)"), label: "activity.open_gaps", tint: openGaps > 0 ? IG.Palette.amber : IG.Palette.inkMuted)
            }
            Text("activity.measurement_note").font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
        }
    }
}

struct PolicyLine: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let p = model.data.policy {
            HStack {
                Text("policy.version \(p.version)")
                Text(p.fetchedAt, style: .relative)
                if p.isStale(now: model.now) { StatusPill(.action, "policy.stale") }
            }
            .font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
        } else {
            Text(model.online ? "policy.none" : "policy.offline").font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
        }
    }
}

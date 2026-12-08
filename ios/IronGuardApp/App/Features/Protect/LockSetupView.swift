import DesignSystem
import FamilyControls
import ProtectionCore
import SwiftUI

/// Lock setup: duration -> walls -> commitment -> consent -> LOCK.
struct LockSetupView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    enum Preset: Hashable, CaseIterable {
        case h24, d3, d7, d30, d90, d180, y1, custom
        var seconds: TimeInterval? {
            switch self {
            case .h24: 86_400
            case .d3: 3 * 86_400
            case .d7: 7 * 86_400
            case .d30: 30 * 86_400
            case .d90: 90 * 86_400
            case .d180: 180 * 86_400
            case .y1: 365 * 86_400
            case .custom: nil
            }
        }
        var key: LocalizedStringKey { LocalizedStringKey("duration.\(self)") }
    }

    @State private var preset: Preset = .d30
    @State private var customEnd = Date().addingTimeInterval(14 * 86_400)
    @State private var layers: Set<ProtectionLayer> = []
    @State private var cooldownHours = 72.0
    @State private var useGuardian = false
    @State private var consent = false
    @State private var showPicker = false
    @State private var selection = ShieldPolicy.loadSelection() ?? FamilyActivitySelection()

    private var duration: TimeInterval {
        preset.seconds ?? customEnd.timeIntervalSinceNow
    }
    private var endDate: Date { Date().addingTimeInterval(duration) }
    private var durationValid: Bool { duration >= 3600 && duration <= 366 * 86_400 }
    private var canLock: Bool { durationValid && consent && !layers.isEmpty }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: IG.Space.l) {
                    SpeechBubble(mood: .preparing, text: "setup.ferro")

                    SectionTitle("setup.duration")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: IG.Space.s)], spacing: IG.Space.s) {
                        ForEach(Preset.allCases, id: \.self) { p in
                            Button { preset = p } label: {
                                Text(p.key).font(IG.Font.headline)
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                    .background(RoundedRectangle(cornerRadius: IG.Radius.chip).fill(preset == p ? IG.Palette.guardTeal : IG.Palette.surface))
                                    .foregroundStyle(preset == p ? .white : IG.Palette.ink)
                                    .overlay(RoundedRectangle(cornerRadius: IG.Radius.chip).strokeBorder(IG.Palette.hairline))
                            }
                            .accessibilityAddTraits(preset == p ? .isSelected : [])
                        }
                    }
                    if preset == .custom {
                        DatePicker("setup.custom_end", selection: $customEnd,
                                   in: Date().addingTimeInterval(3600)...Date().addingTimeInterval(366 * 86_400))
                    }
                    Text("setup.ends \(endDate, format: .dateTime.weekday(.wide).day().month(.wide).year().hour().minute())")
                        .font(IG.Font.callout).foregroundStyle(IG.Palette.inkMuted)

                    SectionTitle("setup.walls")
                    ForEach(ProtectionLayer.activationOrder) { l in LayerToggle(layer: l, on: binding(l)) }
                    if layers.contains(.screenTimeApps) {
                        Button { showPicker = true } label: {
                            Label {
                                Text("setup.pick_apps \(selection.applicationTokens.count + selection.categoryTokens.count)")
                            } icon: { IGIcon.appGrid.view(size: 18, color: IG.Palette.foxOrange) }
                        }
                        .familyActivityPicker(isPresented: $showPicker, selection: $selection)
                        .onChange(of: selection) { _, s in model.saveSelection(s) }
                    }
                    if layers.contains(.removalRestriction) {
                        Text("setup.removal_warning").font(IG.Font.caption).foregroundStyle(IG.Palette.amber)
                    }

                    SectionTitle("setup.commitment")
                    if model.data.guardianPaired {
                        Toggle("setup.use_guardian", isOn: $useGuardian)
                    }
                    if !useGuardian {
                        VStack(alignment: .leading) {
                            Text("setup.cooldown \(Int(cooldownHours))").font(IG.Font.body)
                            Slider(value: $cooldownHours, in: 24...168, step: 12)
                            Text("setup.cooldown.explain").font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
                        }
                    }

                    IGCard(tint: IG.Palette.sky) {
                        Toggle(isOn: $consent) { Text("setup.consent").font(IG.Font.callout) }
                    }

                    LockButton("setup.lock_now", subtitle: nil, enabled: canLock) {
                        let c = useGuardian ? LockSession.Commitment(kind: "guardian", cooldownHours: nil)
                                            : LockSession.Commitment(kind: "cooldown", cooldownHours: Int(cooldownHours))
                        let req = AppModel.LockRequest(duration: duration, layers: layers, commitment: c)
                        dismiss()
                        Task { await model.startLock(req) }
                    }
                    if !canLock { Text("setup.missing").font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted) }
                }
                .padding()
            }
            .igBackground()
            .navigationTitle(Text("setup.title"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("common.cancel") { dismiss() } } }
            .task {
                await model.refreshAvailability()
                // Default: every available wall, except the two device restrictions (they also
                // affect unrelated apps, so the user opts in knowingly) and the guardian (needs pairing).
                let optIn: Set<ProtectionLayer> = [.installRestriction, .removalRestriction, .guardian]
                layers = Set(ProtectionLayer.activationOrder.filter { l in
                    guard !optIn.contains(l) else { return false }
                    switch model.availability[l] { case .available?: return true; case nil: return !l.isProgrammatic; default: return false }
                })
                if model.data.guardianPaired { layers.insert(.guardian) }
            }
        }
    }

    private func binding(_ l: ProtectionLayer) -> Binding<Bool> {
        Binding(get: { layers.contains(l) }, set: { if $0 { layers.insert(l) } else { layers.remove(l) } })
    }
}

struct LayerToggle: View {
    @Environment(AppModel.self) private var model
    let layer: ProtectionLayer
    @Binding var on: Bool
    var body: some View {
        let avail = model.availability[layer]
        Toggle(isOn: $on) {
            HStack(spacing: IG.Space.m) {
                layer.icon.view(size: 22, color: layer.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(layer.titleKey).font(IG.Font.body)
                    switch avail {
                    case .needsAuthorization?: Text("avail.needs_auth").font(IG.Font.caption).foregroundStyle(IG.Palette.amber)
                    case .needsUserAction(let k)?: Text(LocalizedStringKey(k)).font(IG.Font.caption).foregroundStyle(IG.Palette.amber)
                    case .unsupported(let k)?: Text(LocalizedStringKey(k)).font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
                    default: Text(layer.bodyKey).font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted).lineLimit(2)
                    }
                }
            }
        }
        .padding(IG.Space.m)
        .background(RoundedRectangle(cornerRadius: IG.Radius.chip).fill(IG.Palette.surface))
        .disabled({ if case .unsupported? = avail { return true }; return false }())
    }
}

struct ExtendView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var newEnd = Date()
    var body: some View {
        NavigationStack {
            Form {
                if let s = model.data.lockSession {
                    Section { Text("extend.explain") }
                    let lower = s.endDate.addingTimeInterval(3600)
                    let upper = max(lower, Date().addingTimeInterval(366 * 86_400))
                    DatePicker("extend.new_end", selection: $newEnd, in: lower...upper)
                    Button("extend.confirm") { Task { await model.extend(to: newEnd); dismiss() } }
                        .onAppear { newEnd = s.endDate.addingTimeInterval(7 * 86_400) }
                }
            }
            .navigationTitle(Text("lock.extend"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("common.cancel") { dismiss() } } }
        }
    }
}

/// Early end is possible only through the commitment chosen at lock time (cooldown or
/// guardian). The screen offers support first; the request itself has no shortcut.
struct RecoveryRequestView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var reason = "personal"
    @State private var showBreathing = false
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SpeechBubble(mood: .calm, text: "recovery.ferro")
                    Button("recovery.breathe_first") { showBreathing = true }
                }
                Section("recovery.reason") {
                    Picker("recovery.reason", selection: $reason) {
                        Text("recovery.reason.personal").tag("personal")
                        Text("recovery.reason.essential_access").tag("essential_access")
                        Text("recovery.reason.configuration_fault").tag("configuration_fault")
                    }
                    .pickerStyle(.inline).labelsHidden()
                }
                Section {
                    if let s = model.data.lockSession {
                        Text(s.commitment.kind == "guardian" ? LocalizedStringKey("recovery.explain.guardian")
                                                             : LocalizedStringKey("recovery.explain.cooldown \(s.commitment.cooldownHours ?? 0)"))
                    }
                    Button("recovery.submit", role: .destructive) { Task { await model.requestRecovery(reason: reason); dismiss() } }
                }
            }
            .navigationTitle(Text("recovery.request"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("recovery.keep_lock") { dismiss() } } }
            .sheet(isPresented: $showBreathing) { BreathingView() }
        }
    }
}

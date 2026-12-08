import DesignSystem
import ProtectionCore
import SafariServices
import SwiftUI

struct LayerDetailView: View {
    @Environment(AppModel.self) private var model
    let layer: ProtectionLayer
    var body: some View {
        let st = model.data.layerStates.first { $0.layer == layer }
        ScrollView {
            VStack(alignment: .leading, spacing: IG.Space.l) {
                HStack { layer.icon.view(size: 40, color: layer.color); Spacer(); StatusPill((st?.health ?? .unknown).pill, (st?.health ?? .unknown).key) }
                Text(layer.titleKey).font(IG.Font.hero)
                Text(layer.bodyKey).font(IG.Font.body)
                IGCard(tint: IG.Palette.surfaceAlt) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("layer.limits").font(IG.Font.headline)
                        Text(layer.limitKey).font(IG.Font.callout)
                    }
                }
                if let d = st?.detail { Text(LocalizedStringKey("detail.\(d)")).font(IG.Font.callout).foregroundStyle(IG.Palette.inkMuted) }
                if let t = st?.checkedAt { Text("layer.checked \(t, style: .relative)").font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted) }
                if st?.health == .failed || st?.health == .requiresAction {
                    Button("layer.repair") { Task { await model.repair(layer) } }.buttonStyle(ChunkyButtonStyle(color: IG.Palette.guardTeal))
                    if layer == .safari || layer == .dns {
                        Button("layer.open_settings") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
                            .buttonStyle(ChunkyButtonStyle(color: IG.Palette.surfaceAlt, foreground: IG.Palette.ink))
                    }
                }
            }
            .padding()
        }
        .igBackground()
        .navigationTitle(Text(layer.titleKey))
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ProtectionLabView: View {
    @Environment(AppModel.self) private var model
    @State private var showSafari = false
    @State private var askResult = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: IG.Space.l) {
                SpeechBubble(mood: .preparing, text: "lab.ferro")
                Text("lab.explain").font(IG.Font.callout).foregroundStyle(IG.Palette.inkMuted)
                Button { Task { await model.runLab() } } label: {
                    HStack { if model.busy { ProgressView() }; Text("lab.run") }
                }
                .buttonStyle(ChunkyButtonStyle(color: IG.Palette.indigo))
                .disabled(model.busy)

                ForEach(model.labResults) { r in
                    IGCard {
                        HStack {
                            Text(LocalizedStringKey("lab.test.\(r.test.rawValue)")).font(IG.Font.headline)
                            Spacer()
                            switch r.outcome {
                            case .blocked: StatusPill(.verified, "lab.blocked")
                            case .notBlocked: StatusPill(.failed, "lab.not_blocked")
                            case .inconclusive: StatusPill(.unknown, "lab.inconclusive")
                            }
                        }
                    }
                }

                SectionTitle("lab.manual")
                Text("lab.manual.explain").font(IG.Font.callout).foregroundStyle(IG.Palette.inkMuted)
                Button("lab.manual.open") { showSafari = true }
                    .buttonStyle(ChunkyButtonStyle(color: IG.Palette.surfaceAlt, foreground: IG.Palette.ink))
                    .disabled(ProtectionLab(denyHosts: model.data.policy?.denyProbes ?? [], allowHosts: []).manualTestURL == nil)
            }
            .padding()
        }
        .igBackground()
        .navigationTitle(Text("lab.title"))
        .sheet(isPresented: $showSafari, onDismiss: { askResult = true }) {
            if let u = ProtectionLab(denyHosts: model.data.policy?.denyProbes ?? [], allowHosts: []).manualTestURL { SafariView(url: u) }
        }
        .confirmationDialog(Text("lab.manual.question"), isPresented: $askResult, titleVisibility: .visible) {
            Button("lab.manual.yes_blocked") { model.labPassed() }
            Button("lab.manual.no_loaded") { model.errorKey = "lab.manual.failed_help" }
            Button("common.cancel", role: .cancel) {}
        }
    }
}

struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let c = SFSafariViewController.Configuration(); c.entersReaderIfAvailable = false
        return SFSafariViewController(url: url, configuration: c)
    }
    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}

/// Shown after a reinstall/restore found a running lock: the deadline is already restored;
/// the user re-grants device permissions so the walls go back up.
struct ReinstallRecoveryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: IG.Space.l) {
            FerroMascot(mood: .welcome, size: 140)
            Text("reinstall.title").font(IG.Font.hero).multilineTextAlignment(.center)
            if let s = model.reinstallRecovered {
                Text("reinstall.until \(s.endDate, format: .dateTime.day().month(.wide).year().hour().minute())")
                    .font(IG.Font.headline).multilineTextAlignment(.center)
            }
            Text("reinstall.explain").font(IG.Font.callout).foregroundStyle(IG.Palette.inkMuted).multilineTextAlignment(.center)
            ForEach(model.restoreNotes, id: \.self) { n in Text(LocalizedStringKey(n)).font(IG.Font.caption) }
            Button("reinstall.reapply") { Task { await model.reapplyAfterRestore(); dismiss() } }
                .buttonStyle(ChunkyButtonStyle(color: IG.Palette.guardTeal))
        }
        .padding(IG.Space.xl)
        .interactiveDismissDisabled()
    }
}

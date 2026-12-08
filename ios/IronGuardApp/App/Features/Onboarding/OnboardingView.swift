import BackupCore
import DesignSystem
import SwiftUI

/// Onboarding "quest": short steps with a progress bar. Honest about limits from step 2.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var step = 0
    @State private var code: RecoveryCode?
    @State private var savedCode = false
    @State private var showStart = false
    private let total = 7

    var body: some View {
        VStack(spacing: IG.Space.l) {
            ProgressView(value: Double(step + 1), total: Double(total)).tint(IG.Palette.guardTeal).padding(.horizontal)
            ScrollView {
                VStack(spacing: IG.Space.l) {
                    switch step {
                    case 0: page(.welcome, "onb.welcome.title", "onb.welcome.body")
                    case 1: page(.calm, "onb.honest.title", "onb.honest.body")
                    case 2:
                        page(.preparing, "onb.journey.title", "onb.journey.body")
                        Button("journey.start.button") { showStart = true }.buttonStyle(ChunkyButtonStyle(color: IG.Palette.indigo))
                    case 3:
                        page(.preparing, "onb.screentime.title", "onb.screentime.body")
                        Button("onb.screentime.allow") { Task { _ = await model.requestScreenTimeAuthorization() } }
                            .buttonStyle(ChunkyButtonStyle(color: IG.Palette.indigo))
                    case 4: page(.preparing, "onb.network.title", "onb.network.body")
                    case 5:
                        page(.protected, "onb.backup.title", "onb.backup.body")
                        if let code {
                            Text(code.formatted).font(.system(.title3, design: .monospaced)).textSelection(.enabled)
                            Toggle("onb.backup.saved", isOn: $savedCode)
                        } else {
                            Button("backup.create_code") { code = BackupService.recoveryCode(createIfMissing: true, sync: true) }
                                .buttonStyle(ChunkyButtonStyle(color: IG.Palette.indigo))
                        }
                    default:
                        page(.celebrating, "onb.done.title", "onb.done.body")
                    }
                }
                .padding()
            }
            Button(step == total - 1 ? "onb.finish" : "onb.next") {
                if step == 3 || step == 6 { Task { _ = await NotificationService.requestAuthorization() } }
                if step == total - 1 { model.finishOnboarding() } else { withAnimation(IG.Motion.settle) { step += 1 } }
            }
            .buttonStyle(ChunkyButtonStyle(color: IG.Palette.guardTeal))
            .disabled(step == 5 && code != nil && !savedCode)
            .padding()
        }
        .background(IG.Palette.canvas.ignoresSafeArea())
        .sheet(isPresented: $showStart) { StartDateSheet() }
    }

    @ViewBuilder
    private func page(_ mood: FerroMascot.Mood, _ title: LocalizedStringKey, _ body: LocalizedStringKey) -> some View {
        FerroMascot(mood: mood, size: 150)
        Text(title).font(IG.Font.hero).multilineTextAlignment(.center)
        Text(body).font(IG.Font.body).foregroundStyle(IG.Palette.inkMuted).multilineTextAlignment(.center)
    }
}

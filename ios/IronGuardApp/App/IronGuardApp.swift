import BackgroundTasks
import DesignSystem
import SwiftUI
import UserNotifications

@main
struct IronGuardApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(IG.Palette.guardTeal)
                .task { await model.bootstrap() }
                .onChange(of: phase) { _, p in if p == .active { Task { await model.onForeground() } } }
                .onReceive(NotificationCenter.default.publisher(for: .igRoute)) { n in model.route = n.object as? String }
        }
    }
}

extension Notification.Name { static let igRoute = Notification.Name("ig.route") }

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    static var healthTaskID: String { (Bundle.main.bundleIdentifier ?? "") + ".health" }

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.healthTaskID, using: nil) { bgTask in
            nonisolated(unsafe) let task = bgTask   // BGTask is not Sendable; it is only touched once below
            // Background refresh: re-verify layers and fetch a fresh signed receipt. iOS decides
            // when (and whether) this runs; IronGuard never claims continuous monitoring.
            let work = Task { @MainActor in
                await AppModel.shared.onForeground()
                task.setTaskCompleted(success: true)
            }
            task.expirationHandler = { work.cancel() }
            Self.scheduleHealth()
        }
        Self.scheduleHealth()
        return true
    }

    static func scheduleHealth() {
        let r = BGAppRefreshTaskRequest(identifier: healthTaskID)
        r.earliestBeginDate = Date(timeIntervalSinceNow: 6 * 3600)
        try? BGTaskScheduler.shared.submit(r)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        // Extract the Sendable route string before hopping to the main actor.
        if let route = response.notification.request.content.userInfo["route"] as? String {
            await MainActor.run { NotificationCenter.default.post(name: .igRoute, object: route) }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var tab = Tab.protect
    @State private var showBreathing = false
    @State private var showRenew = false

    enum Tab: Hashable { case protect, money, journey, settings }

    var body: some View {
        Group {
            if !model.data.onboarded {
                OnboardingView()
            } else {
                TabView(selection: $tab) {
                    SwiftUI.Tab("tab.protect", systemImage: "shield.lefthalf.filled", value: Tab.protect) { ProtectView() }
                    SwiftUI.Tab("tab.money", systemImage: "eurosign.circle", value: Tab.money) { MoneyView() }
                    SwiftUI.Tab("tab.journey", systemImage: "sunrise", value: Tab.journey) { JourneyView() }
                    SwiftUI.Tab("tab.settings", systemImage: "gearshape", value: Tab.settings) { SettingsView() }
                }
            }
        }
        .background(IG.Palette.canvas)
        .onChange(of: model.route) { _, r in
            switch r {
            case "money": tab = .money
            case "journey", "checkin": tab = .journey
            case "breathe": tab = .journey; showBreathing = true
            case "renew", "backup": tab = .settings; showRenew = r == "renew"
            case "protect": tab = .protect
            default: break
            }
            model.route = nil
        }
        .sheet(isPresented: $showBreathing) { BreathingView() }
        .sheet(isPresented: $showRenew) { NavigationStack { RenewalTutorialView() } }
        .sheet(isPresented: Binding(get: { model.reinstallRecovered != nil }, set: { if !$0 { model.reinstallRecovered = nil } })) {
            ReinstallRecoveryView()
        }
        .overlay(alignment: .top) { AchievementToast() }
        .alert(Text("error.title"), isPresented: Binding(get: { model.errorKey != nil }, set: { if !$0 { model.errorKey = nil } })) {
            Button("common.ok", role: .cancel) {}
        } message: { Text(LocalizedStringKey(model.errorKey ?? "")) }
    }
}

struct AchievementToast: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let a = model.newAchievements.first {
            HStack(spacing: IG.Space.m) {
                FerroMascot(mood: .celebrating, size: 44, animated: false)
                VStack(alignment: .leading) {
                    Text("achievement.unlocked").font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
                    Text(LocalizedStringKey(a.titleKey)).font(IG.Font.headline)
                }
                Spacer()
            }
            .padding(IG.Space.m)
            .background(RoundedRectangle(cornerRadius: IG.Radius.card).fill(IG.Palette.surface).shadow(radius: 8))
            .padding(.horizontal)
            .transition(.move(edge: .top).combined(with: .opacity))
            .task(id: a.id) {
                Haptics.success()
                try? await Task.sleep(for: .seconds(3))
                withAnimation { _ = model.newAchievements.removeFirst() }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

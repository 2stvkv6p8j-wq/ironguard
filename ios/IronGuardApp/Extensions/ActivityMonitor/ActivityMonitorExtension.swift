import DeviceActivity
import FamilyControls
import Foundation
import ManagedSettings

/// Daily heartbeat (00:00-23:59, repeating) registered by the app. On each boundary it
/// re-asserts Screen Time shields from the lock mirror, so protection is restored even if
/// the app has not been opened for days.
///
/// It never REMOVES shields: only the app does that, after the server confirms the lock has
/// ended (a changed device clock must not end a lock). A missing mirror means "no change".
final class ActivityMonitorExtension: DeviceActivityMonitor {
    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        reassert()
    }

    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        reassert()
    }

    private func reassert() {
        guard let m = IGShared.read(LockMirror.self, .lockMirror),
              m.state == "active" || m.state == "recovery_pending" else { return }
        ShieldPolicy.apply(m, selection: ShieldPolicy.loadSelection(), domains: ShieldPolicy.loadDomains())
    }
}

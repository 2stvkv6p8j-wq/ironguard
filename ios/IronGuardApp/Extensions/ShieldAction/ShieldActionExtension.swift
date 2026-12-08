import Foundation
import ManagedSettings
import UserNotifications

/// Shield buttons. Neither button can lift a shield: "primary" closes, "secondary" records
/// the moment and offers the in-app breathing/support screen through a local notification
/// (extensions cannot open the app directly).
final class ShieldActionExtension: ShieldActionDelegate {
    override func handle(action: ShieldAction, for application: ApplicationToken,
                         completionHandler: @escaping (ShieldActionResponse) -> Void) {
        completionHandler(respond(action))
    }
    override func handle(action: ShieldAction, for webDomain: WebDomainToken,
                         completionHandler: @escaping (ShieldActionResponse) -> Void) {
        completionHandler(respond(action))
    }
    override func handle(action: ShieldAction, for category: ActivityCategoryToken,
                         completionHandler: @escaping (ShieldActionResponse) -> Void) {
        completionHandler(respond(action))
    }

    private func respond(_ action: ShieldAction) -> ShieldActionResponse {
        switch action {
        case .primaryButtonPressed:
            return .close
        case .secondaryButtonPressed:
            ShieldEvents.record(\.supportTaps)
            let c = UNMutableNotificationContent()
            c.title = NSLocalizedString("shield.support.title", value: "Take a breath with Ferro", comment: "")
            c.body = NSLocalizedString("shield.support.body", value: "Tap for a 2-minute breathing exercise.", comment: "")
            c.userInfo = ["route": "breathe"]
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "ig.support", content: c, trigger: nil))
            return .close
        @unknown default:
            return .close
        }
    }
}

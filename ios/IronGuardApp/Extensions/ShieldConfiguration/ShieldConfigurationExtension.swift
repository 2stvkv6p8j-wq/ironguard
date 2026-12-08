import ManagedSettings
import ManagedSettingsUI
import UIKit

/// Shield shown over blocked apps/sites. Shows the user's own goal picture and progress
/// (pre-formatted by the app in the user's language). The system renders the icon small:
/// this is the "where technically possible" form of showing the goal on a block.
final class ShieldConfigurationExtension: ShieldConfigurationDataSource {
    override func configuration(shielding application: Application) -> ShieldConfiguration { make() }
    override func configuration(shielding application: Application, in category: ActivityCategory) -> ShieldConfiguration { make() }
    override func configuration(shielding webDomain: WebDomain) -> ShieldConfiguration { make() }
    override func configuration(shielding webDomain: WebDomain, in category: ActivityCategory) -> ShieldConfiguration { make() }

    private func make() -> ShieldConfiguration {
        // The system may cache configurations, so this counts shield renders, not exact attempts.
        ShieldEvents.record(\.shown)
        let snap = IGShared.read(ShieldSnapshot.self, .shieldSnapshot)
        var icon = UIImage(named: "ShieldFerro")
        if let snap, !snap.hideDetails, let f = snap.goalImageFile, let u = IGShared.imageURL(f),
           let img = UIImage(contentsOfFile: u.path) {
            icon = img
        }
        let teal = UIColor(red: 0.055, green: 0.561, blue: 0.494, alpha: 1)
        let ink = UIColor(red: 0.094, green: 0.125, blue: 0.180, alpha: 1)
        return ShieldConfiguration(
            backgroundBlurStyle: .systemThickMaterialLight,
            backgroundColor: UIColor(red: 0.984, green: 0.969, blue: 0.941, alpha: 1),
            icon: icon,
            title: .init(text: snap?.title ?? "IronGuard is holding the line", color: ink),
            subtitle: .init(text: snap?.subtitle ?? "This is blocked for the lock you chose.", color: ink.withAlphaComponent(0.75)),
            primaryButtonLabel: .init(text: snap?.primaryButton ?? "Close", color: .white),
            primaryButtonBackgroundColor: teal,
            secondaryButtonLabel: .init(text: snap?.secondaryButton ?? "I need a moment", color: teal))
    }
}

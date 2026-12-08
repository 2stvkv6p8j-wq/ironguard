import Foundation
import FamilyControls
import ManagedSettings

/// One place that turns the lock mirror into ManagedSettings. Used by the app (on lock and
/// on every launch) and by the DeviceActivity monitor extension (daily re-assert), so the
/// two can never disagree about what "locked" means.
public enum ShieldPolicy {
    /// IronGuard's own named store. Clearing it never touches settings made by other apps
    /// or by a parent's Screen Time.
    // ManagedSettingsStore is documented as safe to use from any thread.
    nonisolated(unsafe) public static let store = ManagedSettingsStore(named: ManagedSettingsStore.Name("ironguard.lock"))

    /// Safari/WebKit web filter is reported unreliable at 50+ domains; keep a margin.
    public static let webDomainLimit = 49

    public static func loadSelection() -> FamilyActivitySelection? {
        IGShared.read(FamilyActivitySelection.self, .screenTimeSelection)
    }

    public static func loadDomains() -> [String] {
        IGShared.read([String].self, .screenTimeDomains) ?? []
    }

    /// Applies every Screen Time-backed layer present in `mirror.layers`. Idempotent.
    public static func apply(_ mirror: LockMirror, selection: FamilyActivitySelection?, domains: [String]) {
        let layers = Set(mirror.layers)
        if layers.contains("screen_time_apps"), let sel = selection {
            store.shield.applications = sel.applicationTokens.isEmpty ? nil : sel.applicationTokens
            store.shield.applicationCategories = sel.categoryTokens.isEmpty ? nil : .specific(sel.categoryTokens)
            store.shield.webDomains = sel.webDomainTokens.isEmpty ? nil : sel.webDomainTokens
        }
        if layers.contains("screen_time_web") {
            let webs = Set(domains.prefix(webDomainLimit).map { WebDomain(domain: $0) })
            store.webContent.blockedByFilter = webs.isEmpty ? nil : .specific(webs)
        }
        if layers.contains("install_restriction") { store.application.denyAppInstallation = true }
        if layers.contains("removal_restriction") { store.application.denyAppRemoval = true }
    }

    /// Re-reads what the OS holds for our store. Used for "active (OS reports)" status.
    public static func readBack() -> (apps: Bool, web: Bool, install: Bool, removal: Bool) {
        let apps = (store.shield.applications?.isEmpty == false) || store.shield.applicationCategories != nil
        let web: Bool = {
            if case .specific(let s)? = store.webContent.blockedByFilter { return !s.isEmpty }
            return false
        }()
        return (apps, web, store.application.denyAppInstallation == true, store.application.denyAppRemoval == true)
    }

    public static func clear() { store.clearAllSettings() }
}

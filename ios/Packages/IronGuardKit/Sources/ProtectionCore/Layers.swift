import Foundation

/// Every protection mechanism IronGuard knows about. Raw values match the backend.
public enum ProtectionLayer: String, CaseIterable, Codable, Sendable, Identifiable {
    case urlFilter = "url_filter"                // NEURLFilterManager (iOS 26+)
    case dns = "dns"                             // NEDNSSettingsManager or signed DNS profile
    case screenTimeApps = "screen_time_apps"     // ManagedSettings shield for picked apps
    case screenTimeWeb = "screen_time_web"       // ManagedSettings web backup (<= 49 domains)
    case safari = "safari"                       // Safari content blocker extension
    case installRestriction = "install_restriction"
    case removalRestriction = "removal_restriction"
    case guardian = "guardian"
    case financialChecklist = "financial_checklist"

    public var id: String { rawValue }

    /// Order of application: prerequisites first, broad network layers before UI layers,
    /// high-impact device restrictions last (so a failure earlier never leaves only them on).
    public static let activationOrder: [ProtectionLayer] = [
        .dns, .urlFilter, .safari, .screenTimeWeb, .screenTimeApps,
        .installRestriction, .removalRestriction, .guardian, .financialChecklist,
    ]

    /// Layers the app can apply programmatically (others are checklists the user/guardian completes).
    public var isProgrammatic: Bool {
        switch self {
        case .guardian, .financialChecklist, .safari: false // Safari: user enables in Settings; we can only detect
        default: true
        }
    }
}

/// What we actually know about a layer. Never collapse these into a percentage.
public enum LayerHealth: String, Codable, Sendable, CaseIterable {
    case verified            // applied AND an independent check passed (e.g. synthetic probe blocked)
    case activeUnverified = "active_unverified" // OS reports enabled; no independent check yet
    case userConfirmed = "user_confirmed"       // manual setting the user/guardian says is done
    case requiresAction = "requires_action"
    case failed
    case unsupported
    case unknown
    case notSelected = "not_selected"

    public var countsAsProtecting: Bool { self == .verified || self == .activeUnverified }
}

public struct LayerState: Codable, Sendable, Hashable {
    public var layer: ProtectionLayer
    public var health: LayerHealth
    public var detail: String?          // localized key, never a URL or secret
    public var checkedAt: Date?
    public var receipt: String?         // activation receipt id (idempotency)

    public init(layer: ProtectionLayer, health: LayerHealth, detail: String? = nil, checkedAt: Date? = nil, receipt: String? = nil) {
        self.layer = layer; self.health = health; self.detail = detail; self.checkedAt = checkedAt; self.receipt = receipt
    }
}

/// Overall status shown in the hero. Derived, never stored.
public enum OverallStatus: String, Sendable {
    case needsSetup, protected, partial, unableToVerify, offline
}

public enum StatusRollup {
    public static func overall(_ states: [LayerState], selected: Set<ProtectionLayer>, online: Bool) -> OverallStatus {
        let relevant = states.filter { selected.contains($0.layer) }
        guard !relevant.isEmpty else { return .needsSetup }
        if relevant.allSatisfy({ $0.health == .verified || $0.health == .userConfirmed }) { return .protected }
        if !online && relevant.contains(where: { $0.health == .unknown }) { return .offline }
        if relevant.contains(where: { $0.health.countsAsProtecting || $0.health == .userConfirmed }) {
            return relevant.allSatisfy({ $0.health != .failed && $0.health != .requiresAction && $0.health != .unknown })
                ? .unableToVerify : .partial
        }
        return .needsSetup
    }
}

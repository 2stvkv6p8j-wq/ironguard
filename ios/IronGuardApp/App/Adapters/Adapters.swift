import DeviceActivity
import FamilyControls
import Foundation
import ManagedSettings
import NetworkExtension
import ProtectionCore
import SafariServices

// Production layer adapters. Each one: checks what the platform allows, applies idempotently,
// and verifies by RE-READING OS state (or, where possible, with an independent probe).
// "verified" is reserved for an independent check; OS read-back is "active_unverified".

// MARK: Screen Time (apps, web backup, install/removal restrictions)

struct ScreenTimeAdapter: ProductionAdapter {
    let layer: ProtectionLayer

    /// AuthorizationStatus is not Sendable, so it is reduced to this on the main actor.
    enum Auth: Sendable { case approved, denied, other }
    static func auth() async -> Auth {
        await MainActor.run {
            switch AuthorizationCenter.shared.authorizationStatus {
            case .approved: .approved
            case .denied: .denied
            default: .other
            }
        }
    }

    func availability() async -> LayerAvailability {
        switch await Self.auth() {
        case .approved:
            if layer == .screenTimeApps, (ShieldPolicy.loadSelection().map { $0.applicationTokens.isEmpty && $0.categoryTokens.isEmpty } ?? true) {
                return .needsUserAction("screentime.pick_apps")
            }
            return .available
        case .denied: return .needsUserAction("screentime.denied")
        case .other: return .needsAuthorization
        }
    }

    func apply(_ plan: ActivationPlan) async throws -> String {
        let mirror = LockMirror(sessionID: plan.sessionID, endsAt: plan.endsAt.timeIntervalSince1970,
                                layers: plan.layers.map(\.rawValue), state: "active", updatedAt: Date().timeIntervalSince1970)
        ShieldPolicy.apply(mirror, selection: ShieldPolicy.loadSelection(), domains: ShieldPolicy.loadDomains())
        try ActivitySchedule.startDailyHeartbeat()
        return "st-\(layer.rawValue)-\(plan.sessionID)"
    }

    func verify(_ plan: ActivationPlan) async -> LayerState {
        guard await Self.auth() == .approved else {
            return LayerState(layer: layer, health: .requiresAction, detail: "screentime.authorization_revoked", checkedAt: .now)
        }
        let r = ShieldPolicy.readBack()
        let on: Bool = switch layer {
        case .screenTimeApps: r.apps
        case .screenTimeWeb: r.web
        case .installRestriction: r.install
        case .removalRestriction: r.removal
        default: false
        }
        return LayerState(layer: layer, health: on ? .activeUnverified : .failed,
                          detail: on ? "screentime.os_reports_on" : "screentime.not_applied", checkedAt: .now)
    }

    func removeOwnedSettings(sessionID: String) async throws {
        // One named store holds all Screen Time layers; clear it once (from the apps layer).
        if layer == .screenTimeApps { ShieldPolicy.clear(); ActivitySchedule.stop() }
    }
}

enum ActivitySchedule {
    static var name: DeviceActivityName { DeviceActivityName("ironguard.daily") }
    static func startDailyHeartbeat() throws {
        let schedule = DeviceActivitySchedule(intervalStart: DateComponents(hour: 0, minute: 0),
                                              intervalEnd: DateComponents(hour: 23, minute: 59), repeats: true)
        let center = DeviceActivityCenter()
        if !center.activities.contains(name) { try center.startMonitoring(name, during: schedule) }
    }
    static func stop() { DeviceActivityCenter().stopMonitoring([name]) }
}

// MARK: DNS (NEDNSSettingsManager, encrypted DoH to the IronGuard resolver)

struct DNSAdapter: ProductionAdapter {
    let layer = ProtectionLayer.dns
    let config: @Sendable () async throws -> (dohURL: URL, serverName: String)
    let probe: @Sendable () async -> ProbeOutcome

    func availability() async -> LayerAvailability {
        let m = NEDNSSettingsManager.shared()
        do { try await m.loadFromPreferences() } catch { return .unsupported("entitlement.missing") }
        if m.dnsSettings != nil && !m.isEnabled { return .needsUserAction("dns.enable_in_settings") }
        return .available
    }

    func apply(_ plan: ActivationPlan) async throws -> String {
        let (url, server) = try await config()
        let m = NEDNSSettingsManager.shared()
        try await m.loadFromPreferences()
        let s = NEDNSOverHTTPSSettings(servers: [])
        s.serverURL = url
        m.dnsSettings = s
        m.localizedDescription = "IronGuard"
        m.onDemandRules = [NEOnDemandRuleConnect()]
        try await m.saveToPreferences()
        return "dns-\(server)"
    }

    func verify(_ plan: ActivationPlan) async -> LayerState {
        let m = NEDNSSettingsManager.shared()
        try? await m.loadFromPreferences()
        guard m.dnsSettings != nil else { return LayerState(layer: layer, health: .failed, detail: "dns.not_installed", checkedAt: .now) }
        guard m.isEnabled else { return LayerState(layer: layer, health: .requiresAction, detail: "dns.enable_in_settings", checkedAt: .now) }
        switch await probe() {
        case .blocked: return LayerState(layer: layer, health: .verified, detail: "dns.probe_blocked", checkedAt: .now)
        case .notBlocked: return LayerState(layer: layer, health: .failed, detail: "dns.probe_not_blocked", checkedAt: .now)
        case .inconclusive: return LayerState(layer: layer, health: .activeUnverified, detail: "dns.probe_inconclusive", checkedAt: .now)
        }
    }

    func removeOwnedSettings(sessionID: String) async throws {
        // DNS stays on between locks only if the user chose "always on" (Settings); otherwise remove.
        let m = NEDNSSettingsManager.shared()
        try await m.loadFromPreferences()
        try await m.removeFromPreferences()
    }
}

// MARK: URL filter (NEURLFilterManager, iOS 26+, PIR + Bloom prefilter)

struct URLFilterAdapter: ProductionAdapter {
    let layer = ProtectionLayer.urlFilter
    /// Owner-deployed PIR service + Privacy Pass issuer (infra/pir). Nil until deployed.
    let pir: PIRConfig?
    let probe: @Sendable () async -> ProbeOutcome

    struct PIRConfig: Sendable { let serverURL: URL; let issuerURL: URL; let authToken: String; let controlProviderBundleID: String }

    func availability() async -> LayerAvailability {
        guard pir != nil else { return .unsupported("urlfilter.server_not_deployed") }
        return .available
    }

    func apply(_ plan: ActivationPlan) async throws -> String {
        guard let pir else { throw LayerError.notDeployed }
        let m = NEURLFilterManager.shared
        try await m.loadFromPreferences()
        // Per a developer-forum report, a trailing "/" on both URLs avoids .configurationInvalid.
        try m.setConfiguration(pirServerURL: pir.serverURL, pirPrivacyPassIssuerURL: pir.issuerURL,
                               pirAuthenticationToken: pir.authToken,
                               controlProviderBundleIdentifier: pir.controlProviderBundleID)
        m.prefilterFetchInterval = 6 * 3600
        m.shouldFailClosed = false   // fail-open on PIR outage: avoids breaking all browsing; DNS still covers
        m.isEnabled = true
        try await m.saveToPreferences()
        return "urlf-\(plan.sessionID)"
    }

    func verify(_ plan: ActivationPlan) async -> LayerState {
        let m = NEURLFilterManager.shared
        try? await m.loadFromPreferences()
        guard m.isEnabled else { return LayerState(layer: layer, health: .requiresAction, detail: "urlfilter.disabled", checkedAt: .now) }
        let status = await m.status
        guard status == .running else {
            return LayerState(layer: layer, health: .activeUnverified, detail: "urlfilter.not_running", checkedAt: .now)
        }
        switch await probe() {
        case .blocked: return LayerState(layer: layer, health: .verified, detail: "urlfilter.probe_denied", checkedAt: .now)
        case .notBlocked: return LayerState(layer: layer, health: .failed, detail: "urlfilter.probe_allowed", checkedAt: .now)
        case .inconclusive: return LayerState(layer: layer, health: .activeUnverified, detail: "urlfilter.probe_inconclusive", checkedAt: .now)
        }
    }

    func removeOwnedSettings(sessionID: String) async throws {
        let m = NEURLFilterManager.shared
        try await m.loadFromPreferences()
        try await m.removeFromPreferences()
    }
}

// MARK: Safari content blocker (user enables it in Settings; the app can only detect it)

struct SafariAdapter: ProductionAdapter {
    let layer = ProtectionLayer.safari
    var id: String { PolicySync.safariBlockerID }

    func availability() async -> LayerAvailability {
        (try? await SFContentBlockerManager.stateOfContentBlocker(withIdentifier: id).isEnabled) == true
            ? .available : .needsUserAction("safari.enable_in_settings")
    }

    func apply(_ plan: ActivationPlan) async throws -> String {
        try await SFContentBlockerManager.reloadContentBlocker(withIdentifier: id)
        return "safari-\(plan.policyVersion)"
    }

    func verify(_ plan: ActivationPlan) async -> LayerState {
        let on = (try? await SFContentBlockerManager.stateOfContentBlocker(withIdentifier: id).isEnabled) == true
        return LayerState(layer: layer, health: on ? .activeUnverified : .requiresAction,
                          detail: on ? "safari.enabled" : "safari.enable_in_settings", checkedAt: .now)
    }

    func removeOwnedSettings(sessionID: String) async throws {}   // user turns the blocker off in Settings
}

// MARK: Checklist layers (guardian, financial shield): confirmed by people, not by the OS

struct ChecklistAdapter: ProductionAdapter {
    let layer: ProtectionLayer
    let isConfirmed: @Sendable () async -> Bool
    func availability() async -> LayerAvailability { .available }
    func apply(_ plan: ActivationPlan) async throws -> String { "checklist-\(layer.rawValue)" }
    func verify(_ plan: ActivationPlan) async -> LayerState {
        await isConfirmed()
            ? LayerState(layer: layer, health: .userConfirmed, detail: "checklist.confirmed", checkedAt: .now)
            : LayerState(layer: layer, health: .requiresAction, detail: "checklist.incomplete", checkedAt: .now)
    }
    func removeOwnedSettings(sessionID: String) async throws {}
}

enum LayerError: Error { case notDeployed }

enum ProbeOutcome: Sendable, Equatable { case blocked, notBlocked, inconclusive }

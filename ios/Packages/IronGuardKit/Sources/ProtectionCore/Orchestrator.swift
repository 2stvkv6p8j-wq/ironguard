import Foundation

/// Capability contract every layer adapter implements. Production adapters live in the
/// app target (they need FamilyControls / NetworkExtension); tests use fakes. There is
/// no mock adapter in release builds: `AdapterRegistry` only accepts types conforming
/// to `ProductionAdapter` when compiled without `IRONGUARD_TESTING`.
public protocol LayerAdapter: Sendable {
    var layer: ProtectionLayer { get }
    /// What the platform allows right now (authorization, OS version, entitlement present).
    func availability() async -> LayerAvailability
    /// Apply the session's settings. Must be idempotent: calling twice is harmless.
    func apply(_ plan: ActivationPlan) async throws -> String /* receipt */
    /// Independently re-read state from the OS; never trust our own write.
    func verify(_ plan: ActivationPlan) async -> LayerState
    /// Remove ONLY what this app applied for this session (stores are namespaced per session).
    func removeOwnedSettings(sessionID: String) async throws
}

public protocol ProductionAdapter: LayerAdapter {}

public enum LayerAvailability: Equatable, Sendable {
    case available
    case needsAuthorization
    case needsUserAction(String)      // localized key, e.g. "dns.enable_in_settings"
    case unsupported(String)          // reason key, e.g. "os.too_old", "entitlement.missing"
}

public struct ActivationPlan: Sendable, Equatable {
    public var sessionID: String
    public var layers: Set<ProtectionLayer>
    public var endsAt: Date
    public var policyVersion: String
    public init(sessionID: String, layers: Set<ProtectionLayer>, endsAt: Date, policyVersion: String) {
        self.sessionID = sessionID; self.layers = layers; self.endsAt = endsAt; self.policyVersion = policyVersion
    }
}

public struct ActivationReport: Sendable, Equatable {
    public var states: [LayerState]
    public var succeeded: Set<ProtectionLayer> { Set(states.filter { $0.health.countsAsProtecting || $0.health == .userConfirmed }.map(\.layer)) }
    public var failed: Set<ProtectionLayer> { Set(states.filter { !($0.health.countsAsProtecting || $0.health == .userConfirmed) }.map(\.layer)) }
}

/// Applies layers in order with bounded retry/backoff, verifies each independently,
/// and reports partial coverage explicitly. It never rolls back layers that did work
/// (a partial lock is better than none) - failed layers are surfaced for repair.
public actor ProtectionOrchestrator {
    private let adapters: [ProtectionLayer: any LayerAdapter]
    private let maxAttempts: Int
    private let sleeper: @Sendable (Duration) async -> Void

    public init(adapters: [any LayerAdapter], maxAttempts: Int = 3,
                sleeper: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.adapters = Dictionary(adapters.map { ($0.layer, $0) }, uniquingKeysWith: { a, _ in a })
        self.maxAttempts = maxAttempts
        self.sleeper = sleeper
    }

    public func activate(_ plan: ActivationPlan, progress: @Sendable (ProtectionLayer, Int) -> Void) async -> ActivationReport {
        var states: [LayerState] = []
        let ordered = ProtectionLayer.activationOrder.filter { plan.layers.contains($0) }
        for (i, layer) in ordered.enumerated() {
            progress(layer, i)
            guard let a = adapters[layer] else {
                states.append(LayerState(layer: layer, health: .unsupported, detail: "adapter.missing")); continue
            }
            switch await a.availability() {
            case .unsupported(let why):
                states.append(LayerState(layer: layer, health: .unsupported, detail: why)); continue
            case .needsUserAction(let key):
                states.append(LayerState(layer: layer, health: .requiresAction, detail: key)); continue
            case .needsAuthorization:
                states.append(LayerState(layer: layer, health: .requiresAction, detail: "auth.required")); continue
            case .available: break
            }
            var receipt: String?
            for attempt in 1...maxAttempts {
                do { receipt = try await a.apply(plan); break } catch {
                    if attempt < maxAttempts { await sleeper(.milliseconds(250 * (1 << attempt))) }
                }
            }
            var st = await a.verify(plan)
            st.receipt = receipt
            if receipt == nil && st.health.countsAsProtecting == false { st.health = .failed }
            states.append(st)
        }
        return ActivationReport(states: states)
    }

    public func verifyAll(_ plan: ActivationPlan) async -> [LayerState] {
        var out: [LayerState] = []
        for layer in ProtectionLayer.activationOrder where plan.layers.contains(layer) {
            if let a = adapters[layer] { out.append(await a.verify(plan)) }
            else { out.append(LayerState(layer: layer, health: .unsupported, detail: "adapter.missing")) }
        }
        return out
    }

    /// Expiry cleanup: reverse order, only app-owned settings for this session.
    public func cleanup(sessionID: String, layers: Set<ProtectionLayer>) async -> [ProtectionLayer: Bool] {
        var result: [ProtectionLayer: Bool] = [:]
        for layer in ProtectionLayer.activationOrder.reversed() where layers.contains(layer) {
            do { try await adapters[layer]?.removeOwnedSettings(sessionID: sessionID); result[layer] = true }
            catch { result[layer] = false }
        }
        return result
    }
}

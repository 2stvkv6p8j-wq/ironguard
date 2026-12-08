import Foundation
import IGCore

/// Durable lock session, mirrored from the server's signed record.
public struct LockSession: Codable, Sendable, Hashable, Identifiable {
    public enum ServerState: String, Codable, Sendable {
        case active, recoveryPending = "recovery_pending", endedExpired = "ended_expired"
        case endedRecovery = "ended_recovery", endedDeleted = "ended_deleted"
        public var isLocked: Bool { self == .active || self == .recoveryPending }
    }

    public struct Commitment: Codable, Sendable, Hashable {
        public var kind: String          // "cooldown" | "guardian"
        public var cooldownHours: Int?
        enum CodingKeys: String, CodingKey { case kind, cooldownHours = "cooldown_hours" }
        public init(kind: String, cooldownHours: Int?) { self.kind = kind; self.cooldownHours = cooldownHours }
    }

    public struct Recovery: Codable, Sendable, Hashable {
        public var status: String        // pending | approved | declined | cancelled
        public var reason: String
        public var requestedAt: Double
        public var effectiveAt: Double?
        enum CodingKeys: String, CodingKey {
            case status, reason, requestedAt = "requested_at", effectiveAt = "effective_at"
        }
    }

    public let id: String
    public var state: ServerState
    public var startsAt: Double
    public var endsAt: Double
    public var timezone: String
    public var layers: [String]
    public var commitment: Commitment
    public var policyVersion: String
    public var configHash: String
    public var recovery: Recovery?

    enum CodingKeys: String, CodingKey {
        case id, state, layers, commitment, recovery, timezone
        case startsAt = "starts_at", endsAt = "ends_at", policyVersion = "policy_version", configHash = "config_hash"
    }

    public init(id: String, state: ServerState, startsAt: Double, endsAt: Double, timezone: String, layers: [String],
                commitment: Commitment, policyVersion: String, configHash: String, recovery: Recovery? = nil) {
        self.id = id; self.state = state; self.startsAt = startsAt; self.endsAt = endsAt; self.timezone = timezone
        self.layers = layers; self.commitment = commitment; self.policyVersion = policyVersion
        self.configHash = configHash; self.recovery = recovery
    }

    public var endDate: Date { Date(timeIntervalSince1970: endsAt) }

    public func remaining(at now: Date) -> TimeInterval { max(0, endsAt - now.timeIntervalSince1970) }

    /// Local reconciliation mirrors the server (expiry and matured cooldowns resolve lazily).
    public func reconciled(at now: Date) -> LockSession {
        var s = self
        let t = now.timeIntervalSince1970
        guard s.state.isLocked else { return s }
        if t >= s.endsAt { s.state = .endedExpired; return s }
        if let r = s.recovery, r.status == "approved", let eff = r.effectiveAt, t >= eff { s.state = .endedRecovery }
        return s
    }
}

/// Restoring or merging session information may only make a lock STRICTER.
/// Mirrors `merge_lock_on_restore` in tests/reference/igref.py.
public enum LockMerge {
    public static func merge(local: LockSession?, backup: LockSession?, server: LockSession?) -> LockSession? {
        let cands = [local, backup, server].compactMap { $0 }
        guard !cands.isEmpty else { return nil }
        if let server, server.state == .endedExpired || server.state == .endedRecovery { return server }
        let active = cands.filter { $0.state.isLocked }
        guard let strictest = active.max(by: { $0.endsAt < $1.endsAt }) else {
            return cands.max(by: { $0.endsAt < $1.endsAt })
        }
        var out = strictest
        out.layers = Array(Set(active.flatMap(\.layers))).sorted()
        out.endsAt = active.map(\.endsAt).max()!
        return out
    }
}

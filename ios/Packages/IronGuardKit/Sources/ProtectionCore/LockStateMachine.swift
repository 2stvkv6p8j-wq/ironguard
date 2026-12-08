import Foundation

/// Client lock-engine state machine. Pure: (state, event) -> state. Side effects are
/// performed by the orchestrator, which feeds results back as events.
public enum LockPhase: Equatable, Sendable {
    case unconfigured
    case ready
    case activating(step: ProtectionLayer?, completed: Int, total: Int)
    case active
    case activeWithGaps(Set<ProtectionLayer>)
    case repairing(ProtectionLayer)
    case recoveryPending(effectiveAt: Date?)
    case expired
    case failed(LockFailure)
}

public enum LockFailure: Equatable, Sendable {
    case serverRejected(String)     // e.g. commitment rules, validation
    case noLayerActivated            // nothing could be applied -> do not show "locked"
    case offlineCannotCreate         // a lock is a server-backed commitment; offline creation is refused
}

public enum LockEvent: Equatable, Sendable {
    case setupComplete
    case setupIncomplete
    case lockRequested(total: Int)
    case layerStarted(ProtectionLayer, index: Int)
    case activationFinished(failed: Set<ProtectionLayer>, succeeded: Set<ProtectionLayer>)
    case serverRejected(String)
    case offline
    case healthChanged(failing: Set<ProtectionLayer>)
    case repairStarted(ProtectionLayer)
    case repairEnded
    case recoveryRequested(effectiveAt: Date?)
    case recoveryCancelled
    case sessionEnded
    case acknowledgeFailure
}

public struct LockStateMachine: Sendable {
    public private(set) var phase: LockPhase

    public init(phase: LockPhase = .unconfigured) { self.phase = phase }

    @discardableResult
    public mutating func send(_ e: LockEvent) -> LockPhase {
        phase = Self.next(phase, e)
        return phase
    }

    public static func next(_ s: LockPhase, _ e: LockEvent) -> LockPhase {
        switch (s, e) {
        case (.unconfigured, .setupComplete), (.ready, .setupComplete): return .ready
        case (.ready, .setupIncomplete): return .unconfigured
        case (.ready, .lockRequested(let total)): return .activating(step: nil, completed: 0, total: total)
        // Duplicate taps while activating are ignored (idempotent).
        case (.activating, .lockRequested): return s
        case (.activating(_, _, let total), .layerStarted(let l, let i)): return .activating(step: l, completed: i, total: total)
        case (.activating, .serverRejected(let code)): return .failed(.serverRejected(code))
        case (.activating, .offline): return .failed(.offlineCannotCreate)
        case (.activating, .activationFinished(let failed, let ok)):
            if ok.isEmpty { return .failed(.noLayerActivated) }
            return failed.isEmpty ? .active : .activeWithGaps(failed)
        case (.active, .healthChanged(let failing)), (.activeWithGaps, .healthChanged(let failing)):
            return failing.isEmpty ? .active : .activeWithGaps(failing)
        case (.active, .repairStarted(let l)), (.activeWithGaps, .repairStarted(let l)): return .repairing(l)
        case (.repairing, .repairEnded): return .active
        case (.active, .recoveryRequested(let d)), (.activeWithGaps, .recoveryRequested(let d)): return .recoveryPending(effectiveAt: d)
        case (.recoveryPending, .recoveryCancelled): return .active
        case (.active, .sessionEnded), (.activeWithGaps, .sessionEnded), (.recoveryPending, .sessionEnded),
             (.repairing, .sessionEnded): return .expired
        case (.expired, .setupComplete): return .ready
        case (.failed, .acknowledgeFailure): return .ready
        // There is deliberately no transition from a locked phase to .ready on user request.
        default: return s
        }
    }

    public var isLocked: Bool {
        switch phase {
        case .active, .activeWithGaps, .repairing, .recoveryPending: true
        default: false
        }
    }
}

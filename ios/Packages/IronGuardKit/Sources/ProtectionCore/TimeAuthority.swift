import Foundation

/// Combines signed server time with a monotonic clock to detect local clock jumps.
///
/// * `systemUptime` (ProcessInfo) is monotonic within a boot; wall-clock changes do not move it.
/// * After a server sync we know `serverTime - uptime` = offset. Later, `uptime + offset`
///   estimates true time even if the user changed the wall clock.
/// * Across reboots uptime resets; we fall back to the wall clock but flag uncertainty
///   until the next server sync. See `verdict(endsAt:reading:)` for expiry rules.
/// * This is detection, not immunity: Screen Time schedules (DeviceActivity) run on the
///   OS clock, which the user controls. Documented in THREAT_MODEL.md.
public struct TimeAuthority: Codable, Sendable {
    public var lastServerTime: Double?
    public var uptimeAtSync: Double?
    public var bootSessionID: String?
    public var lastWallClockSeen: Double = 0
    public static let suspiciousJump: Double = 10 * 60

    public init() {}

    public struct Reading: Sendable, Equatable {
        public let estimate: Double
        public let confidence: Confidence
        public let clockAnomaly: Bool
    }

    public enum Confidence: String, Sendable { case serverAnchored, wallClockOnly }

    public mutating func recordServerTime(_ t: Double, uptime: Double, boot: String) {
        lastServerTime = t; uptimeAtSync = uptime; bootSessionID = boot
    }

    public mutating func read(wall: Double, uptime: Double, boot: String) -> Reading {
        defer { lastWallClockSeen = max(lastWallClockSeen, wall) }
        if let st = lastServerTime, let up = uptimeAtSync, boot == bootSessionID {
            let est = st + (uptime - up)
            return Reading(estimate: est, confidence: .serverAnchored, clockAnomaly: abs(wall - est) > Self.suspiciousJump)
        }
        // Wall clock went backwards relative to anything we've seen: anomaly.
        let backwards = wall + Self.suspiciousJump < lastWallClockSeen
        return Reading(estimate: max(wall, lastWallClockSeen), confidence: .wallClockOnly, clockAnomaly: backwards)
    }

    public enum LockClockVerdict: Equatable, Sendable {
        case running
        case ended
        /// Wall clock says the lock is over but we have no server-anchored time:
        /// keep restrictions and ask to go online. Bounded, so nobody is trapped.
        case endedPendingConfirmation
    }

    /// Decide whether the app may run expiry cleanup for a lock with signed end `endsAt`.
    /// A wall clock wound forward can therefore delay protection removal by at most
    /// `offlineConfirmationGrace`, never end it early when time is server-anchored.
    public static func verdict(endsAt: Double, reading: Reading) -> LockClockVerdict {
        if reading.estimate < endsAt { return .running }
        switch reading.confidence {
        case .serverAnchored: return .ended
        case .wallClockOnly:
            return reading.estimate < endsAt + offlineConfirmationGrace ? .endedPendingConfirmation : .ended
        }
    }

    public static let offlineConfirmationGrace: Double = 72 * 3600
}

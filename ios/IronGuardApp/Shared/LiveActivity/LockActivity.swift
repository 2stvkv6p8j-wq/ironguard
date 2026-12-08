import ActivityKit
import Foundation

/// Live Activity for a running lock: end time only. No goal amounts or recovery details on the
/// Lock Screen (privacy: the phone may be seen by others).
public struct LockActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var endsAt: Date
        public var statusKey: String     // "status.protected" | "status.partial" | ...
        public init(endsAt: Date, statusKey: String) { self.endsAt = endsAt; self.statusKey = statusKey }
    }
    public var startedAt: Date
    public init(startedAt: Date) { self.startedAt = startedAt }
}

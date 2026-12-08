import Foundation

/// State shared between the app and its extensions through the App Group container.
/// Extensions run while the phone may be locked, so files use
/// `completeUntilFirstUserAuthentication` (readable after the first unlock since boot).
/// Nothing in here is a secret: secrets live in the Keychain (app only).
public enum IGShared {
    public static let groupID: String = Bundle.main.object(forInfoDictionaryKey: "IGAppGroup") as? String ?? "group.invalid"

    public static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)
    }

    public enum File: String, CaseIterable {
        case lockMirror = "lock_mirror.json"
        case shieldSnapshot = "shield_snapshot.json"
        case shieldEvents = "shield_events.json"
        case screenTimeSelection = "screen_time_selection.json"
        case screenTimeDomains = "screen_time_domains.json"
        case safariRules = "safari_rules.json"
        case bloom = "bloom.bin"
        case bloomParams = "bloom_params.json"
        case policyStatus = "policy_status.json"
        case widgetSnapshot = "widget_snapshot.json"
    }

    public static func url(_ f: File) -> URL? { container?.appendingPathComponent(f.rawValue) }
    public static func imageURL(_ name: String) -> URL? {
        container?.appendingPathComponent("images", isDirectory: true).appendingPathComponent(name)
    }

    public static func read<T: Decodable>(_ type: T.Type, _ f: File) -> T? {
        guard let u = url(f), let d = try? Data(contentsOf: u) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    @discardableResult
    public static func write<T: Encodable>(_ value: T, _ f: File) -> Bool {
        guard let u = url(f), let d = try? JSONEncoder().encode(value) else { return false }
        return writeData(d, to: u)
    }

    @discardableResult
    public static func writeData(_ d: Data, to u: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try d.write(to: u, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch { return false }
    }
}

/// Minimal mirror of the server-backed lock, so extensions can act without the app running.
/// The app is the only writer. Extensions treat a missing/corrupt file as "keep current
/// shields" (fail closed) rather than "unlock".
public struct LockMirror: Codable, Sendable, Equatable {
    public var sessionID: String
    public var endsAt: Double
    public var layers: [String]
    public var state: String           // active | recovery_pending | ended | cancelled
    public var updatedAt: Double
    public init(sessionID: String, endsAt: Double, layers: [String], state: String, updatedAt: Double) {
        self.sessionID = sessionID; self.endsAt = endsAt; self.layers = layers; self.state = state; self.updatedAt = updatedAt
    }
    public func isLocked(now: Double) -> Bool {
        (state == "active" || state == "recovery_pending") && now < endsAt
    }
}

/// What the shield screen shows: the user's own goal and progress, pre-formatted by the app
/// in the user's language (shield extensions are tiny and should not recompute).
public struct ShieldSnapshot: Codable, Sendable, Equatable {
    public var title: String
    public var subtitle: String
    public var goalImageFile: String?
    public var primaryButton: String
    public var secondaryButton: String
    public var hideDetails: Bool
    public init(title: String, subtitle: String, goalImageFile: String?, primaryButton: String, secondaryButton: String, hideDetails: Bool) {
        self.title = title; self.subtitle = subtitle; self.goalImageFile = goalImageFile
        self.primaryButton = primaryButton; self.secondaryButton = secondaryButton; self.hideDetails = hideDetails
    }
}

/// Counts of shield interactions per UTC day. These are the only "blocked attempt" numbers
/// IronGuard can actually measure on-device; DNS/URL-filter denials are not visible to the app.
public struct ShieldEvents: Codable, Sendable, Equatable {
    public var byDay: [Int: Counts] = [:]
    public struct Counts: Codable, Sendable, Equatable { public var shown = 0; public var supportTaps = 0 }
    public init() {}

    public static func record(_ kind: WritableKeyPath<Counts, Int>, now: Date = .now) {
        var ev = IGShared.read(ShieldEvents.self, .shieldEvents) ?? ShieldEvents()
        let day = Int(now.timeIntervalSince1970 / 86_400)
        var c = ev.byDay[day] ?? Counts()
        c[keyPath: kind] += 1
        ev.byDay[day] = c
        // keep ~13 months
        ev.byDay = ev.byDay.filter { $0.key > day - 400 }
        IGShared.write(ev, .shieldEvents)
    }
}

public struct BloomParams: Codable, Sendable, Equatable {
    public var bit_count: Int
    public var hash_count: Int
    public var murmur_seed: UInt32
    public var tag: String
    public init(bit_count: Int, hash_count: Int, murmur_seed: UInt32, tag: String) {
        self.bit_count = bit_count; self.hash_count = hash_count; self.murmur_seed = murmur_seed; self.tag = tag
    }
}

public struct WidgetSnapshot: Codable, Sendable, Equatable {
    public var lockEndsAt: Double?
    public var statusKey: String             // localization key for overall status
    public var gamblingFreeSince: Double?
    public var goalName: String?
    public var goalPercentX100: Int?
    public var goalImageFile: String?
    public var updatedAt: Double
    public init(lockEndsAt: Double?, statusKey: String, gamblingFreeSince: Double?, goalName: String?,
                goalPercentX100: Int?, goalImageFile: String?, updatedAt: Double) {
        self.lockEndsAt = lockEndsAt; self.statusKey = statusKey; self.gamblingFreeSince = gamblingFreeSince
        self.goalName = goalName; self.goalPercentX100 = goalPercentX100; self.goalImageFile = goalImageFile; self.updatedAt = updatedAt
    }
}

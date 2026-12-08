import Foundation

/// Reads the app's own embedded provisioning profile (present in development, ad-hoc and
/// sideloaded builds; absent in App Store / TestFlight builds, which Apple re-signs).
/// The file is a CMS-signed plist; we extract the XML plist without verifying the CMS
/// signature - it is used only to WARN about expiry, never for a security decision.
public struct ProvisioningInfo: Equatable, Sendable {
    public var name: String?
    public var teamName: String?
    public var teamID: String?
    public var creationDate: Date?
    public var expirationDate: Date
    public var isDevelopment: Bool          // get-task-allow
    public var provisionsAllDevices: Bool   // enterprise
    public var isFreeTeamLikely: Bool       // 7-day profiles are characteristic of free personal teams

    public enum Urgency: Equatable, Sendable { case fine, soon(days: Int), urgent(hours: Int), expired }

    public func urgency(now: Date) -> Urgency {
        let left = expirationDate.timeIntervalSince(now)
        if left <= 0 { return .expired }
        if left < 48 * 3600 { return .urgent(hours: Int(left / 3600)) }
        if left < 14 * 86_400 { return .soon(days: Int(left / 86_400)) }
        return .fine
    }

    /// Notification schedule: 14, 7, 3, 1 days and 6 hours before expiry (only future ones).
    public func reminderDates(now: Date) -> [Date] {
        let day: TimeInterval = 86_400
        let offsets: [TimeInterval] = [14 * day, 7 * day, 3 * day, day, 6 * 3600]
        return offsets.map { expirationDate.addingTimeInterval(-$0) }.filter { $0 > now }
    }
}

public enum ProvisioningProfileReader {
    public static func readEmbedded(bundle: Bundle = .main) -> ProvisioningInfo? {
        guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return nil }
        return parse(data)
    }

    public static func parse(_ data: Data) -> ProvisioningInfo? {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex) else { return nil }
        let xml = data[start.lowerBound..<end.upperBound]
        guard let plist = try? PropertyListSerialization.propertyList(from: xml, format: nil) as? [String: Any],
              let exp = plist["ExpirationDate"] as? Date else { return nil }
        let ent = plist["Entitlements"] as? [String: Any]
        let created = plist["CreationDate"] as? Date
        let lifetime = created.map { exp.timeIntervalSince($0) } ?? .infinity
        return ProvisioningInfo(
            name: plist["Name"] as? String,
            teamName: plist["TeamName"] as? String,
            teamID: (plist["TeamIdentifier"] as? [String])?.first,
            creationDate: created,
            expirationDate: exp,
            isDevelopment: (ent?["get-task-allow"] as? Bool) ?? false,
            provisionsAllDevices: (plist["ProvisionsAllDevices"] as? Bool) ?? false,
            isFreeTeamLikely: lifetime <= 8 * 86_400)
    }
}

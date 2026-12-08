import CryptoKit
import Foundation
import IGCore
import SafariServices
import WidgetKit

/// Downloads the signed blocklist release and installs its artifacts into the App Group.
/// Order of trust: pinned release key -> manifest bytes -> per-file SHA-256 -> install.
/// A failed or unverifiable update never replaces the last good policy.
struct PolicyStatus: Codable, Sendable, Equatable {
    var version: String
    var fetchedAt: Date
    var denyProbes: [String]
    var allowProbes: [String]
    var counts: [String: Int]
    var staleAfterHours: Int
    func isStale(now: Date) -> Bool { now.timeIntervalSince(fetchedAt) > Double(staleAfterHours) * 3600 }
}

struct PolicySync {
    let api: APIClient
    static let safariBlockerID = (Bundle.main.bundleIdentifier ?? "") + ".safari"

    private struct Manifest: Decodable {
        struct FileInfo: Decodable { let sha256: String; let bytes: Int }
        struct Bloom: Decodable { let bit_count: Int; let hash_count: Int; let murmur_seed: UInt32; let tag: String }
        struct Probes: Decodable { let deny: [String]; let allow: [String] }
        let version: String
        let files: [String: FileInfo]
        let bloom: Bloom?
        let probes: Probes?
        let counts: [String: Int]?
        let stale_threshold_hours: Int?
    }

    enum SyncError: Error { case untrusted, integrity(String) }

    func run(current: PolicyStatus?) async throws -> PolicyStatus {
        let envData = try await api.policyManifest()
        let env = try JSONDecoder().decode(ManifestEnvelope.self, from: envData)
        let bytes: Data
        do { bytes = try env.verifiedBytes(keys: api.policyKeys) } catch { throw SyncError.untrusted }
        let m = try JSONDecoder().decode(Manifest.self, from: bytes)
        if let current, current.version == m.version, IGShared.url(.safariRules).map({ FileManager.default.fileExists(atPath: $0.path) }) == true {
            var s = current; s.fetchedAt = .now; return s
        }

        // Download into memory, verify every hash, and only then install (all-or-nothing).
        let wanted: [(String, IGShared.File)] = [("safari_rules.json", .safariRules), ("bloom.bin", .bloom),
                                                 ("screen_time_priority.json", .screenTimeDomains)]
        var staged: [(Data, IGShared.File)] = []
        for (name, dest) in wanted {
            guard let info = m.files[name] else { continue }
            let (data, _) = try await api.artifact(name, etag: nil)
            guard let data, SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == info.sha256 else {
                throw SyncError.integrity(name)
            }
            staged.append((data, dest))
        }
        for (data, dest) in staged { if let u = IGShared.url(dest) { IGShared.writeData(data, to: u) } }
        if let b = m.bloom {
            IGShared.write(BloomParams(bit_count: b.bit_count, hash_count: b.hash_count, murmur_seed: b.murmur_seed, tag: b.tag), .bloomParams)
        }
        try? await SFContentBlockerManager.reloadContentBlocker(withIdentifier: Self.safariBlockerID)
        let status = PolicyStatus(version: m.version, fetchedAt: .now, denyProbes: m.probes?.deny ?? [],
                                  allowProbes: m.probes?.allow ?? [], counts: m.counts ?? [:],
                                  staleAfterHours: m.stale_threshold_hours ?? 48)
        IGShared.write(status, .policyStatus)
        return status
    }

    /// Stable hash of the configuration a lock was created with (sent to the server).
    static func configHash(layers: [String], policyVersion: String, selectionData: Data?) -> String {
        var h = SHA256()
        h.update(data: Data(layers.sorted().joined(separator: ",").utf8))
        h.update(data: Data(policyVersion.utf8))
        if let selectionData { h.update(data: selectionData) }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

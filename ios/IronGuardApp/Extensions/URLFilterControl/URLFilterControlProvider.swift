import Foundation
import NetworkExtension

/// Control provider for NEURLFilterManager (iOS 26+). The system calls it to obtain the
/// Bloom-filter prefilter; URLs that hit the prefilter are confirmed against the owner's PIR
/// server through Apple's privacy (OHTTP) relay, so neither IronGuard nor the relay learns the
/// full URL.
///
/// The app downloads `bloom.bin` + `bloom_params.json` from a signed policy release and writes
/// them into the App Group; this provider only hands them to the system.
///
/// API shape follows Apple's NEURLFilterControlProvider documentation as reviewed in Dec 2026.
/// Confirm against Xcode 27's URL Filter extension template on first build (docs/ENTITLEMENTS.md).
final class URLFilterControlProvider: NEURLFilterControlProvider {
    override func start() async throws {}

    override func stop(reason: NEProviderStopReason) async throws {}

    override func fetchPrefilter(existingPrefilterTag: String?) async throws -> NEURLFilterPrefilter? {
        guard let params = IGShared.read(BloomParams.self, .bloomParams),
              let src = IGShared.url(.bloom),
              FileManager.default.fileExists(atPath: src.path) else {
            // No verified policy yet: returning nil keeps whatever prefilter the system has.
            return nil
        }
        if existingPrefilterTag == params.tag { return nil }
        // The system takes ownership of a temporary file; never hand it the shared original.
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ig-prefilter-\(params.tag).bin")
        try? FileManager.default.removeItem(at: tmp)
        try FileManager.default.copyItem(at: src, to: tmp)
        return NEURLFilterPrefilter(data: .temporaryFilepath(tmp), tag: params.tag,
                                    bitCount: params.bit_count, hashCount: params.hash_count,
                                    murmurSeed: params.murmur_seed)
    }
}

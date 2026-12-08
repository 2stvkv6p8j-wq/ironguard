import BackupCore
import Foundation
import IGCore
import ProtectionCore

/// Keeps a lock alive across the things that interrupt a sideloaded/developer-signed app:
/// provisioning-profile expiry, reinstall, device restore.
///
/// What it can do (see docs/PROTECTION_CONTINUITY.md for the research):
///  - warn before the embedded provisioning profile expires, with a renewal tutorial;
///  - remember the server-signed lock in three places (Keychain, iCloud key-value store,
///    iCloud Drive backup) so a reinstall restores the ORIGINAL deadline automatically;
///  - detect gaps (app not running, reinstall, signing expiry) and record them as interruptions.
/// What it cannot do: keep app-based layers running after the profile expires. iOS stops
/// launching the app and its extensions; only the DNS configuration profile (installed from
/// Settings, independent of app signing) is designed to keep working.
enum ContinuityService {
    static let kvLockKey = "ig.lock.envelope"
    static let kvLocalKey = "ig.lock.local"
    static let aliveGap: TimeInterval = 36 * 3600

    // MARK: provisioning

    static func provisioning() -> ProvisioningInfo? { ProvisioningProfileReader.readEmbedded() }

    // MARK: lock anchors

    static func storeAnchors(envelope: SignedEnvelope?, local: LockSession?) {
        let enc = JSONEncoder()
        if let envelope, let d = try? enc.encode(envelope) {
            try? Keychain.set(d, .lockAnchor)
            NSUbiquitousKeyValueStore.default.set(d, forKey: kvLockKey)
        }
        if let local, let d = try? enc.encode(local) { NSUbiquitousKeyValueStore.default.set(d, forKey: kvLocalKey) }
        NSUbiquitousKeyValueStore.default.synchronize()
    }

    /// The strictest lock any anchor knows about. Signed anchors are verified; the unsigned
    /// local copy is allowed only because LockMerge can use it to EXTEND, never to shorten.
    static func recoverAnchoredLock(serverKeys: [TrustedKey], now: Date) -> (LockSession?, SignedEnvelope?) {
        let dec = JSONDecoder()
        var best: (LockSession, SignedEnvelope)?
        for data in [Keychain.get(.lockAnchor), NSUbiquitousKeyValueStore.default.data(forKey: kvLockKey)].compactMap({ $0 }) {
            guard let env = try? dec.decode(SignedEnvelope.self, from: data),
                  let s = try? env.verified(SessionEnvelopePayload.self, keys: serverKeys).session else { continue }
            if best == nil || s.endsAt > best!.0.endsAt { best = (s, env) }
        }
        let local = NSUbiquitousKeyValueStore.default.data(forKey: kvLocalKey).flatMap { try? dec.decode(LockSession.self, from: $0) }
        let merged = LockMerge.merge(local: local?.reconciled(at: now), backup: nil, server: best?.0.reconciled(at: now))
        return (merged, best?.1)
    }

    static func clearAnchors() {
        Keychain.delete(.lockAnchor)
        NSUbiquitousKeyValueStore.default.removeObject(forKey: kvLockKey)
        NSUbiquitousKeyValueStore.default.removeObject(forKey: kvLocalKey)
    }

    // MARK: install / gap detection

    /// True when the app's data container is fresh but the Keychain remembers a previous
    /// install - i.e. the app was deleted and installed again (or the profile expired and
    /// the user reinstalled).
    static func isReinstall(hasLocalData: Bool) -> Bool {
        let marker = Keychain.get(.installMarker) != nil
        if !marker { try? Keychain.set(Data("1".utf8), .installMarker) }
        return marker && !hasLocalData
    }

    static func detectGap(lastAlive: Date?, now: Date, locked: Bool, provisioning: ProvisioningInfo?) -> Interruption? {
        guard locked, let lastAlive, now.timeIntervalSince(lastAlive) > aliveGap else { return nil }
        // If the profile had already expired by the time of the gap, the gap is most likely
        // the app being unable to launch.
        let kind: Interruption.Kind = (provisioning.map { $0.expirationDate < now && $0.expirationDate > lastAlive } ?? false)
            ? .signingExpired : .appNotRunning
        return Interruption(kind: kind, from: lastAlive, to: now)
    }
}

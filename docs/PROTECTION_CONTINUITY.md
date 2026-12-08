# Protection continuity: certificate expiry, reinstall, backup

This page explains what happens to IronGuard's protection when the app's signing expires, when it is reinstalled, or when the phone is restored. It also explains what IronGuard does about each case. **IronGuard does not promise uninterrupted protection.** iOS does not let any app keep its own code running after its signature expires.

## 1. Why signing expires

| How you installed IronGuard | Profile lifetime | Source |
|---|---|---|
| Xcode with a free Personal Team | 7 days, and **Network Extension and Family Controls are not available at all** | [Apple: compare memberships](https://developer.apple.com/support/compare-memberships); [DTS answer](https://developer.apple.com/forums/thread/746373) |
| Xcode with a paid Apple Developer Program team (development profile) | Up to 1 year, and ends earlier if the membership lapses | Apple Developer account help |
| TestFlight | 90 days per build | App Store Connect help |
| App Store | Does not expire. Apple re-signs the app, and it has no embedded profile. | n/a |

IronGuard reads its own embedded profile (`ProvisioningProfileReader`) **only to warn you**. It never uses the profile for a security decision.

## 2. What keeps working after expiry (research summary)

When the profile expires, iOS refuses to launch the app **and its extensions**. Below is our best understanding of the effect on each layer, based on how each mechanism is built. **None of these rows has been tested on a device yet.** The test procedure in TEST_REPORT.md (§ "Expiry drill") must be run and this table updated.

| Layer | Expected after expiry | Reasoning |
|---|---|---|
| **DNS configuration profile** (`.mobileconfig`, installed through Settings) | **Keeps working** | A system configuration that does not depend on the app's code signature (`backend/dns/make_profile.py`). This is IronGuard's recommended expiry-proof layer. |
| DNS set from the app (`NEDNSSettingsManager`) | Uncertain; may keep resolving through DoH | The system stores the settings, but they belong to the app's configuration |
| URL filter (`NEURLFilterManager`) | Likely stops or degrades | It depends on the app's control-provider extension, which can no longer launch |
| Screen Time shields (ManagedSettings) | Uncertain | The system stores the settings, but the shield UI extension cannot launch. iOS may show a default shield or drop the store. |
| Safari content blocker | Likely disabled | The extension's code signature is invalid |
| Widgets, Live Activity, notifications | Stop updating | App processes cannot run |
| Server session, guardian | **Unaffected** | Held on the server; the guardian sees health reports stop |

## 3. What IronGuard does about it

1. **Warns early.** Local notifications go out 14, 7, 3 and 1 days and 6 hours before expiry. Settings › Continuity shows a countdown banner, and there is a step-by-step **renewal tutorial**: reconnect the phone, open the project, press Run. Renewing keeps all data, because the container survives re-signing with the same bundle id and team.
2. **Recommends the DNS profile** as a second wall that survives expiry. You choose to install it; IronGuard never installs it silently.
3. **Detects interruptions** (`ContinuityService.detectGap`). If the app was not alive for longer than its heartbeat window, if a reinstall is detected, or if the profile has expired, an `Interruption` is recorded with its cause and duration. It appears in Journey as "could not verify". It **never resets gambling-free time**.
4. **Restores the original deadline automatically after a reinstall.** The server-signed session is anchored in three places: the Keychain (survives app deletion), the iCloud key-value store, and the backup. On first launch, `recoverAnchoredLock` verifies the anchors, `LockMerge` combines them with the server session, and the lock resumes with its **original** end date. The user only has to re-approve the iOS permission prompts (Screen Time, DNS, Safari), which iOS requires after a reinstall.
5. **Backup stays available during a lock.** Creating, exporting and restoring a backup are never blocked, because a backup can't weaken a lock:
   - Restoring merges stricter-only (later end, more layers).
   - Verified statistics are rebuilt only from receipts signed by the server.
   - Self-reported data (goals, journey, journal) is restored as it was and marked "restored".

## 4. Backup format and recovery code

- **Recovery code:** 128 random bits shown as 27 Crockford base32 characters, `XXXXX-XXXXX-XXXXX-XXXXX-XXXXX-XX`. It includes a check character and tolerates typos (O→0, I/L→1, any case). It is stored in the Keychain. It syncs through iCloud Keychain only if you turn on automatic iCloud backup (needed so a new phone can open that backup). The user can copy it or reveal it at any time.
- **IGBK v1 file:** `magic "IGBK" | version 1 | salt(16) | nonce(12) | AES-256-GCM(ciphertext‖tag)`. The key is HKDF-SHA256(secret, salt, "ironguard-backup-v1"). The 33-byte header is authenticated data. The plaintext is DEFLATE-compressed JSON.
- **Automatic iCloud backup:** optional. It runs about once a day when the app is active, and right after a lock starts. It is written to the app's own iCloud Drive container.
- **Never in a backup:** the Screen Time passcode (IronGuard never has it), Apple Account data, FamilyControls tokens (tied to the device, so you pick apps again), and private keys.

## 5. Honest wording in the app

The app says, for example: "While your profile is valid and these layers show Verified, IronGuard is blocking. If the profile expires, the app-based walls stop until you renew. Your DNS profile, if installed, keeps working." It never says "you are protected 24/7".

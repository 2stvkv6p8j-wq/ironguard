# Threat model

IronGuard is a **voluntary commitment device**. The main "adversary" is the user's own future self in a moment of craving. That person owns the phone and knows its passcode. IronGuard's goal is to **add friction and time, and make changes visible**, not to make bypass impossible. On an unsupervised iPhone, the device owner can always change Settings. Pretending otherwise would be a false promise.

User-facing text never describes how to get around a protection. This document names *classes* of bypass so the design can answer each one. It does not give steps.

## Assets

| Asset | Why it matters |
|---|---|
| Lock commitment (end date, layers, recovery mode) | Its integrity is the product |
| Verified-protection statistics | Must not be fakeable, or they lose meaning for the user and their guardian |
| Gambling-free journey, goals, journal | Private and personal; must survive reinstalls |
| Recovery code and backups | Must restore progress without becoming a way to unlock |
| Device signing key (Secure Enclave) | Authenticates the device to the control plane |
| Release signing key, server key | A compromise would let an attacker push weaker blocklists or forge receipts |

## Threats and mitigations

| # | Threat | Mitigation | Residual risk |
|---|---|---|---|
| T1 | Ending the lock early from the app | The server refuses to shorten (`commitment_forbids_shortening`). Early release needs a cooldown of 24 to 168 hours, during which protection stays fully on, or a guardian's approval. | None in-app |
| T2 | Turning layers off in iOS Settings | iOS allows this. IronGuard detects it on the next check, shows a gap, notifies the user and tells the guardian through health reports. Optional removal restriction. A Screen Time passcode held by a trusted person, set by the user in iOS, is recommended. | **Accepted**, because iOS gives the owner this right |
| T3 | Deleting the app | Opt-in `denyAppRemoval`. Anchors restore the original deadline on reinstall, and the server session survives. | Deleting the app removes its app-based layers. A DNS profile installed separately survives. |
| T4 | Moving the clock forward to "expire" the lock | `TimeAuthority` uses signed server time plus a monotonic clock. Expiry cleanup needs server-anchored time. Offline, restrictions stay on (with a 72-hour grace before the app asks to go online). | DeviceActivity schedules follow the OS clock. IronGuard schedules never *remove* shields, so the impact is low. |
| T5 | Restoring an old backup or editing a backup to shorten a lock | IGBK is authenticated with AES-GCM. `LockMerge` only accepts a stricter result. The server session is authoritative. | None |
| T6 | Faking verified statistics | Verified days come only from health receipts signed by the server and checked against the pinned key, and receipts carry the server's timestamp. Self-reported data is labelled as such. | The device reports its own layer health. A modified build could lie, which is why the stats say "device-reported health, server-timestamped". App Attest is optional. |
| T7 | Forged or weakened blocklist | Releases are signed with Ed25519, and the app pins the policy keys. Each file has a SHA-256 hash. A delta guard rejects releases that remove too much. Rollback is possible. Installs are all-or-nothing. | A compromised signing key; see OPERATIONS.md for rotation |
| T8 | Network attacker (MITM) | TLS everywhere. Responses are signed and pinned, so even a CA compromise cannot forge sessions or receipts. Requests are signed with a timestamp and nonce, so replays are rejected. | Denial of service, which leaves layers fail-safe or fail-open as documented |
| T9 | Server compromise | Signing keys are kept separate. The server stores no browsing history, no app identities and no bank data. | The attacker could end sessions; devices would show "ended by server". |
| T10 | Guardian abuse (coercive control) | The guardian sees only layer health and lock state. They have no location, no browsing data and no remote lock. The guardian is opt-in only. Deleting server data (`DELETE /v1/me`) removes every link. A dedicated "unpair" endpoint is not built yet (see KNOWN_LIMITATIONS). | Social risk, explained in onboarding |
| T11 | Recovery code theft | 128-bit secret, stored in the Keychain (iCloud Keychain only if the user opts in). It decrypts backups but **cannot** unlock anything. | Privacy of backup contents |
| T12 | Profile expiry silently drops protection | Warnings at 14, 7, 3 and 1 days and 6 hours, a renewal tutorial, interruption detection and a recommended DNS profile. See PROTECTION_CONTINUITY.md. | Real: app-based layers stop when the profile expires |
| T13 | Privacy leak through the URL filter | PIR and an OHTTP relay mean neither the server nor Apple learns the URL. The Bloom prefilter runs locally. | The relay requires Apple onboarding before release |

## Out of scope

Jailbroken devices, supervised or MDM devices, other devices or computers, and physical coercion.

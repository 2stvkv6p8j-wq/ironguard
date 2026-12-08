# Architecture

```
 iPhone                                                   Owner's server (single host, Docker Compose)
 ┌──────────────────────────────────────────────┐         ┌────────────────────────────────────────────┐
 │ IronGuard app (SwiftUI, @Observable AppModel)│  HTTPS  │ Caddy (TLS, only public ports 443/80)      │
 │  ├─ ProtectionOrchestrator ── adapters ───────┼────────►│  ├─ control-plane (WSGI, SQLite)           │
 │  │   DNS · URL filter · Screen Time · Safari │ signed  │  │   sessions · receipts · guardian · GDPR │
 │  ├─ PolicySync (signed releases)             │ requests│  ├─ AdGuard Home (DoH only, no port 53)    │
 │  ├─ Savings / Recovery engines (IronGuardKit)│         │  └─ PIR service (apple/pir-service-example)│
 │  ├─ BackupService · ContinuityService        │         │ pipeline job (every 6 h) → signed releases │
 │  └─ NotificationService · Live Activity      │         │ dns-sync job → AdGuard filter lists        │
 │ App Group (shared files, no secrets)         │         └────────────────────────────────────────────┘
 │  ├─ URLFilterControl ext (Bloom prefilter)   │
 │  ├─ ShieldConfiguration / ShieldAction ext   │◄── iOS shows shields; IronGuard never sees app identities
 │  ├─ ActivityMonitor ext (daily re-apply)     │
 │  ├─ SafariBlocker ext (compiled rules)       │
 │  └─ Widgets + Live Activity                  │
 └──────────────────────────────────────────────┘
```

## Principles

1. **Honest state.** Every layer reports one of the `LayerHealth` values. The UI, the mascot's mood and the statistics all come from that state. Nothing is decorative.
2. **The server holds the commitment; the device enforces it.** A lock is a server session signed with Ed25519. It can only be extended or strengthened. Ending early needs either a cooldown that runs out, or a guardian's approval (`sessions.py`).
3. **Fail safe, not fail locked forever.** Uncertain time keeps restrictions on and asks the user to go online. A bounded grace (72 hours) means nobody is trapped by a dead server (`TimeAuthority`).
4. **One source of truth per format.** Every format shared between Swift and Python (signed envelopes, request signing, backups, recovery codes, Bloom filter) is specified by `tests/reference/igref.py` and pinned with test vectors that both languages test against.

## iOS app

- **`AppModel`** (`@MainActor @Observable`, a singleton) owns `AppData`, which is persisted as one JSON file with complete file protection. It also owns the `LockStateMachine` and the services, and it runs `afterChange()`. That step refreshes the shield snapshot, widgets and notifications after every change.
- **`ProtectionOrchestrator`** (IronGuardKit) runs adapters in `ProtectionLayer.activationOrder`. The order is: prerequisites, then network layers, then UI layers, then high-impact device restrictions. If one layer fails, the others still start.
- **Adapters** (`App/Adapters/Adapters.swift`) each implement `availability`, `apply` and `verify`.
- **`PolicySync`** downloads `/v1/policy/manifest` and checks it against the pinned *policy* keys. It then checks the SHA-256 of every artifact and installs all files into the App Group atomically (all or nothing). The files are the Bloom filter, Safari rules and Screen Time priority domains.
- **`APIClient`** (an actor) signs each request with a Secure Enclave P-256 key. The canonical string is `METHOD\nPATH?QS\nTS\nNONCE\nsha256(body)`, and the headers are `X-IG-Device`, `X-IG-Timestamp`, `X-IG-Nonce` and `X-IG-Signature`. Responses are envelopes signed by the server and verified against pinned server keys, byte-exact over `payload_json`.
- **Extensions** share only non-secret files through the App Group: the lock mirror, shield snapshot, event counters, Bloom filter and rules. The ActivityMonitor extension *re-applies* shields once a day and never removes them.

## IronGuardKit (Swift package; no UIKit or network)

| Module | Responsibility |
|---|---|
| `IGCore` | `SignedEnvelope` (Ed25519 verify), `Money` (minor units, ISO 4217), `CalendarDay` |
| `ProtectionCore` | `ProtectionLayer`, `LayerHealth`, `LockSession`, `LockStateMachine`, `TimeAuthority`, `LockMerge` (stricter-only), `ProtectionOrchestrator` |
| `SavingsCore` | Goals, ledger, recurring income, required daily, weekly and monthly amounts, ahead or behind in € and days, pace forecast, milestones |
| `RecoveryCore` | Gambling-free summary, verified days from receipts, streaks, uptime, calendar, achievements (deterministic, never random) |
| `BackupCore` | Recovery code (Crockford base32, 128 bits plus a check character), IGBK v1 encryption, `RestorePlanner` anti-tamper rules, provisioning-profile reader |
| `DesignSystem` | Tokens, components, the 24-pt icon set, and the Ferro mascot |

## Backend

| Component | Notes |
|---|---|
| `control-plane` | Standard-library WSGI and SQLite, behind Caddy. Every mutation is audited. Rate limits and nonce replay protection. Optional App Attest hook. API: `backend/control-plane/openapi.yaml`. |
| `blocklist-pipeline` | Steps: `fetch` (allow-listed hosts, size caps, minimum entry counts), `build` (normalise with PSL, add exceptions and essential domains, delta guard, Bloom, Safari rules, priority list, DNS lists, signed manifest), `verify`, `rollback`, `status`. The signing key is encrypted at rest with a passphrase. |
| `dns` | `sync_adguard.py` pushes verified release lists to AdGuard Home and registers per-device client ids (an HMAC of the device id). `probe.py` checks synthetic deny and allow names. `make_profile.py` builds a transparent DoH `.mobileconfig`. |
| `infra/pir` | Builds Apple's PIR reference service at a pinned commit and loads the release's URL list |

## Key data flows

**Lock.** The user taps LOCK. The app builds a plan and sends `POST /v1/sessions`, which returns a signed session. The orchestrator applies the layers with animated progress. The app stores anchors in the Keychain, iCloud key-value storage and the backup. It then sends a health report, which returns a signed receipt, and makes an automatic backup.

**Daily.** A background refresh and the DeviceActivity heartbeat check the layers again. The health report produces a receipt, which counts as a verified day. The policy syncs too.

**Reinstall.** The data container is fresh but the Keychain has anchors. `recoverAnchoredLock` verifies them against the server keys. `LockMerge` then combines them with the server session, and the original deadline comes back. The user re-approves the iOS permissions.

**Restore.** IGBK is decrypted with the recovery code. `RestorePlanner` makes sure that locks only get stricter, that verified statistics come only from receipts, and that self-reported data is marked as restored.

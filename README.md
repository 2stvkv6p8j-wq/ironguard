# IronGuard

[![CI](https://github.com/2stvkv6p8j-wq/ironguard/actions/workflows/ci.yml/badge.svg)](https://github.com/2stvkv6p8j-wq/ironguard/actions/workflows/ci.yml)

IronGuard is a native iPhone app for people who choose to restrict their own access to gambling. It also helps them rebuild, with savings goals and recovery tracking. It is aimed at the EU, with Latvia as its first market, and ships in English, Latvian and Russian.

You press one big **LOCK** button and choose how long the lock lasts (24 hours to 1 year, or a custom time). IronGuard then turns on every protection layer that iOS allows and that it can confirm is working. It never claims a protection it cannot check.

> **Status, honestly:** GitHub Actions builds the whole iOS app (Swift 6 strict concurrency, 7 targets, Xcode 26.6) for the simulator and for iPhone, **unsigned**, on every push. It runs the 20 Swift unit tests and 103 Python tests (102 pass, 1 is a macOS-only placeholder). The app has **not yet been run on a real iPhone**: that needs your own signing (see [docs/IPHONE_INSTALL.md](docs/IPHONE_INSTALL.md)). See [docs/TEST_REPORT.md](docs/TEST_REPORT.md).

## What is in the box

| Area | Where | What it does |
|---|---|---|
| iOS app | `ios/IronGuardApp` | SwiftUI app with tabs Protect, Money, Journey and Settings, plus onboarding. It has 6 extensions: URL filter control provider, Screen Time shield configuration, shield action, device-activity monitor, Safari content blocker, and widgets with a Live Activity. |
| Core logic | `ios/Packages/IronGuardKit` | Platform-free Swift packages: lock state machine and time authority, signed envelopes, savings engine, recovery engine, backup crypto, and the design system with Ferro the mascot. |
| Control plane | `backend/control-plane` | A small WSGI service. It stores signed lock sessions that can only be extended, handles cooldown and guardian recovery, issues health receipts and guardian pairing, and supports GDPR export and deletion. |
| Blocklist pipeline | `backend/blocklist-pipeline` | Fetches licensed gambling blocklists, then normalises, de-duplicates and guards against large deltas. It compiles a Bloom prefilter, Safari rules, Screen Time priority domains and DNS lists, and produces Ed25519-signed releases with rollback. |
| DNS | `backend/dns`, `infra/adguard` | AdGuard Home behind Caddy, reachable only as encrypted DNS (DoH). It uses a per-device client id and includes a synthetic probe. |
| Infra | `infra/` | A Docker Compose stack. Images must be pinned by digest; it includes the PIR service build for the URL filter. |
| Reference and tests | `tests/reference` | A Python reference implementation of every cross-language format (`igref.py`) plus test vectors used by the Swift tests. |
| Design | `design/` | Ferro SVGs in 8 moods, the app icon, a design board (`design/board.html`) and the asset generator. |
| Localisation | `ios/tools` | Key extractor, string table (en/lv/ru) and catalogue generator and checker. |

## Main features

- **One-tap lock** with layers: encrypted DNS, URL filter (PIR plus Bloom), Screen Time app and web shields, Safari content blocker, optional install and removal restrictions, guardian approval, and a Financial Shield checklist. The app reports each layer as *verified*, *active*, *user-confirmed*, *needs action*, *failed* or *not supported*.
- **Commitment you can't quietly undo.** The server holds the lock. Locks can be extended or strengthened but never shortened. To end early you need a cooldown (24 to 168 hours, with protection fully active the whole time) or a guardian's approval.
- **Savings goals:** pictures, targets, deadlines, deposits and withdrawals, recurring income, daily, weekly and monthly targets, ahead or behind in euros and days, a forecast from your own saving pace, milestones, charts and reminders. EUR is the default; other currencies are supported. No bank access.
- **Recovery tracking:** gambling-free time to the minute and a *separate* verified-protection streak. A blocked attempt never resets your gambling-free time, and neither does a protection gap. The app also tracks your longest streak, a calendar, milestones, journaling and a breathing tool, plus an optional, clearly labelled money-saved estimate.
- **Continuity:** an encrypted backup (IGBK) with a 27-character recovery code, optional automatic iCloud backup, and a restore that can only make an active lock *stricter*. The lock deadline survives a reinstall through Keychain, iCloud key-value and server anchors. The app warns before the provisioning profile expires and includes a renewal tutorial.
- **Protection Lab:** checks DNS and URL-filter blocking with synthetic test domains, never real gambling sites.

## Start here

1. [docs/IPHONE_INSTALL.md](docs/IPHONE_INSTALL.md): build and run on your iPhone 17.
2. [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md): deploy the backend (optional for a first look, but required for locks).
3. [docs/CAPABILITY_MATRIX.md](docs/CAPABILITY_MATRIX.md): what each layer can and cannot do.
4. [docs/KNOWN_LIMITATIONS.md](docs/KNOWN_LIMITATIONS.md): read this before trusting IronGuard with your recovery.

Other documents: [ARCHITECTURE](docs/ARCHITECTURE.md) · [THREAT_MODEL](docs/THREAT_MODEL.md) · [PROTECTION_CONTINUITY](docs/PROTECTION_CONTINUITY.md) · [DESIGN_SYSTEM](docs/DESIGN_SYSTEM.md) · [TEST_REPORT](docs/TEST_REPORT.md) · [BLOCKLIST_SOURCES](docs/BLOCKLIST_SOURCES.md) · [PRIVACY](docs/PRIVACY.md) · [ENTITLEMENTS](docs/ENTITLEMENTS.md) · [OPERATIONS](docs/OPERATIONS.md) · [COMPLETION](docs/COMPLETION.md) · [OpenAPI](backend/control-plane/openapi.yaml)

## Running the checks (Windows, macOS or Linux)

```sh
pip install cryptography
cd backend/blocklist-pipeline && python -m unittest discover -s tests -v
cd backend/control-plane      && python -m unittest discover -s tests -v
cd backend/dns                && python -m unittest test_probe test_profile -v
cd tests/reference            && python -m unittest test_igref -v
cd ios                        && python tools/strings.py --check
```

Swift unit tests (`IronGuardKitTests`, 20 tests) run on a Mac with `swift test` in `ios/Packages/IronGuardKit`. CI (`.github/workflows/ci.yml`) runs all of the above, plus the unsigned app builds, on GitHub's macOS 26 runners. Each run's unsigned `.ipa` is kept as a build artifact. It can't be installed until you sign it with your own certificate.

## If you are struggling right now

IronGuard is a tool, not treatment. In Latvia you can self-exclude from all licensed gambling through the national register of self-excluded persons, run by the Lottery and Gambling Supervisory Inspection (now part of the State Revenue Service). Talking to someone helps too: your GP, a counsellor, or a peer group such as Gamblers Anonymous.

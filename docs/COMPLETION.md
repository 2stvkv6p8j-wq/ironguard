# Completion table

Status key:

- **Done, tested:** built and covered by tests that were actually run.
- **Done, untested:** compiles in CI (iOS 26 SDK, simulator and device) but has not run on an iPhone.
- **Partial:** works, with the gap described.
- **Owner:** needs an action only the owner can take.

## Core product

| Requirement | Status | Where | Notes |
|---|---|---|---|
| One big LOCK button, 24 h to 1 year or custom | Done, untested | `LockButton`, `LockSetupView` | Server enforces 1 h to 366 days (`sessions.py`), tested |
| URL filter (NEURLFilter, PIR + Bloom) | Partial | `URLFilterAdapter`, `URLFilterControl`, `bloom.py`, `infra/pir` | Bloom tested. PIR not deployed; OHTTP onboarding is an owner task. |
| Encrypted DNS (DoH) | Done, untested (app) / tested (server parts) | `DNSAdapter`, `backend/dns`, `infra/adguard` | Probe and profile tested; the stack itself has not been run |
| Screen Time (FamilyControls, ManagedSettings, DeviceActivity, shields) | Done, untested | `ShieldPolicy`, 3 extensions | Needs a device |
| Safari content blocker | Done, untested (app) / tested (rules) | `SafariBlocker`, `compile.py` | |
| Guardian mode | Done, tested (server) / untested (app) | `/v1/guardian/*`, `GuardianView` | No unpair endpoint yet |
| Financial Shield checklist + bank letter | Done, untested | `FinancialShieldView` | No bank access, by design |
| Blocklist pipeline (licensed sources, signing, rollback, delta guard) | Done, tested | `backend/blocklist-pipeline` (52 tests) | BetBlocker and VID: owner agreements |
| Control plane (extend-only sessions, recovery, receipts, GDPR) | Done, tested | `backend/control-plane` (31 tests), `openapi.yaml` | |
| Protection Lab (synthetic domains only) | Done, untested (app) / tested (probe) | `ProtectionLab`, `probe.py` | Needs `probe_zone` set |
| Original design, mascot, app icon | Done | `DesignSystem`, `design/`, `Assets.xcassets` | Board checked in a browser |
| English, Latvian, Russian | Done, tested (coverage) | 4 String Catalogs, 618 keys | lv and ru need native review (Owner) |
| Accessibility | Partial | VoiceOver labels, Reduce Motion, Dynamic Type styles | Largest-size layouts need checking on a device |

## Savings goals

| Requirement | Status | Notes |
|---|---|---|
| Picture, target, starting balance, deadline | Done, untested | `Editors.swift` |
| Deposits and withdrawals with notes and dates | Done, untested | |
| Daily, weekly and monthly required amounts; recalculation after any change | Done, tested (igref) / untested (Swift) | `SavingsEngine`; reference tests `test_required_rates_round_up`, `test_dynamic_recalculation…` |
| Ahead or behind in € and days | Done, tested (reference) | `test_ahead_behind_in_cents_and_days` |
| Prediction from saving habits | Done, tested (reference) | `test_prediction_and_no_progress` |
| Recurring and one-time income | Done, tested (reference) | `test_income_reduces_requirement…` |
| Reminders and behind-schedule alerts | Done, untested | `NotificationService` |
| Charts, milestones, statistics | Done, untested | Swift Charts in `GoalDetailView` |
| Gamification that isn't random | Done | Deterministic achievements |
| Goal on the block screen | Done, untested | Shield shows goal picture and progress (can be hidden) |
| EUR default, multiple currencies, no bank access | Done | `Money` (ISO 4217 minor units) |

## Recovery tracking

| Requirement | Status | Notes |
|---|---|---|
| Gambling-free days, hours and minutes | Done, untested | |
| Verified-protection streak kept separate; blocked attempts never reset gambling-free time | Done, tested (reference) | `test_streaks_independent_of_blocks`, `test_only_signed_receipts_count_as_verified` |
| Longest streak, calendar, milestones | Done, untested | |
| Blocked attempts where measurable | Partial | Shield-shown count, opt-in DNS counts. Per-site counts aren't available from iOS. |
| Uptime and interruptions | Done, tested (reference) / untested (app) | `test_protection_streak_and_uptime` |
| Optional, labelled money-saved estimate | Done, tested (reference) | `test_money_estimate` |
| Mascot messages tied to real state | Done, untested | `MascotMessage.pick` |

## Certificate expiry, backup and recovery

| Requirement | Status | Notes |
|---|---|---|
| One-click encrypted backup and a copyable recovery code | Done, tested (crypto) / untested (UI) | IGBK v1, `test_encrypt_decrypt_and_tamper`, `test_code_roundtrip_and_typos` |
| Full restore | Done, tested (merge rules) / untested (UI) | `test_restore_can_only_strengthen_lock` |
| Automatic iCloud backups | Done, untested | Opt-in |
| Provisioning expiry warnings and renewal tutorial | Done, untested | 14, 7, 3, 1 days and 6 h |
| Automatic recovery after reinstall with the original deadline | Done, untested | Keychain, iCloud key-value and server anchors |
| Anti-tamper: no shortening, no faked statistics | Done, tested (server and reference) | |
| Research which protections survive expiry | Partial | Reasoned table in PROTECTION_CONTINUITY.md; expiry drill on a device pending |
| Interruption detection that never resets gambling-free time | Done, untested | |
| Backup available during a lock | Done | Backup can only strengthen a lock |
| No false promises | Done | Wording rules in DESIGN_SYSTEM and PROTECTION_CONTINUITY |

## Documentation

README, IPHONE_INSTALL, CAPABILITY_MATRIX, ARCHITECTURE, THREAT_MODEL, PROTECTION_CONTINUITY, DESIGN_SYSTEM, TEST_REPORT, BLOCKLIST_SOURCES, PRIVACY, ENTITLEMENTS, DEPLOYMENT, OPERATIONS, KNOWN_LIMITATIONS, COMPLETION and `openapi.yaml` are **all done**.

## Owner actions (only you can do these)

1. Join the Apple Developer Program (€99 a year, if you choose) and build on a Mac (IPHONE_INSTALL.md).
2. Fix any compile errors on the first build, then run `swift test` and the device test plan.
3. Request **Family Controls (Distribution)** before TestFlight or the App Store.
4. Rent an EU server and a domain, then deploy (DEPLOYMENT.md). Generate keys on the server, pin image digests and set the PIR commit.
5. Complete Apple's **OHTTP relay onboarding** for the URL filter.
6. Arrange a legal review: the GPL-3.0 HaGeZi data shipped to devices, the privacy notice, and the GDPR Art. 9 basis.
7. Contact BetBlocker and VID for data agreements or feeds.
8. Have native speakers review the Latvian and Russian strings.

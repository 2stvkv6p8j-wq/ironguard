# Test report

**Run date:** 2026-12-08 · **Host:** Windows 11 Pro, Python 3.12.10 · **No Mac was available.** Swift code was neither compiled nor run, so nothing on this page claims it was.

## Automated results (actually run)

| Suite | Command (from the folder shown) | Result |
|---|---|---|
| Blocklist pipeline | `backend/blocklist-pipeline`: `python -m unittest discover -s tests -v` | **52 run, 51 passed, 1 skipped** (`test_apple_cross_check` is an empty placeholder that needs a filter from Apple's BloomFilterTool on macOS; see DEPLOYMENT § 9) |
| Control plane | `backend/control-plane`: `python -m unittest discover -s tests -v` | **31 run, 31 passed** |
| DNS sync, probe and profile | `backend/dns`: `python -m unittest test_probe test_profile -v` | **5 run, 5 passed** |
| Cross-language reference (`igref`) | `tests/reference`: `python -m unittest test_igref -v` | **15 run, 15 passed** |
| Localisation coverage | `ios`: `python tools/strings.py --check` | **618 keys, 0 problems** (every key used in Swift exists in en, lv and ru; format specifiers match) |
| Design asset generation | `python design/tools/make_assets.py` | Completed; the icon was visually inspected |

**Total: 103 Python tests, 102 passed, 1 skipped, 0 failed.**

The localisation checker was also tested against bad input. Introducing a specifier mismatch and a missing key made it report `specifier mismatch in goal.streak %lld [lv]` and `missing key: 'tab.money'`, so it does catch real errors.

### What the Python suites cover

- **Pipeline (52):**
  - Parsers: hosts, domains, wildcard, AdBlock, dnsmasq; overlong lines rejected.
  - Normalisation: IDNA and punycode; IP literals, reserved names and userinfo rejected.
  - PSL handling; precedence of exceptions and essential domains.
  - Fetch: size limit, conditional GET, SSRF refusal, keeping the last good copy when a fetch fails.
  - Bloom filter: no false negatives and a bounded false-positive rate; FNV-1a and murmur3 vectors.
  - Safari rule semantics and limit; Screen Time priority bound.
  - Ed25519 signing: round trip, tampering, unknown key, key rotation, encrypted keygen.
  - Releases: activation, verify, rollback, delta guard, forged or replayed manifests, truncated artifacts.
  - PIR text escaping.
- **Control plane (31):**
  - Request authentication: unsigned, wrong key, body tampering, replay, stale timestamp, proof of possession, duplicate registration, body and rate limits.
  - Sessions: validation, single active session, extend-only, add-only layers, cooldown keeping protection until the delay ends, recovery cancel, expiry, other devices locked out, repair limits.
  - Guardian: pairing (single use, expiry), consent and roles, approve and decline, privacy.
  - Health receipts: signed and dated; free text rejected.
  - Other: per-device DNS client id; manifest and artifact auth; tampered artifacts not served; GDPR export and delete; telemetry opt-in; signed time; unknown routes.
- **DNS (5):** wire-format probe parsing (blocked variants, truncation) and a minimal transparent DoH profile (plain HTTP and mismatches rejected).
- **igref (15):**
  - Recovery code round trip and typo tolerance.
  - IGBK encryption, decryption and tamper detection.
  - Only signed receipts count as verified; restore can only strengthen a lock; fixtures match the reference.
  - Recovery streaks are independent of blocked attempts; protection streak and uptime; money estimate.
  - Savings: ahead or behind in cents and days, recalculation after a deposit or deadline change, income lowering the requirement, required rates rounded up, prediction and the no-progress case, milestones, month-end clamping.

## Not run: Swift (needs macOS and Xcode)

| Item | Status |
|---|---|
| `IronGuardKitTests` (20 tests: `LockAndRestoreTests` 14, `VectorTests` 6, the latter using the same vectors as igref) | **Not run.** Run `swift test` in `ios/Packages/IronGuardKit`. |
| App and extension compile (7 targets) | **Not compiled.** A manual review fixed several Swift 6 concurrency and syntax risks, but expect more. |
| UI, accessibility, localisation truncation | Not run |

## Device test plan (to run on an iPhone 17 with iOS 26)

Record the results in a copy of this table. Use synthetic test domains only.

| # | Test | Expected |
|---|---|---|
| D1 | Onboarding, Screen Time authorization | iOS prompt appears; app shows *Screen Time ready* |
| D2 | Lock 24 h with all available layers | Rings lock in one by one. DNS, Screen Time and Safari show **Verified** or **Needs action** honestly. |
| D3 | Protection Lab → DNS | `deny` test name blocked, `allow` control resolves → **Verified** |
| D4 | Protection Lab → URL filter (PIR deployed) | Deny verdict → **Verified**; otherwise *inconclusive*, never a false "Verified" |
| D5 | Open a picked gambling app | IronGuard shield with the goal picture; the "shown" counter goes up. Gambling-free streak unchanged. |
| D6 | Turn DNS off in Settings | Within one check the app shows a gap (amber), the guardian sees it, and gambling-free time is unchanged |
| D7 | Try to shorten the lock (extend sheet, restore an old backup) | Impossible; the deadline stays the same |
| D8 | Request recovery (cooldown 24 h) | Protection stays on; it ends only after 24 h; cancel works |
| D9 | Wind the clock forward 2 months (offline) | Lock **not** ended; app asks to go online |
| D10 | Delete and reinstall the app, open it online | Original deadline restored automatically; app asks to re-approve permissions; an interruption is recorded |
| D11 | Backup → restore on a second device | Goals, journey and journal restored and marked *restored*; verified days only from receipts |
| D12 | **Expiry drill:** install with a short-lived profile (Personal Team builds cannot use the required capabilities, so use a development profile you then revoke, or a device whose profile you let expire) | Record, for each layer in PROTECTION_CONTINUITY.md § 2, whether it still blocks the synthetic test domain. Update that table. |
| D13 | VoiceOver, Dynamic Type at AX5, Reduce Motion, dark mode | Everything reachable and readable; no clipped lv or ru strings |

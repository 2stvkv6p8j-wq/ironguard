# Known limitations

Read this before relying on IronGuard. It is a tool that adds friction and makes changes visible. It is not a guarantee.

## Platform (iOS): cannot be fixed by IronGuard

1. **The phone's owner can turn layers off in Settings.** This covers DNS, the URL filter, the Safari blocker and Screen Time access. IronGuard detects it and shows a gap, but cannot prevent it. A Screen Time passcode held by a trusted person (an iOS feature you set up yourself) is the strongest counter.
2. **Protection is not continuous across signing expiry.** App-based layers stop when the provisioning profile expires. Only a separately installed DNS profile is expected to keep working (PROTECTION_CONTINUITY.md). This has **not yet been tested on a device**.
3. **Free Apple accounts can't run IronGuard's core layers.** Personal Team signing has no Network Extension or Family Controls, and profiles last 7 days.
4. **Screen Time web shield holds at most 50 domains** (IronGuard uses 49). The URL filter and DNS cover the long tail.
5. **Safari content blocker** works only in Safari and Safari views, with a 150,000-rule limit.
6. **Apps with their own networking** (certificate pinning, built-in DoH, VPNs) can bypass DNS and URL filtering. IronGuard never intercepts TLS.
7. **DeviceActivity schedules follow the device clock.** IronGuard's schedules only ever *re-apply* shields, so moving the clock can't remove them. Lock expiry needs time anchored to the server.
8. **FamilyControls app selections are tied to the device** and can't be backed up. After a reinstall or on a new phone, you pick the apps again.
9. **`NEURLFilter.verdict(for:)`** may answer `allow` even when the filter blocks ([forum](https://developer.apple.com/forums/thread/855454)), so URL-filter verification is often *inconclusive*. A forum also reports `NEURLFilterManager` error 10 after an iOS update ([forum](https://developer.apple.com/forums/thread/840630)).

## Project state: to be done by the owner or in a later version

| # | Item | Impact |
|---|---|---|
| P1 | App **compiles** in CI (simulator and device, unsigned) and Swift unit tests pass, but it has **never run on an iPhone** | Runtime behaviour of every layer is unverified until the device test plan is run |
| P2 | The URL-filter extension compiles as an ExtensionKit extension with point `com.apple.networkextension.url-filter-control`, but this hasn't been checked against Xcode's template at runtime | The system may not load the extension until it is confirmed on a device |
| P3 | **Latvian and Russian translations are machine-assisted drafts** marked `needs_review` in the String Catalogs | A native speaker should review them before release, especially the sensitive recovery wording |
| P4 | Device test plan (TEST_REPORT.md D1–D13), including the **expiry drill**, not executed | The continuity table is reasoning, not measurement |
| P5 | Docker stack not run end to end; PIR image not built | Deployment may need fixes |
| P6 | Apple BloomFilterTool cross-check is an empty, skipped test | Bloom format rests on the murmur3 vectors only |
| P7 | OHTTP relay onboarding with Apple not done | URL filter shows "not deployed" in production builds until it is |
| P8 | No in-app "Blocklist sources" attribution screen; no automatic GPL publication of compiled lists | Licence obligations handled manually (BLOCKLIST_SOURCES.md) |
| P9 | No dedicated guardian **unpair** endpoint; deleting server data removes links | Less convenient |
| P10 | BetBlocker and Latvian VID lists not included (no licence or feed) | Coverage relies on the Block List Project and HaGeZi |
| P11 | App Attest verification is only a hook | A modified build can misreport layer health. Receipts prove *when*, not *what*. |
| P12 | Accessibility at the largest Dynamic Type sizes not checked on a device | Possible clipped layouts |
| P13 | Legal: privacy notice, GDPR Art. 9 basis, data controller, HaGeZi GPL review | Required before public release |

## Things IronGuard deliberately does not do

- Ask for or store your Apple Account password, Screen Time passcode, bank logins or signing keys.
- Use private APIs, MDM supervision, Lockdown Mode, jailbreaks, root certificates or TLS interception.
- Connect to your bank.
- Publish ways to get around gambling protections.
- Claim uninterrupted protection.

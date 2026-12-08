# Capability matrix

This page says what each protection layer does on a stock, unsupervised iPhone running iOS 26 or later, how IronGuard checks it, and how it can be bypassed. IronGuard uses only public APIs. It does not use MDM supervision, Lockdown Mode, a root CA or TLS interception.

**Health labels shown in the app** (`LayerHealth`):

| Label | Meaning |
|---|---|
| **Verified** | The layer is applied **and** an independent check passed, for example a synthetic test domain was actually blocked. |
| **Active** | iOS reports the layer is on, but no independent check has passed yet. |
| **Confirmed** | A manual step the user (or guardian) says is done. IronGuard cannot check it. |
| **Needs action** | The user must do something in Settings. |
| **Failed** | Applied, but the check showed it is not working. |
| **Not supported** | Not available on this device or build, or the backend for it is not deployed. |

Only *Verified* and *Active* count as protecting. Only server-receipted *Verified* days count toward the verified-protection streak.

## Layers

| Layer | API | Covers | How IronGuard checks it | Known bypass or limit (not a how-to) | Owner prerequisites |
|---|---|---|---|---|---|
| **URL filter** | `NEURLFilterManager` + `NEURLFilterControlProvider` (iOS 26+) ([Apple](https://developer.apple.com/documentation/networkextension/neurlfiltermanager)) | Full URLs in apps that use WebKit or URLSession, system-wide. An on-device Bloom prefilter decides which lookups go to a private (PIR) server query. | `NEURLFilter.verdict(for:)` on a synthetic deny and allow pair. A `.deny` on the test URL gives **Verified**. *allow/allow* is reported as inconclusive, because developers report the call answering `.allow` even when blocking works ([forum](https://developer.apple.com/forums/thread/855454)). | Apps with their own networking stack; turning the filter off in Settings. IronGuard sets fail-**open** when the PIR server is unreachable, so other layers carry protection. | PIR service (`infra/pir`) and Privacy Pass issuer; Apple's OHTTP relay onboarding before release ([Apple deployment guide](https://support.apple.com/guide/deployment/dep1129ff8d2/web)); Network Extension capability. |
| **Encrypted DNS** | `NEDNSSettingsManager` with DoH to the IronGuard resolver, using a per-device client id | Every app that uses the system resolver | A DNS probe of a synthetic `deny.<probe-zone>` name that should be sinkholed, plus an `allow.<probe-zone>` control that should resolve | The user can turn it off in Settings. A VPN or another app's DNS settings can take precedence. iCloud Private Relay handles Safari's DNS itself while it is on. | Deployed resolver (DEPLOYMENT.md); `probe_zone` set in `pipeline.json` |
| **Screen Time: apps** | FamilyControls (`.individual`) + ManagedSettings shields, in the named store `ironguard.lock` | Apps and categories the user picks in Apple's private picker. IronGuard never sees which apps they are. | Read back the store's `shield.applications` and `applicationCategories`; the shield extension counts how often the shield is shown | The user can revoke Screen Time access for IronGuard in Settings. Shields cover only what was picked. | Family Controls capability; *Distribution* approval before TestFlight or the App Store |
| **Screen Time: web** | ManagedSettings `shield.webDomains` | Up to 49 high-priority gambling domains from the release's `screen_time_priority` list (Apple's limit is 50) | Read back the store | Only the domains listed. The URL filter and DNS cover the long tail. | as above |
| **Safari content blocker** | `SFContentBlockerManager` + extension | Safari and `SFSafariViewController`. Up to 150,000 rules ([WebKit limit](https://developer.apple.com/documentation/safariservices/creating-a-content-blocker)) | `getStateOfContentBlocker`: whether it is enabled. In Protection Lab you open the synthetic test page yourself, so the result is labelled *Confirmed*. | Other browsers; turning the extension off in Settings | none |
| **Install restriction** (opt-in) | ManagedSettings `application.denyAppInstallation` | Blocks installing **any** app while the lock is on | Read back the store | Affects unrelated apps, so it is off by default and the user must choose it | Family Controls |
| **Removal restriction** (opt-in) | ManagedSettings `application.denyAppRemoval` | Prevents deleting IronGuard and other apps | Read back the store | Affects all apps; off by default | Family Controls |
| **Guardian** | IronGuard control plane | A trusted person must approve early release. They see layer *health*, never browsing data. | Server link; the guardian sees the last health report | The guardian has to be reachable | Deployed control plane |
| **Financial Shield checklist** | none (a guided checklist) | Gambling blocks at your bank or card, the national self-exclusion register, and an optional letter to your bank | User-confirmed only | Manual by nature. IronGuard never connects to your bank. | none |

## What iOS does not let any App Store app do

- Stop someone who knows the device passcode from changing Settings. This includes turning off DNS, the URL filter, the Safari blocker or Screen Time access. IronGuard detects these changes and reports them as gaps. It cannot prevent them.
- Keep running after its signing profile expires. See PROTECTION_CONTINUITY.md.
- Filter inside apps that pin certificates or use their own DNS or networking, without TLS interception. IronGuard will never intercept TLS.
- Block gambling over another network path that the user configures, such as a VPN.

The strongest option is Apple's own **Screen Time passcode, held by a trusted person**. The user sets it up themselves in iOS Settings. IronGuard mentions it in the guardian section but never asks for, stores or transmits the passcode.

## What survives what

| Event | Lock deadline | Gambling-free streak | Verified-protection streak | Restrictions on device |
|---|---|---|---|---|
| App restart or phone reboot | kept | kept | kept | kept |
| Blocked gambling attempt | n/a | **never reset** | kept | kept |
| Protection gap (layer off, profile expired) | kept | **never reset** | the gap day is not verified; it is shown as an interruption | depends on layer (PROTECTION_CONTINUITY.md) |
| Reinstall plus restore | **restored, never shortened** | restored | restored from server-signed receipts only | the user must re-approve iOS permissions |
| Restore of an older backup during a lock | the stricter of the two wins | restored | receipts only | the same or stricter |
| The user records a slip | kept | reset, by the user's own choice, with kind words | kept | kept |

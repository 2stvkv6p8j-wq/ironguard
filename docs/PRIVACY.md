# Privacy

IronGuard is designed so that the server knows as little as possible. It never learns which sites you visit, which apps you picked, how much you save, or what you write in your journal.

> This is the engineering description that a privacy notice can be written from. It is **not** a finished legal privacy notice. Using IronGuard is arguably processing health-related data (GDPR Art. 9), so the owner needs a legal review and must name a data controller before releasing it publicly.

## On the device only (never sent to the server)

| Data | Storage |
|---|---|
| Savings goals, pictures, deposits, income, currency | App container, iOS Data Protection `complete` |
| Gambling-free start date, journal, mood, achievements, slip records | App container, `complete` |
| Which apps and categories you picked | Opaque FamilyControls tokens, held by iOS. IronGuard cannot read app names. |
| Browsing | Never collected. DNS and URL checks happen in iOS, the resolver and PIR (below). |
| Recovery code | Keychain. It syncs through iCloud Keychain only if you turn on automatic iCloud backup. |
| Backups | Encrypted IGBK file. Only your recovery code opens it. In iCloud Drive (the app's own container) only if you opt in. |

## On the server

| Table | Contents | Retention |
|---|---|---|
| `devices` | Device public key, a random device id, role (protected or guardian), created time, telemetry opt-in, UI locale | Until you delete it |
| `nonces` | Request nonces (replay protection) | Short-lived |
| `sessions` | Lock start and end, layer names, commitment type, consent text version and time, policy version, config hash, history of extend, recovery and repair events | Until deletion |
| `pairings`, `guardian_links` | Hash of a pairing code (expires after 10 minutes), and links between devices | Until deletion |
| `health_reports` | The latest state of each **layer**, for example `dns: verified`. There is no free text. | Latest only; until deletion |
| `aggregates` | **Only if telemetry is opted in:** daily counts (`dns_denied`, `url_filter_denied_reported`, `lab_tests_passed`, `lab_tests_failed`, `policy_refreshes`, `app_shield_shown`) | 30 days |
| `audit` | Security log of actions (session created, extended, and so on) | 400 days |

The application stores no IP addresses. The Caddyfile has no `log` directive, so Caddy writes no access log. Keep it that way.

### DNS resolver

AdGuard Home sees the domain names that your phone looks up, together with your **per-device client id**. That id is an HMAC of the device id, so it can't be traced back without the server secret. **Query logging is disabled** (`querylog.enabled: false`, client IPs anonymised) in `infra/adguard/AdGuardHome.yaml`. Only 24-hour aggregate statistics are kept. If you turn the query log on, it becomes personal data, so don't.

### URL filter (PIR)

URL lookups use Private Information Retrieval through Apple's Oblivious HTTP relay. Your PIR server can't see which URL was asked about, and the relay can't see the query. The on-device Bloom filter answers most lookups without any network request ([Apple](https://support.apple.com/guide/deployment/dep1129ff8d2/web)).

### Guardian

A guardian sees, for each linked device:

- the layer health states and when they were last reported;
- the lock end date, the commitment type, and any pending recovery request.

They see nothing else: no browsing, apps, location, savings or journal.

## Your rights (GDPR)

| Right | How |
|---|---|
| Access and portability | Settings › Privacy › Export (`GET /v1/me/export`): JSON with your device, sessions, links, health and audit data |
| Erasure | Settings › Privacy › Delete server data (`DELETE /v1/me`). Restrictions already on the phone stay until they expire or you remove them in iOS Settings, which the app explains. |
| Withdraw telemetry consent | Toggle in Settings › Privacy |
| Local data | Delete the app. Delete iCloud backups in Settings › [your name] › iCloud. |

## Third parties

There are no analytics SDKs, ads or trackers, and no bank connections. The only outside services are:

- Apple (iCloud if you opt in, and the OHTTP relay for the URL filter). Reminders are local notifications and don't go through a server;
- the hosting provider of the owner's server, which should be in the EU.

The Photo library permission is used only to pick goal pictures. They are copied into the app and never uploaded.

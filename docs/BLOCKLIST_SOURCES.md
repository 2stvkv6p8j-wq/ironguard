# Blocklist sources and licences

The source of truth is `backend/blocklist-pipeline/config/sources.json`, last checked on 2026-12-07. The pipeline fetches **only** from each source's `allowed_hosts`, enforces `max_bytes` and `min_entries`, and keeps the last good copy if a fetch fails. IronGuard does not scrape apps, does not reuse data from other blockers' apps, and does not call APIs it hasn't confirmed exist.

## Enabled

| Source | Format | Licence | Use and obligations |
|---|---|---|---|
| [The Block List Project: Gambling](https://github.com/blocklistproject/Lists) | domains | Unlicense | No obligations. We credit the project anyway. Re-check the LICENSE file at each release review. |
| [HaGeZi DNS Blocklists: Gambling](https://github.com/hagezi/dns-blocklists) | wildcard domains | **GPL-3.0** | Using it inside the DNS resolver on the server is not distribution. The data compiled onto devices (Bloom filter, Safari rules, priority list) **is** distribution. The owner must publish each release's compiled list with the GPL-3.0 text (the pipeline doesn't do this automatically yet). **Get a legal review before any App Store release.** |
| [Public Suffix List](https://publicsuffix.org) | PSL | MPL-2.0 | Used to normalise registrable domains. Attribution. |

## Disabled until an agreement or feed exists

| Source | Status | Owner action |
|---|---|---|
| BetBlocker (charity) | No public feed or redistribution licence found | Ask BetBlocker for a written data agreement. Do **not** use look-alike repositories or data taken from their app. |
| Latvia, State Revenue Service (VID, formerly IAUI): domain-blocking decisions for unlicensed gambling | Published as legal acts; no machine-readable feed found | Ask VID for an export. In the meantime, a reviewer may add hosts through the reviewed manual list. |
| BetClear | Terms could not be verified | Keep disabled until the terms allow redistribution |

## Local lists (reviewed and versioned in git)

- `exceptions.txt`: false positives to allow, for example news, regulator or support sites that a broad list would catch. Each entry needs a reason in the commit message.
- `essential_domains.txt`: domains that must **never** be blocked (Apple services, emergency and health sites, the gambling helplines and the IronGuard API). The build fails if a source tries to block one.
- `screen_time_priority.txt`: the high-traffic gambling domains that go into the 49-domain Screen Time web shield first.

## Safeguards in each release

- **Delta guard:** a build that removes more than 20% or adds more than 50% of entries (once the change is at least 500 entries) needs a human to approve it with `--accept-delta`.
- **Staleness:** devices treat a release older than 48 hours as stale and say so in the app. They keep enforcing it; they never drop it.
- **Signed releases:** an Ed25519 manifest with a SHA-256 hash per file. Devices pin the policy keys, and you can roll back with `ironguard_pipeline rollback`.

## Attribution

Each signed release manifest lists every source with its licence, attribution and URL. The Safari rules file carries a header pointing here. An in-app "Blocklist sources" screen is **not built yet** (see KNOWN_LIMITATIONS); until it is, this page is the attribution.

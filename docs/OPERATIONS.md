# Operations runbook

## Daily checks (5 minutes)

| Check | Command | Healthy |
|---|---|---|
| API | `curl -s https://api.example.eu/healthz` | `{"ok": true}` |
| Current release | `docker compose --profile jobs run --rm pipeline python -m ironguard_pipeline status --releases /srv/releases` | A version less than 6 hours old, with entry counts close to yesterday's |
| Last fetch per source | the pipeline job log | `ok` or `not_modified` for each required source |
| Resolver | `curl -s https://api.example.eu/v1/resolver/health` (signed-in device) or read `resolver_health.json` | deny probe blocked, allow probe resolves, `stale: false` |
| Disk | `df -h`, `docker system df` | under 80% |

## Incidents

| Symptom | Likely cause | Action |
|---|---|---|
| Pipeline fails with `delta_guard` | An upstream list shrank or grew sharply (outage, format change or compromise) | Look at the diff. If it's legitimate, rerun `build` with `--accept-delta` and note why. If not, do nothing: devices keep the last good release. |
| `min_entries` or a fetch error on a required source | Upstream outage | Nothing; the last good body is reused. If it lasts more than 48 hours, devices show "blocklist out of date". |
| Bad release shipped (false positives) | A list error | `python -m ironguard_pipeline rollback --releases /srv/releases --pub keys/signing_pub.json`, then add the domain to `exceptions.txt` and rebuild |
| Resolver probe fails | AdGuard down, filters not loaded, or client id missing | `docker compose logs adguardhome`; run `dns-sync` again |
| Many 401 responses (`bad_signature`, `stale_timestamp`) | Clock drift on the server, or an app built with wrong keys | Check NTP (`timedatectl`). Compare the app's `IG_SERVER_KEY_KID`. |
| A user says "I can't end my lock" | Working as designed | Explain the cooldown or guardian path. **Never** edit a session in the database to shorten it, because that breaks the product's promise. |

## Key rotation

**Release signing key.** Generate a new key and add its public key to the app next to the current one. `IG_POLICY_KEY_KID` and `IG_POLICY_KEY_B64` accept comma-separated lists, paired by position. Ship that app version first. Switch the pipeline to the new key. After the old app versions are gone, drop the old key. If a key is compromised, revoke it immediately: ship an app update without it, and roll back any release it signed.

**Server key.** It works the same way through `IG_SERVER_KEY_*`. Receipts signed with a removed key stop counting as verified. Users see "could not verify" for those days; their gambling-free time is never affected.

**DNS client-id secret.** Changing it changes every device's DoH URL. Devices pick up the new URL the next time DNS is applied (a new lock, or **Repair** on the DNS layer). Until then their DNS layer fails its check. Users with the DNS profile must install it again. Avoid changing it unless it leaks.

## Backups (server)

- `control_data` volume (SQLite): `sqlite3 control.sqlite3 ".backup /backups/control-$(date +%F).sqlite3"`, run daily, encrypted, and kept for 30 days.
- `releases`: can be rebuilt, but keeping 7 days of them allows rollback.
- `secrets/`: store an offline, encrypted copy. Losing the server key invalidates verification of every past receipt.

## Retention and purges

`ControlPlane.purge()` deletes telemetry aggregates older than 30 days and audit rows older than 400 days. Run it daily (for example a `python -c` call inside the control-plane container, from cron). Expired nonces are deleted automatically on each authenticated request.

## Updates

1. Pin new image digests in `.env`, and read upstream release notes (Caddy, AdGuard Home, Apple PIR).
2. `docker compose pull && docker compose up -d`, then run the daily checks.
3. Ship app updates through Xcode, TestFlight or the App Store. The app keeps working with an older control plane as long as the API version (`/v1`) stays the same.

## Data subject requests

Users export and delete through the app. If someone writes in, the device id is the only identifier. Ask them to use the in-app export; you can't identify a person from an email address because IronGuard stores none.

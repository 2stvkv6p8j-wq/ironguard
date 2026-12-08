# Deploying the backend

> **Costs.** Nothing was provisioned for you, and nothing here creates paid resources by itself. You need:
> - a Linux server (any EU VPS with 2 vCPU and 4 GB RAM; building the PIR image needs more memory, or build it elsewhere);
> - a domain with three host names;
> - optionally, the Apple Developer Program.
>
> You choose and pay for these yourself.

The stack is in `infra/docker-compose.yml`: Caddy (TLS), the control plane, AdGuard Home (DoH only), the PIR service, and two one-shot jobs (pipeline, dns-sync). It has not been run as a whole on the development machine (Windows, no Docker). The Python services are covered by unit tests; the containers are not.

## 1. DNS names

Point three A or AAAA records at the server: `api.example.eu`, `dns.example.eu` and `pir.example.eu`. If you want Protection Lab DNS tests, add a **probe zone** you control, for example `probe.example.eu`, with records for `allow.probe.example.eu` and `*.allow.probe.example.eu`. Then set `"probe_zone": "probe.example.eu"` in `backend/blocklist-pipeline/config/pipeline.json`. The pipeline adds `deny.<zone>` to the blocklist.

## 2. Keys and secrets (on the server; never commit them, never paste them into chat)

```sh
cd infra && mkdir -p secrets keys && chmod 700 secrets

# Release signing key, encrypted with a passphrase (at least 12 characters, kept in your password manager)
python -m ironguard_pipeline keygen --out secrets/signing_key.pem      # prompts for the passphrase
mv secrets/signing_pub.json keys/          # public: also goes into the app (IG_POLICY_KEY_*)
# Put the passphrase file in place so the pipeline job can run unattended
umask 077; printf '%s' 'YOUR-PASSPHRASE' > secrets/signing_passphrase

# Control-plane response-signing key (Ed25519)
openssl genpkey -algorithm ed25519 -out secrets/server_key.pem
python - <<'EOF'
import base64, hashlib
from cryptography.hazmat.primitives import serialization
k = serialization.load_pem_private_key(open("secrets/server_key.pem","rb").read(), None).public_key()
raw = k.public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
print("IG_SERVER_KEY_KID =", hashlib.sha256(raw).hexdigest()[:16]); print("IG_SERVER_KEY_B64 =", base64.b64encode(raw).decode())
EOF

openssl rand -hex 32 > secrets/dns_clientid_secret
openssl rand -base64 24 > secrets/agh_password     # AdGuard Home admin password
```

The private keys stay on the server. A better option is to keep the signing key offline and run the pipeline on a separate machine. Copy only the two **public** keys (kid and base64) into the app's `Signing.xcconfig`.

## 3. Pin images by digest

Compose refuses to start without these variables. Put them in `infra/.env`:

```sh
docker pull caddy:2 && docker inspect --format '{{index .RepoDigests 0}}' caddy:2
docker pull adguard/adguardhome:latest && docker inspect --format '{{index .RepoDigests 0}}' adguard/adguardhome:latest
git ls-remote https://github.com/apple/pir-service-example HEAD     # pick and review a commit
```

```ini
CADDY_IMAGE=caddy@sha256:...
ADGUARD_IMAGE=adguard/adguardhome@sha256:...
PIR_COMMIT=<40-hex commit>
IG_API_HOST=api.example.eu
IG_DNS_HOST=dns.example.eu
IG_PIR_HOST=pir.example.eu
IG_ACME_EMAIL=ops@example.eu
IG_AGH_USER=admin
IG_PIR_USECASE=lv.yourname.ironguard.url.filtering
```

## 4. AdGuard Home

Start it alone the first time: `docker compose up -d adguardhome`. Open the admin UI **through an SSH tunnel** to `127.0.0.1:3000`, create the admin user with the password from `secrets/agh_password`, and leave the query log **off**. The supplied `AdGuardHome.yaml` already disables it.

## 5. First release and start

```sh
docker compose --profile jobs run --rm pipeline     # fetch, build, sign, activate
docker compose --profile jobs run --rm dns-sync     # push the lists and client ids to AdGuard
docker compose up -d                                 # caddy, control-plane, adguardhome, pir
curl https://api.example.eu/healthz                  # {"ok": true}
curl https://api.example.eu/v1/time                  # a signed envelope
```

## 6. Timers

Run the pipeline and then dns-sync **every 6 hours**, for example with a systemd timer or cron:

```cron
15 */6 * * *  cd /opt/ironguard/infra && docker compose --profile jobs run --rm pipeline && docker compose --profile jobs run --rm dns-sync && docker compose restart pir
*/5 * * * *   cd /opt/ironguard/infra && docker compose --profile jobs run --rm dns-sync
```

The second line registers newly registered devices' DNS client ids within 5 minutes. If you set a probe zone, schedule the resolver probe every 5 minutes, e.g. `python backend/dns/probe.py --doh https://dns.example.eu/dns-query/<probe client id> --zone probe.example.eu --out <control_data volume>/resolver_health.json`.

## 7. URL filter (PIR) and Apple

1. The PIR service loads the release's `pir_input.txtpb` after checking its hash against the signed manifest.
2. Development: the app talks to `https://pir.example.eu/` directly.
3. Production: Apple's **OHTTP relay onboarding** is required ([Apple deployment guide](https://support.apple.com/guide/deployment/dep1129ff8d2/web); developers describe the process in [this forum thread](https://developer.apple.com/forums/thread/827228)). Until it is done, ship with `IG_PIR_*` empty, and the layer will say "not deployed".
4. Apple's `pir-service-example` README calls it a reference implementation, not production-ready. Review it before relying on it.

## 8. DNS configuration profile (recommended; survives app expiry)

```sh
python backend/dns/make_profile.py --doh-url https://dns.example.eu/dns-query/<client-id> \
    --server-name dns.example.eu --org "IronGuard" --out ironguard-dns.mobileconfig
```

Each device's client id comes from `GET /v1/dns/config`. Sign the profile with your own certificate if you have one: an unsigned profile installs but shows as "Unverified". The user installs it themselves through Settings.

## 9. Bloom filter cross-check (macOS, once, before release)

`test_apple_cross_check` is a **skipped placeholder**: no comparison is implemented yet. On a Mac:

1. Build a filter from the same input with Apple's BloomFilterTool ([Apple](https://developer.apple.com/documentation/networkextension/using-the-bloom-filter-tool)).
2. Write the test so it loads that file and checks that every blocklisted key is reported as present by **both** filters, and that the parameters (bit count, hash count, murmur seed) match.
3. Until this is done, the Bloom format compatibility rests on the published murmur3 vectors that `test_murmur3_vectors` checks.

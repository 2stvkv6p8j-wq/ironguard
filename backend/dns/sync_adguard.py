"""Keep AdGuard Home in step with the verified IronGuard release and device list.

1. Verify the CURRENT pipeline release (signature + hashes) and copy adguard.txt
   to the filter path AdGuard Home loads as a local filter list.
2. Add the synthetic probe rules (deny.<zone>) as user rules.
3. Set ``allowed_clients`` to the per-device ClientIDs derived by the control
   plane, so the resolver answers only enrolled devices (not an open resolver).
4. Ask AdGuard Home to refresh filters.

AdGuard Home's admin API is reached on the internal Docker network only
(http://adguardhome:3000) with credentials from the secrets store.
Endpoints used: /control/filtering/refresh, /control/filtering/set_rules,
/control/access/set (AdGuard Home OpenAPI, verify against the pinned version).
STATUS: written against the documented API; not yet executed against a live
instance (no Docker on the development machine, see docs/TEST_REPORT.md).
"""
from __future__ import annotations

import base64
import json
import os
import shutil
import sqlite3
import sys
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "blocklist-pipeline"))
sys.path.insert(0, str(ROOT / "control-plane"))

from ironguard_pipeline.envsecret import env_secret  # noqa: E402
from ironguard_pipeline.release import current_version, verify_release  # noqa: E402
from ironguard_pipeline.signing import load_public_set  # noqa: E402
from ironguard_control.dnsids import client_id_for  # noqa: E402


def _api(base: str, path: str, payload: dict | None, user: str, password: str) -> None:
    data = json.dumps(payload).encode() if payload is not None else b""
    req = urllib.request.Request(base + path, data=data, method="POST", headers={
        "Content-Type": "application/json",
        "Authorization": "Basic " + base64.b64encode(f"{user}:{password}".encode()).decode()})
    with urllib.request.urlopen(req, timeout=30) as r:
        r.read()


def main() -> None:
    rel = Path(os.environ["IG_RELEASES_DIR"])
    keys = load_public_set([Path(p) for p in os.environ["IG_RELEASE_PUBKEYS"].split(",")])
    v = current_version(rel)
    if not v:
        raise SystemExit("no active release; leaving the resolver on its last good filter")
    manifest = verify_release(rel / v, keys)
    target = Path(os.environ.get("IG_AGH_FILTER_PATH", "/opt/adguardhome/filters/ironguard.txt"))
    tmp = target.with_suffix(".tmp")
    shutil.copyfile(rel / v / "adguard.txt", tmp)
    os.replace(tmp, target)

    base = os.environ.get("IG_AGH_API", "http://adguardhome:3000")
    user, pw = os.environ["IG_AGH_USER"], env_secret("IG_AGH_PASSWORD")
    deny = manifest.get("probes", {}).get("deny", [])
    _api(base, "/control/filtering/set_rules", {"rules": [f"||{h}^" for h in deny]}, user, pw)

    secret = env_secret("IG_DNS_CLIENTID_SECRET").encode()
    db = sqlite3.connect(os.environ["IG_DB"])
    ids = [client_id_for(secret, row[0]) for row in db.execute("SELECT id FROM devices WHERE role='protected'")]
    probe_id = os.environ.get("IG_PROBE_CLIENTID")
    if probe_id:
        ids.append(probe_id)
    _api(base, "/control/access/set", {"allowed_clients": sorted(ids), "disallowed_clients": [],
                                       "blocked_hosts": ["version.bind", "id.server", "hostname.bind"]}, user, pw)
    _api(base, "/control/filtering/refresh", {"whitelist": False}, user, pw)
    print(f"synced release {v}: {manifest['counts']['collapsed_hosts']} rules, {len(ids)} clients")


if __name__ == "__main__":
    main()

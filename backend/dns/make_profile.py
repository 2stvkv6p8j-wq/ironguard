"""Generate a minimal, transparent encrypted-DNS configuration profile.

Why this exists: a DNS-settings profile is installed by iOS itself and keeps
working when the IronGuard app's signing certificate expires, when the app is
re-signed, and even if the app is deleted. It is the most durable
non-supervised layer (see docs/PROTECTION_CONTINUITY.md). It is still
user-removable in Settings > General > VPN & Device Management; we say so.

Contents: exactly one com.apple.dnsSettings.managed payload. No MDM enrollment,
no certificates, no restrictions, no hidden payloads. `PayloadRemovalDisallowed`
and `ProhibitDisablement` only apply to supervised devices and are NOT set.

The output is unsigned; sign it with the owner's certificate (docs/DEPLOYMENT.md,
"Sign the DNS profile") so iOS shows it as Verified.

Usage: python make_profile.py --doh-url https://dns.example.eu/dns-query/<clientid> \
          --server-name dns.example.eu --org "IronGuard" --out ironguard-dns.mobileconfig
"""
from __future__ import annotations

import argparse
import plistlib
import uuid
from urllib.parse import urlsplit


def build_profile(doh_url: str, server_name: str, org: str, identifier: str = "app.ironguard.dns",
                  profile_uuid: str | None = None, payload_uuid: str | None = None) -> dict:
    parts = urlsplit(doh_url)
    if parts.scheme != "https" or not parts.hostname:
        raise ValueError("DoH URL must be https")
    if parts.hostname != server_name:
        raise ValueError("server name must match the DoH host")
    payload = {
        "PayloadType": "com.apple.dnsSettings.managed",
        "PayloadVersion": 1,
        "PayloadIdentifier": f"{identifier}.settings",
        "PayloadUUID": payload_uuid or str(uuid.uuid4()).upper(),
        "PayloadDisplayName": "IronGuard encrypted DNS",
        "DNSSettings": {"DNSProtocol": "HTTPS", "ServerURL": doh_url},
        # Captive portals: let iOS reach the hotspot login page, then filtering resumes.
        "OnDemandRules": [
            {"Action": "Connect", "InterfaceTypeMatch": "WiFi"},
            {"Action": "Connect", "InterfaceTypeMatch": "Cellular"},
            {"Action": "Disconnect"},
        ],
    }
    return {
        "PayloadType": "Configuration",
        "PayloadVersion": 1,
        "PayloadIdentifier": identifier,
        "PayloadUUID": profile_uuid or str(uuid.uuid4()).upper(),
        "PayloadDisplayName": "IronGuard Gambling Protection DNS",
        "PayloadDescription": ("Sends this iPhone's DNS lookups, encrypted, to the IronGuard resolver, "
                               "which refuses known gambling domains. It installs no certificates and "
                               "cannot read page contents. Remove it any time in Settings > General > "
                               "VPN & Device Management."),
        "PayloadOrganization": org,
        "PayloadRemovalDisallowed": False,
        "PayloadContent": [payload],
    }


def dumps(profile: dict) -> bytes:
    return plistlib.dumps(profile, fmt=plistlib.FMT_XML, sort_keys=True)


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--doh-url", required=True)
    ap.add_argument("--server-name", required=True)
    ap.add_argument("--org", default="IronGuard")
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    with open(a.out, "wb") as f:
        f.write(dumps(build_profile(a.doh_url, a.server_name, a.org)))
    print(f"wrote {a.out} (unsigned)")

"""Per-device DNS ClientIDs.

AdGuard Home identifies DoH clients by a ClientID path segment
(https://dns.example.eu/dns-query/<clientid>). The ID is an HMAC of the device
id, so it is stable across app reinstalls only if the device re-registers with
the same key; it carries no personal data and can be rotated by rotating the
secret (all devices then fetch a new DNS config from /v1/dns/config).
AdGuard ClientIDs: lowercase letters, digits and '-', max 64 chars.
"""
from __future__ import annotations

import base64
import hashlib
import hmac


def client_id_for(secret: bytes, device_id: str) -> str:
    mac = hmac.new(secret, device_id.encode(), hashlib.sha256).digest()[:15]
    return "ig" + base64.b32encode(mac).decode().lower().rstrip("=")

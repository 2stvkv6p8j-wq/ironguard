"""Synthetic DoH health probe (RFC 8484, GET, application/dns-message).

Checks, per run:
  * deny.<probe_zone>   must be blocked (NXDOMAIN, REFUSED, or 0.0.0.0/:: sinkhole)
  * allow.<probe_zone>  must resolve normally (negative control)
  * a well-known essential name must resolve (connectivity control)
Writes a JSON result consumed by the control plane (/v1/resolver/health).

Only synthetic IronGuard names and public essentials are queried; no user data.
Usage: python probe.py --doh https://dns.example.eu/dns-query/<probe-clientid> --zone probe.example.eu --out health.json
"""
from __future__ import annotations

import argparse
import base64
import json
import secrets
import ssl
import struct
import time
import urllib.request

QTYPE = {"A": 1, "AAAA": 28}
RCODES = {0: "NOERROR", 2: "SERVFAIL", 3: "NXDOMAIN", 5: "REFUSED"}


def build_query(name: str, qtype: str = "A") -> bytes:
    # ID must be 0 for DoH cache friendliness (RFC 8484 4.1); RD=1.
    header = struct.pack(">HHHHHH", 0, 0x0100, 1, 0, 0, 0)
    qname = b"".join(bytes([len(p)]) + p.encode("ascii") for p in name.rstrip(".").split(".")) + b"\x00"
    return header + qname + struct.pack(">HH", QTYPE[qtype], 1)


def _skip_name(msg: bytes, off: int) -> int:
    while True:
        if off >= len(msg):
            raise ValueError("truncated name")
        ln = msg[off]
        if ln == 0:
            return off + 1
        if ln & 0xC0 == 0xC0:
            return off + 2
        off += 1 + ln


def parse_response(msg: bytes) -> dict:
    if len(msg) < 12:
        raise ValueError("short message")
    _id, flags, qd, an, _ns, _ar = struct.unpack(">HHHHHH", msg[:12])
    off = 12
    for _ in range(qd):
        off = _skip_name(msg, off) + 4
    answers = []
    for _ in range(an):
        off = _skip_name(msg, off)
        rtype, _cls, ttl, rdlen = struct.unpack(">HHIH", msg[off:off + 10])
        off += 10
        rdata = msg[off:off + rdlen]
        off += rdlen
        if rtype == 1 and rdlen == 4:
            answers.append(".".join(str(b) for b in rdata))
        elif rtype == 28 and rdlen == 16:
            answers.append(":".join(f"{rdata[i] << 8 | rdata[i + 1]:x}" for i in range(0, 16, 2)))
        else:
            answers.append(f"type{rtype}")
    return {"rcode": RCODES.get(flags & 0x000F, str(flags & 0x000F)), "answers": answers}


def is_blocked(res: dict) -> bool:
    if res["rcode"] in ("NXDOMAIN", "REFUSED"):
        return True
    return bool(res["answers"]) and all(a in ("0.0.0.0", "0:0:0:0:0:0:0:0") for a in res["answers"])


def doh_query(doh_url: str, name: str, qtype: str = "A", timeout: float = 5.0) -> tuple[dict, float]:
    q = base64.urlsafe_b64encode(build_query(name, qtype)).rstrip(b"=").decode()
    req = urllib.request.Request(f"{doh_url}?dns={q}", headers={"Accept": "application/dns-message",
                                                                 "User-Agent": "IronGuard-Probe/1.0"})
    t0 = time.perf_counter()
    with urllib.request.urlopen(req, timeout=timeout, context=ssl.create_default_context()) as resp:
        if resp.headers.get("Content-Type", "").split(";")[0] != "application/dns-message":
            raise ValueError("unexpected content type")
        body = resp.read(65535)
    return parse_response(body), (time.perf_counter() - t0) * 1000


def run(doh_url: str, zone: str | None, essential: str = "apple.com") -> dict:
    checks = []

    def check(label, name, expect_blocked):
        try:
            res, ms = doh_query(doh_url, name)
            ok = is_blocked(res) == expect_blocked
            checks.append({"check": label, "ok": ok, "rcode": res["rcode"], "latency_ms": round(ms, 1)})
        except Exception as exc:  # network failure is a result, not a crash
            checks.append({"check": label, "ok": False, "error": type(exc).__name__})

    if zone:
        check("deny_probe_blocked", f"deny.{zone}", True)
        check("allow_probe_resolves", f"allow.{zone}", False)
        # cache-busting unique label under the allowed control proves live recursion
        check("allow_probe_uncached", f"{secrets.token_hex(4)}.allow.{zone}", False)
    check("essential_resolves", essential, False)
    status = "healthy" if all(c["ok"] for c in checks) else "degraded"
    if zone is None:
        status = "unverified"  # no synthetic zone => cannot prove blocking works
    return {"status": status, "checked_at": time.time(), "checks": checks}


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--doh", required=True)
    ap.add_argument("--zone")
    ap.add_argument("--essential", default="apple.com")
    ap.add_argument("--out")
    a = ap.parse_args()
    result = run(a.doh, a.zone, a.essential)
    text = json.dumps(result, indent=1)
    if a.out:
        with open(a.out, "w", encoding="utf-8") as f:
            f.write(text)
    print(text)

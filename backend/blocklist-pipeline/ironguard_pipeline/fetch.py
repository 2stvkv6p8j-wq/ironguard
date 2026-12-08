"""Hardened source fetcher.

Defences (see docs/THREAT_MODEL.md, "list poisoning" and "SSRF"):
* HTTPS only, host must be in the source's explicit allowlist.
* Every resolved address is checked; private, loopback, link-local and other
  non-global addresses are refused (SSRF).
* Redirects are followed only to allowlisted HTTPS hosts, max 3 hops.
* Hard byte limit while streaming; gzip bombs are impossible because we do
  not request compressed transfer encodings.
* Conditional requests (ETag / Last-Modified) so unchanged sources cost little.
* Raw bytes are stored with their SHA-256 for audit; nothing is executed.
"""
from __future__ import annotations

import hashlib
import ipaddress
import json
import socket
import ssl
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from pathlib import Path

USER_AGENT = "IronGuard-ListPipeline/1.0 (+gambling-harm-prevention; contact via repo)"
TIMEOUT_S = 30
MAX_REDIRECTS = 3


class FetchError(Exception):
    pass


@dataclass
class FetchOutcome:
    source_id: str
    status: str            # "fetched" | "not_modified" | "error"
    path: Path | None
    sha256: str | None
    bytes: int
    etag: str | None
    last_modified: str | None
    fetched_at: float
    error: str | None = None


def _assert_public_host(host: str) -> None:
    try:
        infos = socket.getaddrinfo(host, 443, proto=socket.IPPROTO_TCP)
    except socket.gaierror as exc:
        raise FetchError(f"dns failure for {host}: {exc}") from exc
    for info in infos:
        addr = ipaddress.ip_address(info[4][0].split("%", 1)[0])
        if not addr.is_global:
            raise FetchError(f"refusing non-global address {addr} for {host}")


def validate_url(url: str, allowed_hosts: list[str]) -> urllib.parse.SplitResult:
    parts = urllib.parse.urlsplit(url)
    if parts.scheme != "https":
        raise FetchError("only https sources are allowed")
    if parts.username or parts.password:
        raise FetchError("credentials in URL are not allowed")
    host = (parts.hostname or "").lower()
    if host not in {h.lower() for h in allowed_hosts}:
        raise FetchError(f"host {host!r} not in allowlist")
    if parts.port not in (None, 443):
        raise FetchError("non-standard port refused")
    return parts


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):  # noqa: D401
        return None


def fetch_source(source: dict, cache_dir: Path, *, resolve_check: bool = True) -> FetchOutcome:
    sid = source["id"]
    cache_dir.mkdir(parents=True, exist_ok=True)
    meta_path = cache_dir / f"{sid}.meta.json"
    body_path = cache_dir / f"{sid}.body"
    meta = json.loads(meta_path.read_text("utf-8")) if meta_path.exists() else {}
    max_bytes = int(source.get("max_bytes", 20 * 1024 * 1024))
    allowed = source["allowed_hosts"]
    url = source["url"]
    ctx = ssl.create_default_context()
    opener = urllib.request.build_opener(_NoRedirect, urllib.request.HTTPSHandler(context=ctx))
    now = time.time()
    try:
        for _hop in range(MAX_REDIRECTS + 1):
            parts = validate_url(url, allowed)
            if resolve_check:
                _assert_public_host(parts.hostname or "")
            req = urllib.request.Request(url, headers={
                "User-Agent": USER_AGENT,
                "Accept": "text/plain, */*;q=0.1",
                "Accept-Encoding": "identity",
            })
            if body_path.exists() and meta.get("url") == source["url"]:
                if meta.get("etag"):
                    req.add_header("If-None-Match", meta["etag"])
                if meta.get("last_modified"):
                    req.add_header("If-Modified-Since", meta["last_modified"])
            try:
                resp = opener.open(req, timeout=TIMEOUT_S)
            except urllib.error.HTTPError as err:
                if err.code == 304:
                    return FetchOutcome(sid, "not_modified", body_path, meta.get("sha256"),
                                        body_path.stat().st_size, meta.get("etag"),
                                        meta.get("last_modified"), now)
                if err.code in (301, 302, 303, 307, 308):
                    loc = err.headers.get("Location")
                    if not loc:
                        raise FetchError("redirect without location") from err
                    url = urllib.parse.urljoin(url, loc)
                    continue
                raise FetchError(f"HTTP {err.code}") from err
            with resp:
                declared = resp.headers.get("Content-Length")
                if declared and int(declared) > max_bytes:
                    raise FetchError(f"declared size {declared} exceeds limit {max_bytes}")
                h = hashlib.sha256()
                chunks, total = [], 0
                while True:
                    chunk = resp.read(65536)
                    if not chunk:
                        break
                    total += len(chunk)
                    if total > max_bytes:
                        raise FetchError(f"body exceeds limit {max_bytes}")
                    h.update(chunk)
                    chunks.append(chunk)
                data = b"".join(chunks)
                tmp = body_path.with_suffix(".tmp")
                tmp.write_bytes(data)
                tmp.replace(body_path)
                new_meta = {
                    "url": source["url"],
                    "etag": resp.headers.get("ETag"),
                    "last_modified": resp.headers.get("Last-Modified"),
                    "sha256": h.hexdigest(),
                    "bytes": total,
                    "fetched_at": now,
                }
                meta_path.write_text(json.dumps(new_meta, indent=2), "utf-8")
                return FetchOutcome(sid, "fetched", body_path, new_meta["sha256"], total,
                                    new_meta["etag"], new_meta["last_modified"], now)
        raise FetchError("too many redirects")
    except (FetchError, OSError, ValueError) as exc:
        # Keep the previous good body (if any) usable; the build marks the source stale.
        return FetchOutcome(sid, "error", body_path if body_path.exists() else None,
                            meta.get("sha256"), 0, meta.get("etag"), meta.get("last_modified"),
                            now, error=str(exc))

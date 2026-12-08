"""IronGuard control plane - WSGI application (standard library only + cryptography).

Run locally:   python -m ironguard_control.serve   (wsgiref, development only)
Production:    any WSGI server (e.g. gunicorn) behind TLS; see docs/DEPLOYMENT.md.
Contract:      ../openapi.yaml
"""
from __future__ import annotations

import base64
import hashlib
import hmac
import json
import re
import secrets
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

from . import auth
from . import sessions as S
from .dnsids import client_id_for
from .store import Store

MAX_BODY = 64 * 1024
PAIRING_TTL_S = 10 * 60
TELEMETRY_KEYS = {"dns_denied", "url_filter_denied_reported", "lab_tests_passed", "lab_tests_failed",
                  "policy_refreshes", "app_shield_shown"}
HEALTH_STATES = {"verified", "active_unverified", "user_confirmed", "requires_action", "failed",
                 "unsupported", "unknown", "not_selected"}
ARTIFACT_RE = re.compile(r"^[a-z_]+\.(txt|json|bin|txtpb)$")


class HTTPError(Exception):
    def __init__(self, status: int, code: str):
        super().__init__(code)
        self.status = status
        self.code = code


@dataclass
class Request:
    method: str
    path: str
    query: str
    headers: dict
    body: bytes
    remote: str
    device: dict | None = None
    params: dict = field(default_factory=dict)

    def json(self) -> dict:
        try:
            data = json.loads(self.body or b"{}")
        except ValueError:
            raise HTTPError(400, "invalid_json") from None
        if not isinstance(data, dict):
            raise HTTPError(400, "invalid_json")
        return data


class RateLimiter:
    """Token bucket per key. In-process; production uses one instance per worker
    plus the reverse proxy's limits (docs/OPERATIONS.md)."""

    def __init__(self, rate_per_s: float = 1.0, burst: int = 30):
        self.rate, self.burst, self.buckets = rate_per_s, burst, {}

    def allow(self, key: str, now: float) -> bool:
        tokens, last = self.buckets.get(key, (self.burst, now))
        tokens = min(self.burst, tokens + (now - last) * self.rate)
        if tokens < 1:
            self.buckets[key] = (tokens, now)
            return False
        self.buckets[key] = (tokens - 1, now)
        return True


class ControlPlane:
    def __init__(self, store: Store, server_key: Ed25519PrivateKey, releases_dir: Path | None,
                 release_trusted_keys: dict | None = None, clock: Callable[[], float] = time.time,
                 resolver_health_file: Path | None = None, attestation_verifier=None,
                 dns_doh_base: str | None = None, dns_clientid_secret: bytes | None = None,
                 dns_dot_enabled: bool = False):
        self.dns_doh_base = dns_doh_base
        self.dns_clientid_secret = dns_clientid_secret
        self.dns_dot_enabled = dns_dot_enabled
        self.store = store
        self.server_key = server_key
        self.releases_dir = releases_dir
        self.release_keys = release_trusted_keys or {}
        self.clock = clock
        self.resolver_health_file = resolver_health_file
        self.attestation_verifier = attestation_verifier
        self.limiter = RateLimiter()
        self._verified_release: tuple[str, dict] | None = None
        self.routes: list[tuple[str, re.Pattern, Callable, bool]] = []
        r = self._route
        r("GET", r"/healthz", self.healthz, auth=False)
        r("GET", r"/v1/time", self.time_now, auth=False)
        r("POST", r"/v1/devices", self.register, auth=False)
        r("GET", r"/v1/me/export", self.export_me)
        r("DELETE", r"/v1/me", self.delete_me)
        r("PUT", r"/v1/me/telemetry", self.set_telemetry)
        r("GET", r"/v1/policy/manifest", self.policy_manifest)
        r("GET", r"/v1/policy/artifacts/(?P<name>[^/]+)", self.policy_artifact)
        r("POST", r"/v1/sessions", self.create_session)
        r("GET", r"/v1/sessions/current", self.current_session)
        r("POST", r"/v1/sessions/(?P<sid>ses_[A-Za-z0-9_-]+)/extend", self.extend_session)
        r("POST", r"/v1/sessions/(?P<sid>ses_[A-Za-z0-9_-]+)/layers", self.change_layers)
        r("POST", r"/v1/sessions/(?P<sid>ses_[A-Za-z0-9_-]+)/recovery", self.recovery)
        r("POST", r"/v1/sessions/(?P<sid>ses_[A-Za-z0-9_-]+)/recovery/cancel", self.recovery_cancel)
        r("POST", r"/v1/sessions/(?P<sid>ses_[A-Za-z0-9_-]+)/repair", self.repair)
        r("POST", r"/v1/guardian/pairing-codes", self.pairing_code)
        r("POST", r"/v1/guardian/link", self.guardian_link)
        r("GET", r"/v1/guardian/protected", self.guardian_overview)
        r("POST", r"/v1/guardian/sessions/(?P<sid>ses_[A-Za-z0-9_-]+)/decision", self.guardian_decision)
        r("POST", r"/v1/health-report", self.health_report)
        r("POST", r"/v1/telemetry/aggregate", self.telemetry)
        r("GET", r"/v1/resolver/health", self.resolver_health)
        r("GET", r"/v1/dns/config", self.dns_config)

    # ------------------------------------------------------------------ plumbing
    def _route(self, method, pattern, fn, auth=True):
        self.routes.append((method, re.compile("^" + pattern + "$"), fn, auth))

    def __call__(self, environ, start_response):
        now = self.clock()
        try:
            req = self._parse(environ)
            if not self.limiter.allow(req.headers.get("x-ig-device") or req.remote, now):
                raise HTTPError(429, "rate_limited")
            status, payload, extra = self._dispatch(req, now)
        except HTTPError as e:
            status, payload, extra = e.status, {"error": e.code}, {}
        except auth.AuthError as e:
            status, payload, extra = e.status, {"error": e.code}, {}
        except S.PolicyError as e:
            status, payload, extra = e.status, {"error": e.code}, {}
        if isinstance(payload, bytes):
            body, ctype = payload, extra.pop("content-type", "application/octet-stream")
        else:
            body, ctype = json.dumps(payload, sort_keys=True).encode(), "application/json"
        headers = [("Content-Type", ctype), ("Content-Length", str(len(body))),
                   ("Cache-Control", "no-store"), ("X-Content-Type-Options", "nosniff")]
        headers += list(extra.items())
        start_response(f"{status} {_REASONS.get(status, 'Status')}", headers)
        return [body]

    def _parse(self, environ) -> Request:
        try:
            length = int(environ.get("CONTENT_LENGTH") or 0)
        except ValueError:
            raise HTTPError(400, "bad_length") from None
        if length > MAX_BODY:
            raise HTTPError(413, "body_too_large")
        body = environ["wsgi.input"].read(length) if length else b""
        headers = {k[5:].replace("_", "-").lower(): v for k, v in environ.items() if k.startswith("HTTP_")}
        return Request(environ["REQUEST_METHOD"], environ.get("PATH_INFO", "/"),
                       environ.get("QUERY_STRING", ""), headers, body, environ.get("REMOTE_ADDR", "?"))

    def _dispatch(self, req: Request, now: float):
        allowed_methods = False
        for method, pat, fn, needs_auth in self.routes:
            m = pat.match(req.path)
            if not m:
                continue
            allowed_methods = True
            if method != req.method:
                continue
            req.params = m.groupdict()
            if needs_auth:
                req.device = self._authenticate(req, now)
            res = fn(req, now)
            if isinstance(res, tuple):
                return res if len(res) == 3 else (res[0], res[1], {})
            return 200, res, {}
        raise HTTPError(405 if allowed_methods else 404, "method_not_allowed" if allowed_methods else "not_found")

    def _authenticate(self, req: Request, now: float) -> dict:
        dev_id, ts, nonce, sig = auth.check_headers(req.headers, now)
        row = self.store.one("SELECT * FROM devices WHERE id = ?", dev_id)
        if row is None:
            raise auth.AuthError("unknown_device")
        pq = req.path + ("?" + req.query if req.query else "")
        auth.verify(auth.load_public_key(row["public_key"]), auth.canonical(req.method, pq, ts, nonce, req.body), sig)
        with self.store.tx() as db:
            db.execute("DELETE FROM nonces WHERE seen_at < ?", (now - 2 * auth.MAX_SKEW_S,))
            try:
                db.execute("INSERT INTO nonces(device_id, nonce, seen_at) VALUES (?,?,?)", (dev_id, nonce, now))
            except Exception:
                raise auth.AuthError("replayed_nonce") from None
        return dict(row)

    def _sign(self, doc: dict) -> dict:
        msg = json.dumps(doc, sort_keys=True, separators=(",", ":")).encode()
        # Clients verify the exact signed bytes (payload_json) and decode the payload from
        # them; re-serialising JSON on another platform is not byte-stable.
        return {"payload": doc, "payload_json": msg.decode(), "alg": "Ed25519",
                "sig_b64": base64.b64encode(self.server_key.sign(msg)).decode()}

    def _require_role(self, req: Request, role: str):
        if req.device["role"] != role:
            raise HTTPError(403, "wrong_role")

    # ------------------------------------------------------------------ public
    def healthz(self, req, now):
        return {"ok": True}

    def time_now(self, req, now):
        return self._sign({"server_time": now})

    def register(self, req, now):
        data = req.json()
        try:
            x963 = base64.b64decode(data["public_key_b64"], validate=True)
        except (KeyError, ValueError):
            raise HTTPError(400, "invalid_public_key") from None
        role = data.get("role")
        if role not in ("protected", "guardian"):
            raise HTTPError(400, "invalid_role")
        pub = auth.load_public_key(x963)
        # Proof of possession: the registration request is signed by the new key.
        _, ts, nonce, sig = auth.check_headers({**req.headers, "x-ig-device": "new"}, now)
        auth.verify(pub, auth.canonical(req.method, req.path, ts, nonce, req.body), sig)
        if self.attestation_verifier is not None:
            self.attestation_verifier(data.get("app_attest"), x963)
        dev_id = auth.device_id_for(x963)
        locale = str(data.get("locale", ""))[:16]
        with self.store.tx() as db:
            if db.execute("SELECT 1 FROM devices WHERE id = ?", (dev_id,)).fetchone():
                raise HTTPError(409, "already_registered")
            db.execute("INSERT INTO devices(id, public_key, role, created_at, locale) VALUES (?,?,?,?,?)",
                       (dev_id, x963, role, now, locale))
            self.store.audit(db, now, dev_id, "device_registered", {"role": role})
        return 201, {"device_id": dev_id}

    # ------------------------------------------------------------------ privacy
    def export_me(self, req, now):
        d = req.device["id"]
        return {
            "device": {k: req.device[k] for k in ("id", "role", "created_at", "telemetry_opt_in", "locale")},
            "sessions": [json.loads(r["doc"]) for r in self.store.all("SELECT doc FROM sessions WHERE device_id=?", d)],
            "guardian_links": [dict(r) for r in self.store.all(
                "SELECT * FROM guardian_links WHERE protected_device_id=? OR guardian_device_id=?", d, d)],
            "health_report": [json.loads(r["doc"]) for r in self.store.all("SELECT doc FROM health_reports WHERE device_id=?", d)],
            "aggregates": [json.loads(r["doc"]) for r in self.store.all("SELECT doc FROM aggregates WHERE device_id=?", d)],
            "audit": [dict(r) for r in self.store.all("SELECT at, action, detail FROM audit WHERE device_id=?", d)],
        }

    def delete_me(self, req, now):
        d = req.device["id"]
        with self.store.tx() as db:
            db.execute("DELETE FROM devices WHERE id = ?", (d,))
            db.execute("DELETE FROM nonces WHERE device_id = ?", (d,))
            db.execute("UPDATE audit SET device_id = NULL WHERE device_id = ?", (d,))
            self.store.audit(db, now, None, "device_deleted", {})
        return {"deleted": True,
                "note": "Server records removed. Restrictions already applied on the phone stay until you remove them in Settings or the session expires locally."}

    def set_telemetry(self, req, now):
        opt = req.json().get("opt_in")
        if not isinstance(opt, bool):
            raise HTTPError(400, "invalid_body")
        with self.store.tx() as db:
            db.execute("UPDATE devices SET telemetry_opt_in=? WHERE id=?", (int(opt), req.device["id"]))
            if not opt:
                db.execute("DELETE FROM aggregates WHERE device_id=?", (req.device["id"],))
        return {"telemetry_opt_in": opt}

    # ------------------------------------------------------------------ policy
    def _current_release(self) -> tuple[str, dict]:
        from ironguard_pipeline.release import current_version, verify_release  # shared code
        if not self.releases_dir:
            raise HTTPError(503, "no_release_configured")
        v = current_version(self.releases_dir)
        if not v:
            raise HTTPError(503, "no_active_release")
        if not self._verified_release or self._verified_release[0] != v:
            self._verified_release = (v, verify_release(self.releases_dir / v, self.release_keys))
        return self._verified_release

    def policy_manifest(self, req, now):
        """Returns the byte-exact signed envelope; the client verifies the pinned
        release key over ``canonical_b64`` and only then parses it."""
        v, _ = self._current_release()
        return json.loads((self.releases_dir / v / "manifest.envelope.json").read_text("utf-8"))

    def policy_artifact(self, req, now):
        name = req.params["name"]
        if not ARTIFACT_RE.match(name):
            raise HTTPError(400, "invalid_artifact")
        v, manifest = self._current_release()
        info = manifest["files"].get(name)
        if not info:
            raise HTTPError(404, "not_found")
        etag = '"' + info["sha256"] + '"'
        if req.headers.get("if-none-match") == etag:
            return 304, b"", {"ETag": etag, "content-type": "application/octet-stream"}
        data = (self.releases_dir / v / name).read_bytes()
        if hashlib.sha256(data).hexdigest() != info["sha256"]:
            self._verified_release = None
            raise HTTPError(503, "artifact_integrity")
        return 200, data, {"ETag": etag, "X-IG-Release": v, "content-type": "application/octet-stream"}

    # ------------------------------------------------------------------ sessions
    def _load_session(self, db, sid: str, device_id: str, now: float) -> dict:
        row = db.execute("SELECT doc FROM sessions WHERE id=? AND device_id=?", (sid, device_id)).fetchone()
        if not row:
            raise HTTPError(404, "session_not_found")
        return S.reconcile(json.loads(row["doc"]), now)

    def _save(self, db, doc: dict, device_id: str, now: float, action: str):
        db.execute("UPDATE sessions SET doc=?, state=?, ends_at=? WHERE id=?",
                   (json.dumps(doc), doc["state"], doc["ends_at"], doc["id"]))
        self.store.audit(db, now, device_id, action, {"session": doc["id"], "state": doc["state"]})

    def _has_guardian(self, device_id: str) -> bool:
        return self.store.one("SELECT 1 FROM guardian_links WHERE protected_device_id=?", device_id) is not None

    def create_session(self, req, now):
        self._require_role(req, "protected")
        d = req.device["id"]
        doc = S.validate_create(req.json(), now, self._has_guardian(d))
        with self.store.tx() as db:
            for r in db.execute("SELECT doc FROM sessions WHERE device_id=? AND state IN ('active','recovery_pending')", (d,)):
                existing = S.reconcile(json.loads(r["doc"]), now)
                if existing["state"] in ("active", "recovery_pending"):
                    raise HTTPError(409, "session_already_active")
                self._save(db, existing, d, now, "session_reconciled")
            db.execute("INSERT INTO sessions(id, device_id, state, doc, created_at, ends_at) VALUES (?,?,?,?,?,?)",
                       (doc["id"], d, doc["state"], json.dumps(doc), now, doc["ends_at"]))
            self.store.audit(db, now, d, "session_created", {"session": doc["id"], "layers": doc["layers"]})
        return 201, self._sign({"session": doc, "server_time": now})

    def current_session(self, req, now):
        d = req.device["id"]
        with self.store.tx() as db:
            row = db.execute("SELECT doc FROM sessions WHERE device_id=? ORDER BY created_at DESC LIMIT 1", (d,)).fetchone()
            if not row:
                return self._sign({"session": None, "server_time": now})
            doc = json.loads(row["doc"])
            before = doc["state"]
            S.reconcile(doc, now)
            if doc["state"] != before:
                self._save(db, doc, d, now, "session_reconciled")
        return self._sign({"session": doc, "server_time": now})

    def _mutate(self, req, now, fn, action):
        self._require_role(req, "protected")
        d = req.device["id"]
        with self.store.tx() as db:
            doc = self._load_session(db, req.params["sid"], d, now)
            fn(doc)
            self._save(db, doc, d, now, action)
        return self._sign({"session": doc, "server_time": now})

    def extend_session(self, req, now):
        body = req.json()
        try:
            new_end = float(body["ends_at"])
        except (KeyError, TypeError, ValueError):
            raise HTTPError(400, "invalid_body") from None
        return self._mutate(req, now, lambda doc: S.extend(doc, new_end, now), "session_extended")

    def change_layers(self, req, now):
        layers = req.json().get("layers")
        if not isinstance(layers, list):
            raise HTTPError(400, "invalid_body")
        return self._mutate(req, now, lambda doc: S.add_layers(doc, layers, now), "session_layers")

    def recovery(self, req, now):
        reason = req.json().get("reason")
        return self._mutate(req, now, lambda doc: S.request_recovery(doc, reason, now), "recovery_requested")

    def recovery_cancel(self, req, now):
        return self._mutate(req, now, lambda doc: S.cancel_recovery(doc, now), "recovery_cancelled")

    def repair(self, req, now):
        b = req.json()
        return self._mutate(req, now, lambda doc: S.start_repair(doc, b.get("layer"), b.get("minutes"), now),
                            "repair_started")

    # ------------------------------------------------------------------ guardian
    def pairing_code(self, req, now):
        self._require_role(req, "protected")
        code = "-".join(secrets.token_hex(2).upper() for _ in range(3))  # e.g. 3F2A-91BC-0D7E
        with self.store.tx() as db:
            db.execute("DELETE FROM pairings WHERE protected_device_id=?", (req.device["id"],))
            db.execute("INSERT INTO pairings(code_hash, protected_device_id, expires_at) VALUES (?,?,?)",
                       (hashlib.sha256(code.encode()).hexdigest(), req.device["id"], now + PAIRING_TTL_S))
            self.store.audit(db, now, req.device["id"], "pairing_code_issued", {})
        return 201, {"code": code, "expires_at": now + PAIRING_TTL_S}

    def guardian_link(self, req, now):
        self._require_role(req, "guardian")
        b = req.json()
        if b.get("consent") is not True:
            raise HTTPError(400, "consent_required")
        h = hashlib.sha256(str(b.get("code", "")).upper().encode()).hexdigest()
        with self.store.tx() as db:
            row = db.execute("SELECT * FROM pairings WHERE code_hash=?", (h,)).fetchone()
            if not row or row["used"] or row["expires_at"] < now:
                raise HTTPError(404, "invalid_or_expired_code")
            if not hmac.compare_digest(row["code_hash"], h):
                raise HTTPError(404, "invalid_or_expired_code")
            db.execute("UPDATE pairings SET used=1 WHERE code_hash=?", (h,))
            db.execute("INSERT OR REPLACE INTO guardian_links VALUES (?,?,?)",
                       (row["protected_device_id"], req.device["id"], now))
            self.store.audit(db, now, req.device["id"], "guardian_linked", {"protected": row["protected_device_id"]})
        return 201, {"linked": row["protected_device_id"]}

    def guardian_overview(self, req, now):
        """Guardian default visibility: protection health only. No browsing data exists to share."""
        self._require_role(req, "guardian")
        out = []
        for link in self.store.all("SELECT protected_device_id FROM guardian_links WHERE guardian_device_id=?", req.device["id"]):
            pid = link["protected_device_id"]
            hr = self.store.one("SELECT doc, reported_at FROM health_reports WHERE device_id=?", pid)
            ses = self.store.one("SELECT doc FROM sessions WHERE device_id=? ORDER BY created_at DESC LIMIT 1", pid)
            sdoc = S.reconcile(json.loads(ses["doc"]), now) if ses else None
            out.append({
                "device_id": pid,
                "health": json.loads(hr["doc"]) if hr else None,
                "health_reported_at": hr["reported_at"] if hr else None,
                "session": None if not sdoc else {
                    "id": sdoc["id"], "state": sdoc["state"], "ends_at": sdoc["ends_at"],
                    "commitment": sdoc["commitment"]["kind"],
                    "recovery": sdoc["recovery"] if sdoc.get("recovery") else None},
            })
        return {"protected": out}

    def guardian_decision(self, req, now):
        self._require_role(req, "guardian")
        approve = req.json().get("approve")
        if not isinstance(approve, bool):
            raise HTTPError(400, "invalid_body")
        with self.store.tx() as db:
            row = db.execute(
                "SELECT s.device_id, s.doc FROM sessions s JOIN guardian_links g ON g.protected_device_id = s.device_id "
                "WHERE s.id=? AND g.guardian_device_id=?", (req.params["sid"], req.device["id"])).fetchone()
            if not row:
                raise HTTPError(404, "session_not_found")
            doc = S.reconcile(json.loads(row["doc"]), now)
            S.guardian_decide(doc, approve, req.device["id"], now)
            S.reconcile(doc, now)
            self._save(db, doc, row["device_id"], now, "guardian_decision")
        return self._sign({"session": doc, "server_time": now})

    # ------------------------------------------------------------------ health & telemetry
    def health_report(self, req, now):
        self._require_role(req, "protected")
        layers = req.json().get("layers")
        if not isinstance(layers, dict) or len(layers) > 16:
            raise HTTPError(400, "invalid_body")
        clean = {}
        for k, v in layers.items():
            if k not in S.ALLOWED_LAYERS or v not in HEALTH_STATES:
                raise HTTPError(400, "invalid_layer_state")
            clean[k] = v
        with self.store.tx() as db:
            db.execute("INSERT OR REPLACE INTO health_reports VALUES (?,?,?)", (req.device["id"], json.dumps(clean), now))
            ses = db.execute("SELECT doc FROM sessions WHERE device_id=? ORDER BY created_at DESC LIMIT 1",
                             (req.device["id"],)).fetchone()
        sdoc = S.reconcile(json.loads(ses["doc"]), now) if ses else None
        # Server-timestamped receipt. It proves WHEN the device reported this health
        # state (no backdating via clock changes or edited backups); the layer states
        # themselves are device-reported and labelled as such in the app.
        receipt = self._sign({
            "kind": "health_receipt", "device_id": req.device["id"], "issued_at": now,
            "utc_day": int(now // 86400), "layers": clean,
            "session_id": sdoc["id"] if sdoc and sdoc["state"] in ("active", "recovery_pending") else None,
        })
        return {"stored": True, "receipt": receipt}

    def dns_config(self, req, now):
        if not self.dns_doh_base or not self.dns_clientid_secret:
            raise HTTPError(503, "dns_not_configured")
        cid = client_id_for(self.dns_clientid_secret, req.device["id"])
        host = self.dns_doh_base.split("://", 1)[1].split("/", 1)[0]
        return {"doh_url": f"{self.dns_doh_base.rstrip('/')}/{cid}", "server_name": host, "client_id": cid,
                "dot_host": f"{cid}.{host}" if self.dns_dot_enabled else None}

    def telemetry(self, req, now):
        if not req.device["telemetry_opt_in"]:
            raise HTTPError(403, "telemetry_not_opted_in")
        b = req.json()
        counts = b.get("counts")
        try:
            period = float(b["period_start"])
        except (KeyError, TypeError, ValueError):
            raise HTTPError(400, "invalid_body") from None
        if not isinstance(counts, dict) or not set(counts) <= TELEMETRY_KEYS:
            raise HTTPError(400, "invalid_counts")
        if any(not isinstance(v, int) or not 0 <= v <= 10_000_000 for v in counts.values()):
            raise HTTPError(400, "invalid_counts")
        if period % 86400 or period > now:
            raise HTTPError(400, "period_must_be_utc_day")
        with self.store.tx() as db:
            db.execute("INSERT OR REPLACE INTO aggregates VALUES (?,?,?,?)",
                       (req.device["id"], period, json.dumps(counts), now))
        return {"stored": True}

    def purge(self, now: float, aggregate_retention_days: int = 30, audit_retention_days: int = 400) -> None:
        with self.store.tx() as db:
            db.execute("DELETE FROM aggregates WHERE received_at < ?", (now - aggregate_retention_days * 86400,))
            db.execute("DELETE FROM audit WHERE at < ?", (now - audit_retention_days * 86400,))
            db.execute("DELETE FROM pairings WHERE expires_at < ?", (now,))

    def resolver_health(self, req, now):
        if not self.resolver_health_file or not self.resolver_health_file.exists():
            return {"status": "unknown", "reason": "no probe results yet"}
        data = json.loads(self.resolver_health_file.read_text("utf-8"))
        age = now - data.get("checked_at", 0)
        data["stale"] = age > 15 * 60
        return data


_REASONS = {200: "OK", 201: "Created", 304: "Not Modified", 400: "Bad Request", 401: "Unauthorized",
            403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed", 409: "Conflict",
            413: "Payload Too Large", 429: "Too Many Requests", 503: "Service Unavailable"}

import base64
import io
import json
import secrets
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "control-plane"))
sys.path.insert(0, str(ROOT / "blocklist-pipeline"))

from cryptography.hazmat.primitives import hashes, serialization  # noqa: E402
from cryptography.hazmat.primitives.asymmetric import ec  # noqa: E402
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey  # noqa: E402

from ironguard_control import auth  # noqa: E402
from ironguard_control.app import ControlPlane  # noqa: E402
from ironguard_control.sessions import DAY, HOUR  # noqa: E402
from ironguard_control.store import Store  # noqa: E402
from ironguard_pipeline.release import activate, write_release  # noqa: E402
from ironguard_pipeline.signing import key_id  # noqa: E402

T0 = 1_780_000_000.0
CONSENT = {"text_version": "2026-12-commitment-v1", "accepted": True}
HASH = "a" * 64


class Clock:
    def __init__(self):
        self.t = T0

    def __call__(self):
        return self.t


class Device:
    def __init__(self, app, role="protected"):
        self.app, self.role = app, role
        self.key = ec.generate_private_key(ec.SECP256R1())
        self.x963 = self.key.public_key().public_bytes(serialization.Encoding.X962,
                                                       serialization.PublicFormat.UncompressedPoint)
        self.id = None

    def call(self, method, path, body=None, headers=None, sign=True, nonce=None, ts=None, query=""):
        raw = json.dumps(body).encode() if body is not None else b""
        env = {"REQUEST_METHOD": method, "PATH_INFO": path, "QUERY_STRING": query,
               "CONTENT_LENGTH": str(len(raw)), "wsgi.input": io.BytesIO(raw), "REMOTE_ADDR": "127.0.0.1"}
        if sign:
            ts = ts or str(int(self.app.clock()))
            nonce = nonce or secrets.token_urlsafe(16)
            pq = path + ("?" + query if query else "")
            sig = self.key.sign(auth.canonical(method, pq, ts, nonce, raw), ec.ECDSA(hashes.SHA256()))
            env.update({"HTTP_X_IG_DEVICE": self.id or "new", "HTTP_X_IG_TIMESTAMP": ts,
                        "HTTP_X_IG_NONCE": nonce, "HTTP_X_IG_SIGNATURE": base64.b64encode(sig).decode()})
        for k, v in (headers or {}).items():
            env["HTTP_" + k.upper().replace("-", "_")] = v
        out = {}

        def sr(status, hdrs):
            out["status"] = int(status.split()[0])
            out["headers"] = dict(hdrs)

        body_bytes = b"".join(self.app(env, sr))
        out["raw"] = body_bytes
        if out["headers"].get("Content-Type") == "application/json":
            out["json"] = json.loads(body_bytes)
        return out

    def register(self):
        r = self.call("POST", "/v1/devices", {"public_key_b64": base64.b64encode(self.x963).decode(), "role": self.role})
        assert r["status"] == 201, r
        self.id = r["json"]["device_id"]
        return self


class Base(unittest.TestCase):
    def setUp(self):
        self.clock = Clock()
        self.tmp = Path(tempfile.mkdtemp())
        self.rel_key = Ed25519PrivateKey.generate()
        self.trusted = {key_id(self.rel_key.public_key()): self.rel_key.public_key()}
        rel = self.tmp / "releases"
        write_release(rel, "v1", {"domains.txt": b"casino.com\n"}, {"counts": {"collapsed_hosts": 1}}, self.rel_key)
        activate(rel, "v1", self.trusted)
        self.app = ControlPlane(Store(), Ed25519PrivateKey.generate(), rel, self.trusted, clock=self.clock)
        self.app.limiter.burst = 10_000
        self.dev = Device(self.app).register()

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def create(self, dev=None, days=7, commitment=None, layers=("url_filter", "dns")):
        dev = dev or self.dev
        return dev.call("POST", "/v1/sessions", {
            "ends_at": self.clock.t + days * DAY, "layers": list(layers),
            "commitment": commitment or {"kind": "cooldown", "cooldown_hours": 72},
            "consent": CONSENT, "policy_version": "v1", "config_hash": HASH, "timezone": "Europe/Riga"})


class AuthTests(Base):
    def test_unsigned_request_rejected(self):
        r = self.dev.call("GET", "/v1/sessions/current", sign=False)
        self.assertEqual((r["status"], r["json"]["error"]), (401, "missing_auth_headers"))

    def test_replay_rejected(self):
        self.assertEqual(self.dev.call("GET", "/v1/sessions/current", nonce="n" * 20)["status"], 200)
        r = self.dev.call("GET", "/v1/sessions/current", nonce="n" * 20)
        self.assertEqual(r["json"]["error"], "replayed_nonce")

    def test_stale_timestamp(self):
        r = self.dev.call("GET", "/v1/sessions/current", ts=str(int(T0 - 3600)))
        self.assertEqual(r["json"]["error"], "stale_timestamp")

    def test_wrong_key_rejected(self):
        imposter = Device(self.app)
        imposter.id = self.dev.id
        self.assertEqual(imposter.call("GET", "/v1/sessions/current")["json"]["error"], "bad_signature")

    def test_body_tampering_detected(self):
        # sign one body, send another
        raw_ok = json.dumps({"ends_at": 1}).encode()
        ts, nonce = str(int(T0)), secrets.token_urlsafe(16)
        sig = self.dev.key.sign(auth.canonical("POST", "/v1/sessions", ts, nonce, raw_ok), ec.ECDSA(hashes.SHA256()))
        bad = json.dumps({"ends_at": 2}).encode()
        env = {"REQUEST_METHOD": "POST", "PATH_INFO": "/v1/sessions", "CONTENT_LENGTH": str(len(bad)),
               "wsgi.input": io.BytesIO(bad), "HTTP_X_IG_DEVICE": self.dev.id, "HTTP_X_IG_TIMESTAMP": ts,
               "HTTP_X_IG_NONCE": nonce, "HTTP_X_IG_SIGNATURE": base64.b64encode(sig).decode()}
        st = {}
        body = b"".join(self.app(env, lambda s, h: st.setdefault("s", s)))
        self.assertTrue(st["s"].startswith("401"), body)

    def test_registration_requires_proof_of_possession(self):
        d = Device(self.app)
        other = Device(self.app)
        r = d.call("POST", "/v1/devices", {"public_key_b64": base64.b64encode(other.x963).decode(), "role": "protected"})
        self.assertEqual(r["json"]["error"], "bad_signature")

    def test_duplicate_registration(self):
        r = self.dev.call("POST", "/v1/devices", {"public_key_b64": base64.b64encode(self.dev.x963).decode(), "role": "protected"})
        self.assertEqual(r["status"], 409)

    def test_body_limit_and_rate_limit(self):
        env = {"REQUEST_METHOD": "POST", "PATH_INFO": "/v1/devices", "CONTENT_LENGTH": str(10**6),
               "wsgi.input": io.BytesIO(b""), "REMOTE_ADDR": "1.2.3.4"}
        st = {}
        self.app(env, lambda s, h: st.setdefault("s", s))
        self.assertTrue(st["s"].startswith("413"))
        self.app.limiter.burst = 2
        self.app.limiter.buckets.clear()
        codes = [self.dev.call("GET", "/v1/sessions/current")["status"] for _ in range(4)]
        self.assertIn(429, codes)


class SessionTests(Base):
    def test_create_signed_and_single_active(self):
        r = self.create()
        self.assertEqual(r["status"], 201)
        env = r["json"]
        self.assertEqual(env["alg"], "Ed25519")
        msg = json.dumps(env["payload"], sort_keys=True, separators=(",", ":")).encode()
        self.app.server_key.public_key().verify(base64.b64decode(env["sig_b64"]), msg)
        self.assertEqual(self.create()["json"]["error"], "session_already_active")

    def test_validation(self):
        self.assertEqual(self.create(days=0.01)["json"]["error"], "duration_out_of_range")
        self.assertEqual(self.create(days=400)["json"]["error"], "duration_out_of_range")
        self.assertEqual(self.create(layers=["root_ca"])["json"]["error"], "invalid_layers")
        self.assertEqual(self.create(commitment={"kind": "cooldown", "cooldown_hours": 1})["json"]["error"], "invalid_cooldown")
        self.assertEqual(self.create(commitment={"kind": "guardian"})["json"]["error"], "guardian_not_paired")
        r = self.dev.call("POST", "/v1/sessions", {"ends_at": T0 + DAY, "layers": ["dns"],
                                                   "commitment": {"kind": "cooldown", "cooldown_hours": 24},
                                                   "consent": {"text_version": "x", "accepted": True},
                                                   "policy_version": "v1", "config_hash": HASH})
        self.assertEqual(r["json"]["error"], "consent_required")

    def test_extend_only(self):
        sid = self.create()["json"]["payload"]["session"]["id"]
        end = T0 + 7 * DAY
        r = self.dev.call("POST", f"/v1/sessions/{sid}/extend", {"ends_at": end - HOUR})
        self.assertEqual((r["status"], r["json"]["error"]), (409, "commitment_forbids_shortening"))
        r = self.dev.call("POST", f"/v1/sessions/{sid}/extend", {"ends_at": end + DAY})
        self.assertEqual(r["json"]["payload"]["session"]["ends_at"], end + DAY)

    def test_layers_add_only(self):
        sid = self.create()["json"]["payload"]["session"]["id"]
        r = self.dev.call("POST", f"/v1/sessions/{sid}/layers", {"layers": ["dns"]})
        self.assertEqual(r["json"]["error"], "commitment_forbids_weakening")
        r = self.dev.call("POST", f"/v1/sessions/{sid}/layers", {"layers": ["dns", "url_filter", "safari"]})
        self.assertIn("safari", r["json"]["payload"]["session"]["layers"])

    def test_cooldown_recovery_keeps_protection_until_delay(self):
        sid = self.create()["json"]["payload"]["session"]["id"]
        r = self.dev.call("POST", f"/v1/sessions/{sid}/recovery", {"reason": "personal"})
        s = r["json"]["payload"]["session"]
        self.assertEqual(s["state"], "recovery_pending")
        self.assertEqual(s["recovery"]["effective_at"], T0 + 72 * HOUR)
        self.clock.t += 71 * HOUR
        self.assertEqual(self.dev.call("GET", "/v1/sessions/current")["json"]["payload"]["session"]["state"], "recovery_pending")
        self.clock.t += 2 * HOUR
        self.assertEqual(self.dev.call("GET", "/v1/sessions/current")["json"]["payload"]["session"]["state"], "ended_recovery")

    def test_recovery_cancel(self):
        sid = self.create()["json"]["payload"]["session"]["id"]
        self.dev.call("POST", f"/v1/sessions/{sid}/recovery", {"reason": "personal"})
        r = self.dev.call("POST", f"/v1/sessions/{sid}/recovery/cancel", {})
        self.assertEqual(r["json"]["payload"]["session"]["state"], "active")
        self.clock.t += 100 * HOUR
        self.assertEqual(self.dev.call("GET", "/v1/sessions/current")["json"]["payload"]["session"]["state"], "active")

    def test_expiry_and_new_session_allowed(self):
        self.create(days=1)
        self.clock.t += DAY + 1
        self.assertEqual(self.dev.call("GET", "/v1/sessions/current")["json"]["payload"]["session"]["state"], "ended_expired")
        self.assertEqual(self.create()["status"], 201)

    def test_expired_session_cannot_be_mutated(self):
        sid = self.create(days=1)["json"]["payload"]["session"]["id"]
        self.clock.t += 2 * DAY
        r = self.dev.call("POST", f"/v1/sessions/{sid}/extend", {"ends_at": self.clock.t + DAY})
        self.assertEqual(r["json"]["error"], "session_not_active")

    def test_repair_scoped_and_limited(self):
        sid = self.create(layers=["url_filter", "dns", "screen_time_apps"])["json"]["payload"]["session"]["id"]
        self.assertEqual(self.dev.call("POST", f"/v1/sessions/{sid}/repair", {"layer": "screen_time_apps", "minutes": 10})["json"]["error"], "layer_not_repairable")
        self.assertEqual(self.dev.call("POST", f"/v1/sessions/{sid}/repair", {"layer": "dns", "minutes": 120})["json"]["error"], "invalid_repair_duration")
        for _ in range(3):
            r = self.dev.call("POST", f"/v1/sessions/{sid}/repair", {"layer": "dns", "minutes": 15})
            self.assertEqual(r["status"], 200, r)
            self.assertEqual(r["json"]["payload"]["session"]["state"], "active")
            self.clock.t += 16 * 60
        r = self.dev.call("POST", f"/v1/sessions/{sid}/repair", {"layer": "dns", "minutes": 15})
        self.assertEqual(r["json"]["error"], "repair_limit_reached")

    def test_other_device_cannot_touch_session(self):
        sid = self.create()["json"]["payload"]["session"]["id"]
        other = Device(self.app).register()
        r = other.call("POST", f"/v1/sessions/{sid}/recovery", {"reason": "personal"})
        self.assertEqual(r["status"], 404)


class GuardianTests(Base):
    def pair(self):
        g = Device(self.app, "guardian").register()
        code = self.dev.call("POST", "/v1/guardian/pairing-codes", {})["json"]["code"]
        r = g.call("POST", "/v1/guardian/link", {"code": code, "consent": True})
        self.assertEqual(r["status"], 201)
        return g, code

    def test_pairing_single_use_and_expiry(self):
        g, code = self.pair()
        g2 = Device(self.app, "guardian").register()
        self.assertEqual(g2.call("POST", "/v1/guardian/link", {"code": code, "consent": True})["status"], 404)
        code2 = self.dev.call("POST", "/v1/guardian/pairing-codes", {})["json"]["code"]
        self.clock.t += 11 * 60
        self.assertEqual(g2.call("POST", "/v1/guardian/link", {"code": code2, "consent": True})["status"], 404)

    def test_link_requires_consent_and_role(self):
        g = Device(self.app, "guardian").register()
        code = self.dev.call("POST", "/v1/guardian/pairing-codes", {})["json"]["code"]
        self.assertEqual(g.call("POST", "/v1/guardian/link", {"code": code})["json"]["error"], "consent_required")
        self.assertEqual(self.dev.call("POST", "/v1/guardian/link", {"code": code, "consent": True})["json"]["error"], "wrong_role")

    def test_guardian_approval_flow_and_privacy(self):
        g, _ = self.pair()
        sid = self.create(commitment={"kind": "guardian"})["json"]["payload"]["session"]["id"]
        self.dev.call("POST", "/v1/health-report", {"layers": {"dns": "verified", "url_filter": "failed"}})
        ov = g.call("GET", "/v1/guardian/protected")["json"]["protected"][0]
        self.assertEqual(ov["health"], {"dns": "verified", "url_filter": "failed"})
        self.assertNotIn("doc", json.dumps(ov))
        r = self.dev.call("POST", f"/v1/sessions/{sid}/recovery", {"reason": "essential_access"})
        self.assertEqual(r["json"]["payload"]["session"]["recovery"]["status"], "pending")
        stranger = Device(self.app, "guardian").register()
        self.assertEqual(stranger.call("POST", f"/v1/guardian/sessions/{sid}/decision", {"approve": True})["status"], 404)
        r = g.call("POST", f"/v1/guardian/sessions/{sid}/decision", {"approve": True})
        self.assertEqual(r["json"]["payload"]["session"]["state"], "ended_recovery")

    def test_guardian_decline(self):
        g, _ = self.pair()
        sid = self.create(commitment={"kind": "guardian"})["json"]["payload"]["session"]["id"]
        self.dev.call("POST", f"/v1/sessions/{sid}/recovery", {"reason": "personal"})
        r = g.call("POST", f"/v1/guardian/sessions/{sid}/decision", {"approve": False})
        self.assertEqual(r["json"]["payload"]["session"]["state"], "active")


class PolicyPrivacyTests(Base):
    def test_manifest_and_artifact_require_auth_and_verify(self):
        self.assertEqual(self.dev.call("GET", "/v1/policy/manifest", sign=False)["status"], 401)
        env = self.dev.call("GET", "/v1/policy/manifest")["json"]
        raw = base64.b64decode(env["canonical_b64"])
        self.rel_key.public_key().verify(base64.b64decode(env["signatures"][0]["sig_b64"]), raw)
        self.assertEqual(json.loads(raw)["version"], "v1")
        r = self.dev.call("GET", "/v1/policy/artifacts/domains.txt")
        self.assertEqual(r["raw"], b"casino.com\n")
        etag = r["headers"]["ETag"]
        self.assertEqual(self.dev.call("GET", "/v1/policy/artifacts/domains.txt", headers={"If-None-Match": etag})["status"], 304)
        self.assertEqual(self.dev.call("GET", "/v1/policy/artifacts/..%2fx")["status"], 400)

    def test_tampered_artifact_not_served(self):
        self.dev.call("GET", "/v1/policy/manifest")
        (self.tmp / "releases" / "v1" / "domains.txt").write_bytes(b"evil.com\n")
        self.assertEqual(self.dev.call("GET", "/v1/policy/artifacts/domains.txt")["status"], 503)

    def test_telemetry_opt_in_enforced_and_schema(self):
        body = {"period_start": T0 - (T0 % 86400), "counts": {"dns_denied": 3}}
        self.assertEqual(self.dev.call("POST", "/v1/telemetry/aggregate", body)["status"], 403)
        self.dev.call("PUT", "/v1/me/telemetry", {"opt_in": True})
        self.assertEqual(self.dev.call("POST", "/v1/telemetry/aggregate", body)["status"], 200)
        bad = dict(body, counts={"url": 1})
        self.assertEqual(self.dev.call("POST", "/v1/telemetry/aggregate", bad)["json"]["error"], "invalid_counts")
        self.dev.call("PUT", "/v1/me/telemetry", {"opt_in": False})
        self.assertEqual(self.dev.call("GET", "/v1/me/export")["json"]["aggregates"], [])

    def test_health_receipt_is_server_signed_and_dated(self):
        sid = self.create()["json"]["payload"]["session"]["id"]
        r = self.dev.call("POST", "/v1/health-report", {"layers": {"dns": "verified"}})["json"]["receipt"]
        msg = json.dumps(r["payload"], sort_keys=True, separators=(",", ":")).encode()
        self.app.server_key.public_key().verify(base64.b64decode(r["sig_b64"]), msg)
        self.assertEqual(r["payload"]["utc_day"], int(T0 // 86400))
        self.assertEqual(r["payload"]["session_id"], sid)

    def test_dns_config_per_device_client_id(self):
        self.assertEqual(self.dev.call("GET", "/v1/dns/config")["status"], 503)
        self.app.dns_doh_base, self.app.dns_clientid_secret = "https://dns.example.eu/dns-query", b"s" * 32
        a = self.dev.call("GET", "/v1/dns/config")["json"]
        other = Device(self.app).register().call("GET", "/v1/dns/config")["json"]
        self.assertTrue(a["doh_url"].startswith("https://dns.example.eu/dns-query/ig"))
        self.assertNotEqual(a["client_id"], other["client_id"])
        self.assertRegex(a["client_id"], r"^[a-z0-9-]{1,64}$")
        self.assertEqual(a["server_name"], "dns.example.eu")

    def test_health_report_rejects_free_text(self):
        r = self.dev.call("POST", "/v1/health-report", {"layers": {"dns": "visited casino.com"}})
        self.assertEqual(r["status"], 400)

    def test_export_and_delete(self):
        self.create()
        exp = self.dev.call("GET", "/v1/me/export")["json"]
        self.assertEqual(len(exp["sessions"]), 1)
        self.assertEqual(self.dev.call("DELETE", "/v1/me")["status"], 200)
        self.assertEqual(self.dev.call("GET", "/v1/me/export")["json"]["error"], "unknown_device")
        self.assertIsNone(self.app.store.one("SELECT 1 FROM sessions"))
        self.assertIsNone(self.app.store.one("SELECT 1 FROM audit WHERE device_id IS NOT NULL AND device_id=?", self.dev.id))

    def test_signed_time(self):
        r = self.dev.call("GET", "/v1/time", sign=False)["json"]
        self.assertEqual(r["payload"]["server_time"], T0)

    def test_unknown_route_and_method(self):
        self.assertEqual(self.dev.call("GET", "/nope")["status"], 404)
        self.assertEqual(self.dev.call("DELETE", "/v1/sessions")["status"], 405)


if __name__ == "__main__":
    unittest.main()

"""Development server. Binds to 127.0.0.1 unless IG_BIND is set explicitly.

Environment:
  IG_DB                 sqlite path (default ./var/control.sqlite3)
  IG_SERVER_KEY         path to Ed25519 PEM used to sign session/time envelopes (created if missing, dev only)
  IG_RELEASES_DIR       pipeline releases directory
  IG_RELEASE_PUBKEYS    comma-separated signing_pub.json paths trusted for releases
  IG_RESOLVER_HEALTH    JSON written by backend/dns/probe.py
  IG_BIND / IG_PORT     default 127.0.0.1:8787
"""
from __future__ import annotations

import os
import sys
from pathlib import Path
from wsgiref.simple_server import make_server

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "blocklist-pipeline"))

from cryptography.hazmat.primitives import serialization  # noqa: E402
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey  # noqa: E402
from ironguard_pipeline.envsecret import env_secret  # noqa: E402
from ironguard_pipeline.signing import load_public_set  # noqa: E402

from .app import ControlPlane  # noqa: E402
from .store import Store  # noqa: E402


def _server_key(path: Path) -> Ed25519PrivateKey:
    if path.exists():
        return serialization.load_pem_private_key(path.read_bytes(), password=None)  # type: ignore[return-value]
    if os.environ.get("IG_ENV", "development") != "development":
        raise SystemExit("IG_SERVER_KEY missing; production keys come from the secrets manager")
    key = Ed25519PrivateKey.generate()
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                       serialization.NoEncryption()))
    return key


def build_app() -> ControlPlane:
    var = Path(os.environ.get("IG_VAR", "var"))
    pubs = [Path(p) for p in os.environ.get("IG_RELEASE_PUBKEYS", "").split(",") if p]
    return ControlPlane(
        Store(os.environ.get("IG_DB", str(var / "control.sqlite3"))),
        _server_key(Path(os.environ.get("IG_SERVER_KEY", str(var / "server_key.pem")))),
        Path(os.environ["IG_RELEASES_DIR"]) if os.environ.get("IG_RELEASES_DIR") else None,
        load_public_set(pubs) if pubs else {},
        resolver_health_file=Path(os.environ["IG_RESOLVER_HEALTH"]) if os.environ.get("IG_RESOLVER_HEALTH") else None,
        dns_doh_base=os.environ.get("IG_DOH_BASE"),
        dns_clientid_secret=(env_secret("IG_DNS_CLIENTID_SECRET") or "").encode() or None,
        dns_dot_enabled=os.environ.get("IG_DOT_ENABLED") == "1",
    )


app = None


def application(environ, start_response):  # entry point for gunicorn: ironguard_control.serve:application
    global app
    if app is None:
        app = build_app()
    return app(environ, start_response)


if __name__ == "__main__":
    Path(os.environ.get("IG_VAR", "var")).mkdir(exist_ok=True)
    bind, port = os.environ.get("IG_BIND", "127.0.0.1"), int(os.environ.get("IG_PORT", "8787"))
    print(f"IronGuard control plane (development) on http://{bind}:{port}")
    make_server(bind, port, application).serve_forever()

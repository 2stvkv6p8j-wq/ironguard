"""Device request authentication.

Each device holds a P-256 key generated in the Secure Enclave (CryptoKit
``SecureEnclave.P256.Signing.PrivateKey``); the private key never leaves the
device. Every request carries:

  X-IG-Device     device id (assigned at registration)
  X-IG-Timestamp  unix seconds
  X-IG-Nonce      16-64 url-safe chars, single use (replay protection)
  X-IG-Signature  base64 DER ECDSA-SHA256 over the canonical string

  canonical = METHOD \n PATH?QUERY \n TIMESTAMP \n NONCE \n hex(sha256(body))

App Attest (DCAppAttestService) can be layered on registration to bind the key
to a genuine app instance; the hook is ``attestation_verifier`` in app.py and
must be configured with Apple's attestation root before production.
"""
from __future__ import annotations

import base64
import hashlib
import re

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import ec

MAX_SKEW_S = 300
NONCE_RE = re.compile(r"^[A-Za-z0-9_-]{16,64}$")


class AuthError(Exception):
    def __init__(self, code: str, status: int = 401):
        super().__init__(code)
        self.code = code
        self.status = status


def canonical(method: str, path_qs: str, ts: str, nonce: str, body: bytes) -> bytes:
    return "\n".join([method.upper(), path_qs, ts, nonce, hashlib.sha256(body).hexdigest()]).encode()


def load_public_key(x963: bytes) -> ec.EllipticCurvePublicKey:
    if len(x963) != 65 or x963[0] != 4:
        raise AuthError("bad_public_key", 400)
    try:
        return ec.EllipticCurvePublicKey.from_encoded_point(ec.SECP256R1(), x963)
    except ValueError as exc:
        raise AuthError("bad_public_key", 400) from exc


def verify(public_key: ec.EllipticCurvePublicKey, message: bytes, sig_b64: str) -> None:
    try:
        public_key.verify(base64.b64decode(sig_b64, validate=True), message, ec.ECDSA(hashes.SHA256()))
    except (InvalidSignature, ValueError) as exc:
        raise AuthError("bad_signature") from exc


def check_headers(headers: dict, now: float) -> tuple[str, str, str, str]:
    dev = headers.get("x-ig-device", "")
    ts = headers.get("x-ig-timestamp", "")
    nonce = headers.get("x-ig-nonce", "")
    sig = headers.get("x-ig-signature", "")
    if not (dev and ts and nonce and sig):
        raise AuthError("missing_auth_headers")
    if not ts.isdigit() or abs(int(ts) - now) > MAX_SKEW_S:
        raise AuthError("stale_timestamp")
    if not NONCE_RE.match(nonce):
        raise AuthError("bad_nonce", 400)
    return dev, ts, nonce, sig


def device_id_for(x963: bytes) -> str:
    return "dev_" + hashlib.sha256(x963).hexdigest()[:24]

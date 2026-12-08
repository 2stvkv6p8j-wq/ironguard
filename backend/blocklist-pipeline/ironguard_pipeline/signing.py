"""Ed25519 release signing.

Canonical form: UTF-8 JSON, keys sorted, no insignificant whitespace, with the
``signatures`` member removed. The iOS client verifies with CryptoKit
``Curve25519.Signing.PublicKey`` (see ProtectionCore/SignedManifest.swift) and
pins one or more key ids shipped in the app bundle, enabling rotation:
ship key N+1 in an app update before the backend starts signing with it.

The private key never lives in the repo or in the control-plane container.
``keygen`` writes an encrypted PKCS#8 PEM; the passphrase comes from the
IG_SIGNING_PASSPHRASE environment variable or an interactive prompt.
For production, signing runs on an offline/HSM-backed host (docs/OPERATIONS.md).
"""
from __future__ import annotations

import base64
import hashlib
import json
from pathlib import Path

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import (
    Ed25519PrivateKey,
    Ed25519PublicKey,
)
from cryptography.exceptions import InvalidSignature


def canonical_bytes(doc: dict) -> bytes:
    body = {k: v for k, v in doc.items() if k != "signatures"}
    return json.dumps(body, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode("utf-8")


def raw_public(pub: Ed25519PublicKey) -> bytes:
    return pub.public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)


def key_id(pub: Ed25519PublicKey) -> str:
    return hashlib.sha256(raw_public(pub)).hexdigest()[:16]


def generate_keypair(private_path: Path, public_path: Path, passphrase: bytes) -> str:
    if private_path.exists():
        raise FileExistsError(f"{private_path} exists; refusing to overwrite a signing key")
    if len(passphrase) < 12:
        raise ValueError("passphrase must be at least 12 bytes")
    key = Ed25519PrivateKey.generate()
    pem = key.private_bytes(
        serialization.Encoding.PEM,
        serialization.PrivateFormat.PKCS8,
        serialization.BestAvailableEncryption(passphrase),
    )
    private_path.parent.mkdir(parents=True, exist_ok=True)
    private_path.write_bytes(pem)
    try:
        private_path.chmod(0o600)
    except OSError:
        pass
    pub = key.public_key()
    public_path.write_text(json.dumps({
        "alg": "Ed25519",
        "kid": key_id(pub),
        "public_key_b64": base64.b64encode(raw_public(pub)).decode(),
    }, indent=2), "utf-8")
    return key_id(pub)


def load_private(private_path: Path, passphrase: bytes) -> Ed25519PrivateKey:
    key = serialization.load_pem_private_key(private_path.read_bytes(), password=passphrase)
    if not isinstance(key, Ed25519PrivateKey):
        raise TypeError("signing key must be Ed25519")
    return key


def load_public_set(paths: list[Path]) -> dict[str, Ed25519PublicKey]:
    keys = {}
    for p in paths:
        d = json.loads(p.read_text("utf-8"))
        pub = Ed25519PublicKey.from_public_bytes(base64.b64decode(d["public_key_b64"]))
        if key_id(pub) != d["kid"]:
            raise ValueError(f"kid mismatch in {p}")
        keys[d["kid"]] = pub
    return keys


def sign_document(doc: dict, key: Ed25519PrivateKey) -> dict:
    sig = key.sign(canonical_bytes(doc))
    out = dict(doc)
    out["signatures"] = [{
        "alg": "Ed25519",
        "kid": key_id(key.public_key()),
        "sig_b64": base64.b64encode(sig).decode(),
    }]
    return out


def verify_document(doc: dict, trusted: dict[str, Ed25519PublicKey]) -> str:
    """Return the kid that verified, or raise ``InvalidSignature``."""
    msg = canonical_bytes(doc)
    for s in doc.get("signatures", []):
        if s.get("alg") != "Ed25519":
            continue
        pub = trusted.get(s.get("kid"))
        if pub is None:
            continue
        try:
            pub.verify(base64.b64decode(s["sig_b64"]), msg)
            return s["kid"]
        except (InvalidSignature, ValueError):
            continue
    raise InvalidSignature("no trusted signature verified")

"""Versioned, signed, atomically activated releases with rollback.

Layout::

    releases/
      CURRENT                  -> text file holding the active version id
      2026.12.07.1200/
        domains.txt adguard.txt safari_rules.json url_filter_keys.txt
        pir_input.txtpb bloom.bin delta.json report.json
        manifest.json          (signed; lists sha256 + size of every artifact)

A release directory is written under a temporary name and renamed into place,
then CURRENT is replaced with ``os.replace`` (atomic on POSIX and NTFS).
Readers (control plane, DNS sync) only ever follow CURRENT and verify the
manifest signature and every artifact hash before use.
"""
from __future__ import annotations

import hashlib
import json
import os
import shutil
from dataclasses import dataclass
from pathlib import Path

import base64

from .signing import canonical_bytes, sign_document, verify_document

SCHEMA = "ironguard.release/1"
KEEP_RELEASES = 10


class DeltaGuardError(Exception):
    """Raised when a build changes too much versus the last good release."""


@dataclass
class DeltaPolicy:
    max_removed_ratio: float = 0.20
    max_added_ratio: float = 0.50
    min_abs_change_to_check: int = 500


def sha256_file(p: Path) -> str:
    h = hashlib.sha256()
    with p.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def current_version(root: Path) -> str | None:
    cur = root / "CURRENT"
    return cur.read_text("utf-8").strip() if cur.exists() else None


def read_domains(release_dir: Path) -> set[str]:
    p = release_dir / "domains.txt"
    return set(p.read_text("utf-8").split()) if p.exists() else set()


def check_delta(previous: set[str], new: set[str], policy: DeltaPolicy) -> dict:
    removed = previous - new
    added = new - previous
    delta = {"added": len(added), "removed": len(removed),
             "previous_total": len(previous), "new_total": len(new)}
    if previous and (len(removed) + len(added)) >= policy.min_abs_change_to_check:
        if len(removed) / len(previous) > policy.max_removed_ratio:
            raise DeltaGuardError(f"removal ratio {len(removed)/len(previous):.2%} exceeds guard")
        if len(added) / len(previous) > policy.max_added_ratio:
            raise DeltaGuardError(f"growth ratio {len(added)/len(previous):.2%} exceeds guard")
    return delta


def write_release(root: Path, version: str, artifacts: dict[str, bytes], meta: dict, signing_key) -> Path:
    root.mkdir(parents=True, exist_ok=True)
    final = root / version
    if final.exists():
        raise FileExistsError(f"release {version} already exists")
    tmp = root / f".tmp-{version}"
    if tmp.exists():
        shutil.rmtree(tmp)
    tmp.mkdir()
    files = {}
    for name, data in sorted(artifacts.items()):
        if "/" in name or "\\" in name or name.startswith("."):
            raise ValueError(f"illegal artifact name {name}")
        (tmp / name).write_bytes(data)
        files[name] = {"sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)}
    manifest = {"schema": SCHEMA, "version": version, "files": files, **meta}
    signed = sign_document(manifest, signing_key)
    (tmp / "manifest.json").write_text(json.dumps(signed, sort_keys=True, indent=1), "utf-8")
    # Byte-exact envelope for clients (iOS verifies these bytes, then parses them).
    (tmp / "manifest.envelope.json").write_text(json.dumps({
        "canonical_b64": base64.b64encode(canonical_bytes(signed)).decode(),
        "signatures": signed["signatures"]}, sort_keys=True), "utf-8")
    os.replace(tmp, final)
    return final


def verify_release(release_dir: Path, trusted_keys: dict) -> dict:
    manifest = json.loads((release_dir / "manifest.json").read_text("utf-8"))
    if manifest.get("schema") != SCHEMA:
        raise ValueError("unknown manifest schema")
    verify_document(manifest, trusted_keys)
    if manifest.get("version") != release_dir.name:
        raise ValueError("manifest version does not match directory (replay/mix-up)")
    env_p = release_dir / "manifest.envelope.json"
    if env_p.exists():
        env = json.loads(env_p.read_text("utf-8"))
        if base64.b64decode(env["canonical_b64"]) != canonical_bytes(manifest):
            raise ValueError("manifest envelope does not match manifest")
    for name, info in manifest["files"].items():
        p = release_dir / name
        if not p.exists() or p.stat().st_size != info["bytes"] or sha256_file(p) != info["sha256"]:
            raise ValueError(f"artifact {name} failed integrity check")
    return manifest


def activate(root: Path, version: str, trusted_keys: dict) -> None:
    verify_release(root / version, trusted_keys)
    tmp = root / "CURRENT.tmp"
    tmp.write_text(version + "\n", "utf-8")
    os.replace(tmp, root / "CURRENT")


def list_versions(root: Path) -> list[str]:
    return sorted(p.name for p in root.iterdir() if p.is_dir() and not p.name.startswith("."))


def rollback(root: Path, trusted_keys: dict) -> str:
    """Activate the newest older release that still verifies."""
    cur = current_version(root)
    for v in reversed(list_versions(root)):
        if cur is not None and v >= cur:
            continue
        try:
            activate(root, v, trusted_keys)
            return v
        except Exception:
            continue
    raise RuntimeError("no verifiable earlier release to roll back to")


def prune(root: Path, keep: int = KEEP_RELEASES) -> list[str]:
    cur = current_version(root)
    versions = list_versions(root)
    removed = []
    for v in versions[:-keep]:
        if v != cur:
            shutil.rmtree(root / v)
            removed.append(v)
    return removed

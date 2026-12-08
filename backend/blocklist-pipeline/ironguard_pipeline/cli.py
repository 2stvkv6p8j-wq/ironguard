"""Command line: python -m ironguard_pipeline <command>

  keygen   --out keys/                       create an encrypted Ed25519 signing key
  fetch    --config config --cache cache     fetch enabled sources (conditional GET)
  build    --config config --cache cache --releases releases --key ... --pub ...
  verify   --releases releases --pub ...     verify CURRENT release
  rollback --releases releases --pub ...     activate previous verifiable release
  status   --releases releases               print current version and counts
"""
from __future__ import annotations

import argparse
import getpass
import json
import os
import sys
from pathlib import Path

from .build import build, fetch_all, load_config
from .envsecret import env_secret
from .release import current_version, rollback, verify_release
from .signing import generate_keypair, load_private, load_public_set


def _passphrase(confirm: bool = False) -> bytes:
    env = env_secret("IG_SIGNING_PASSPHRASE")
    if env:
        return env.encode()
    p = getpass.getpass("Signing key passphrase: ")
    if confirm and getpass.getpass("Repeat: ") != p:
        sys.exit("passphrases differ")
    return p.encode()


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="ironguard_pipeline")
    sub = ap.add_subparsers(dest="cmd", required=True)
    k = sub.add_parser("keygen"); k.add_argument("--out", type=Path, required=True)
    f = sub.add_parser("fetch"); f.add_argument("--config", type=Path, required=True); f.add_argument("--cache", type=Path, required=True)
    b = sub.add_parser("build")
    for a in ("--config", "--cache", "--releases", "--key"):
        b.add_argument(a, type=Path, required=True)
    b.add_argument("--pub", type=Path, action="append", required=True)
    b.add_argument("--accept-delta", action="store_true", help="human-approved override of the delta guard")
    for name in ("verify", "rollback"):
        s = sub.add_parser(name); s.add_argument("--releases", type=Path, required=True)
        s.add_argument("--pub", type=Path, action="append", required=True)
    st = sub.add_parser("status"); st.add_argument("--releases", type=Path, required=True)
    args = ap.parse_args(argv)

    if args.cmd == "keygen":
        kid = generate_keypair(args.out / "signing_key.pem", args.out / "signing_pub.json", _passphrase(True))
        print(f"created key {kid}; store signing_key.pem offline and ship signing_pub.json in the app")
    elif args.cmd == "fetch":
        cfg = load_config(args.config)
        for o in fetch_all(cfg, args.cache):
            print(f"{o.source_id:28s} {o.status:13s} {o.bytes:>10d} B {o.error or ''}")
    elif args.cmd == "build":
        trusted = load_public_set(args.pub)
        key = load_private(args.key, _passphrase())
        rel = build(args.config, args.cache, args.releases, key, trusted, accept_delta=args.accept_delta)
        m = json.loads((rel / "manifest.json").read_text("utf-8"))
        print(json.dumps({"version": m["version"], "counts": m["counts"], "delta": m["delta"]}, indent=1))
    elif args.cmd == "verify":
        v = current_version(args.releases)
        if not v:
            print("no active release"); return 1
        m = verify_release(args.releases / v, load_public_set(args.pub))
        print(f"OK {v} signed by {m['signatures'][0]['kid']}")
    elif args.cmd == "rollback":
        print("now active:", rollback(args.releases, load_public_set(args.pub)))
    elif args.cmd == "status":
        v = current_version(args.releases)
        if not v:
            print("no active release"); return 1
        m = json.loads((args.releases / v / "manifest.json").read_text("utf-8"))
        print(json.dumps({"version": v, "created_at": m["created_at"], "counts": m["counts"],
                          "sources": [{k: s[k] for k in ("id", "parsed_hosts", "stale")} for s in m["sources"]]}, indent=1))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

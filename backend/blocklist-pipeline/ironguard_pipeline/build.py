"""End-to-end build: cached sources -> validated rules -> signed release."""
from __future__ import annotations

import json
import time
from datetime import datetime, timezone
from pathlib import Path

from . import compile as C
from .bloom import BloomFilter
from .fetch import FetchOutcome, fetch_source
from .normalize import normalize_host
from .parsers import parse
from .psl import PublicSuffixList
from .release import (DeltaPolicy, activate, check_delta, current_version, prune,
                      read_domains, write_release)


class BuildError(Exception):
    pass


def load_config(cfg_dir: Path) -> dict:
    return {
        "sources": json.loads((cfg_dir / "sources.json").read_text("utf-8")),
        "pipeline": json.loads((cfg_dir / "pipeline.json").read_text("utf-8")),
        "essentials": C.load_essentials((cfg_dir / "essential_domains.txt").read_text("utf-8")),
        "exceptions": C.load_host_set((cfg_dir / "exceptions.txt").read_text("utf-8")),
        "priority": [ln.strip() for ln in (cfg_dir / "screen_time_priority.txt").read_text("utf-8").splitlines()
                     if ln.strip() and not ln.startswith("#")],
    }


def fetch_all(cfg: dict, cache_dir: Path, *, resolve_check: bool = True) -> list[FetchOutcome]:
    outs = []
    for src in cfg["sources"]["sources"]:
        if src.get("enabled"):
            outs.append(fetch_source(src, cache_dir, resolve_check=resolve_check))
    return outs


def probe_hosts(zone: str | None) -> tuple[list[str], list[str], list[str]]:
    """Synthetic, IronGuard-controlled endpoints used by Protection Lab.

    deny.<zone>                 blocked by every layer (DNS, URL filter, Safari)
    allow.<zone>                negative control; must stay reachable
    allow.<zone>/ig-blocked-path  URL-filter-only path rule: host resolves (DNS
                                allows it) but the system URL filter denies the path.
    """
    if not zone:
        return [], [], []
    res = normalize_host(zone, allow_reserved=True)
    if not res.ok:
        raise BuildError(f"invalid probe zone {zone!r}")
    z = res.host
    return [f"deny.{z}"], [f"allow.{z}"], [f"allow.{z}/ig-blocked-path"]


def build(cfg_dir: Path, cache_dir: Path, releases: Path, signing_key, trusted_keys: dict, *,
          now: float | None = None, accept_delta: bool = False, psl_text: str | None = None) -> Path:
    now = now or time.time()
    cfg = load_config(cfg_dir)
    pcfg = cfg["pipeline"]
    source_hosts: dict[str, set[str]] = {}
    provenance = []
    stale_after = pcfg.get("stale_after_hours", 48) * 3600
    for src in cfg["sources"]["sources"]:
        if not src.get("enabled") or src.get("role") == "psl":
            continue
        body = cache_dir / f"{src['id']}.body"
        meta_p = cache_dir / f"{src['id']}.meta.json"
        if not body.exists():
            if src.get("required", True):
                raise BuildError(f"required source {src['id']} has no cached body")
            continue
        meta = json.loads(meta_p.read_text("utf-8")) if meta_p.exists() else {}
        text = body.read_text("utf-8", errors="replace")
        pr = parse(src["format"], text)
        if len(pr.hosts) < src.get("min_entries", 1):
            raise BuildError(f"source {src['id']} parsed only {len(pr.hosts)} hosts (< min_entries); possible truncation/poisoning")
        source_hosts[src["id"]] = pr.hosts
        fetched_at = meta.get("fetched_at")
        provenance.append({
            "id": src["id"], "name": src["name"], "license": src["license"],
            "attribution": src["attribution"], "url": src["url"],
            "sha256": meta.get("sha256"), "fetched_at": fetched_at,
            "stale": bool(fetched_at and now - fetched_at > stale_after),
            "lines": pr.lines, "parsed_hosts": len(pr.hosts), "rejects": dict(pr.rejects),
            "confidence": src.get("confidence", "medium"),
        })
    if not source_hosts:
        raise BuildError("no sources available")
    psl_src = next((s for s in cfg["sources"]["sources"] if s.get("role") == "psl" and s.get("enabled")), None)
    if psl_text is None and psl_src and (cache_dir / f"{psl_src['id']}.body").exists():
        psl_text = (cache_dir / f"{psl_src['id']}.body").read_text("utf-8")
    psl = PublicSuffixList(psl_text) if psl_text else PublicSuffixList.builtin()

    accepted, report = C.merge(source_hosts, cfg["essentials"], cfg["exceptions"], psl)
    deny_probes, allow_probes, path_probes = probe_hosts(pcfg.get("probe_zone"))
    accepted |= set(deny_probes)
    collapsed = C.collapse(accepted)
    report.collapsed_hosts = len(collapsed)

    prev_v = current_version(releases)
    previous = read_domains(releases / prev_v) if prev_v else set()
    policy = DeltaPolicy(**pcfg.get("delta_guard", {}))
    if accept_delta:
        policy = DeltaPolicy(1.0, 1e9, 0)
    delta = check_delta(previous, set(collapsed), policy)

    version = datetime.fromtimestamp(now, tz=timezone.utc).strftime("%Y.%m.%d.%H%M%S")
    keys = sorted(set(C.url_filter_keys(accepted)) | set(path_probes))
    bloom = BloomFilter.build(keys, fp_rate=pcfg.get("bloom_fp_rate", 1e-4),
                              murmur_seed=pcfg.get("bloom_murmur_seed", 0x1F0A2D17))
    conf = {s["id"]: s.get("confidence", "medium") for s in cfg["sources"]["sources"]}
    probes_first = deny_probes + [h for h in C.prioritize(collapsed, source_hosts, conf) if h not in deny_probes]
    safari = C.safari_rules(probes_first, report, pcfg.get("safari_rule_limit", C.SAFARI_RULE_LIMIT))
    added = sorted(set(collapsed) - previous)
    removed = sorted(previous - set(collapsed))
    artifacts = {
        "domains.txt": ("\n".join(collapsed) + "\n").encode(),
        "adguard.txt": C.adguard_rules(collapsed, version).encode(),
        "safari_rules.json": json.dumps(safari, separators=(",", ":")).encode(),
        "url_filter_keys.txt": ("\n".join(keys) + "\n").encode(),
        "pir_input.txtpb": C.pir_textproto(keys).encode(),
        "bloom.bin": bloom.to_bytes(),
        "screen_time_priority.json": json.dumps(C.screen_time_priority(cfg["priority"], accepted)).encode(),
        "delta.json": json.dumps({"from": prev_v, "added": added, "removed": removed}).encode(),
        "report.json": C.dumps(report.as_dict()).encode(),
    }
    meta = {
        "created_at": datetime.fromtimestamp(now, tz=timezone.utc).isoformat(),
        "previous_version": prev_v,
        "counts": {"unique_hosts": len(accepted), "collapsed_hosts": len(collapsed),
                   "url_filter_keys": len(keys), "safari_rules": len(safari),
                   "safari_truncated": report.safari_truncated},
        "delta": delta,
        "bloom": {"bit_count": bloom.bit_count, "hash_count": bloom.hash_count,
                  "murmur_seed": bloom.murmur_seed, "tag": bloom.tag(),
                  "compat": "unverified-against-apple-tool"},
        "sources": provenance,
        "probes": {"deny": deny_probes, "allow": allow_probes, "url_path_deny": path_probes},
        "stale_threshold_hours": pcfg.get("stale_after_hours", 48),
    }
    rel = write_release(releases, version, artifacts, meta, signing_key)
    activate(releases, version, trusted_keys)
    prune(releases)
    return rel

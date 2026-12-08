"""Merge, filter and compile source rules into every enforcement format.

Precedence (highest first, deterministic):
1. Essential protection  - essential domains and their ancestors are never blocked;
   ``strict`` essentials also protect every descendant (e.g. *.apple.com).
2. Public-suffix guard    - a rule that is itself a public suffix (``co.uk``,
   ``github.io``) is rejected; it would block unrelated sites.
3. Reviewed exceptions    - human-reviewed false positives (config/exceptions.txt).
4. Block rules            - union of enabled sources.
"""
from __future__ import annotations

import json
import re
from collections import Counter, defaultdict
from dataclasses import dataclass, field

from .normalize import is_subdomain_or_equal, normalize_host, parent_domains
from .psl import PublicSuffixList

SAFARI_RULE_LIMIT = 150_000   # WebKit content-blocker limit per extension (verify per iOS release)
SCREEN_TIME_WEB_LIMIT = 49    # ManagedSettings .specific reported to fail at >= 50 (forum 730444)


@dataclass
class Essential:
    host: str
    strict: bool  # protect descendants as well


def load_essentials(text: str) -> list[Essential]:
    out = []
    for line in text.splitlines():
        line = line.split("#", 1)[0].strip()
        if not line:
            continue
        strict = line.startswith("strict:")
        host = line.split(":", 1)[1] if strict else line
        res = normalize_host(host)
        if not res.ok:
            raise ValueError(f"invalid essential entry {line!r}: {res.reason}")
        out.append(Essential(res.host, strict))  # type: ignore[arg-type]
    return out


def load_host_set(text: str) -> set[str]:
    out = set()
    for line in text.splitlines():
        line = line.split("#", 1)[0].strip()
        if not line:
            continue
        res = normalize_host(line)
        if not res.ok:
            raise ValueError(f"invalid entry {line!r}: {res.reason}")
        out.add(res.host)
    return out


@dataclass
class CompileReport:
    per_source: dict = field(default_factory=dict)
    rejected: Counter = field(default_factory=Counter)
    rejected_examples: dict = field(default_factory=lambda: defaultdict(list))
    unique_hosts: int = 0
    collapsed_hosts: int = 0
    safari_rules: int = 0
    safari_truncated: int = 0

    def reject(self, reason: str, host: str) -> None:
        self.rejected[reason] += 1
        if len(self.rejected_examples[reason]) < 5:
            self.rejected_examples[reason].append(_redact(host))

    def as_dict(self) -> dict:
        return {
            "per_source": self.per_source,
            "rejected": dict(self.rejected),
            "rejected_examples_redacted": dict(self.rejected_examples),
            "unique_hosts": self.unique_hosts,
            "collapsed_hosts": self.collapsed_hosts,
            "safari_rules": self.safari_rules,
            "safari_truncated": self.safari_truncated,
        }


def _redact(host: str) -> str:
    """Reports never become a directory of gambling sites: keep only shape."""
    parts = host.split(".")
    if len(parts) < 2:
        return "***"
    return "*" * min(len(parts[-2]), 3) + "." + parts[-1]


def merge(source_hosts: dict[str, set[str]], essentials: list[Essential], exceptions: set[str],
          psl: PublicSuffixList) -> tuple[set[str], CompileReport]:
    report = CompileReport()
    union: set[str] = set()
    for sid, hosts in sorted(source_hosts.items()):
        report.per_source[sid] = {"parsed": len(hosts)}
        union |= hosts
    ess_exact = {e.host for e in essentials}
    ess_strict = [e.host for e in essentials if e.strict]
    # Ancestors of essentials (blocking "lv" or "gov.lv" would break "vid.gov.lv").
    ess_ancestors = set()
    for e in essentials:
        ess_ancestors.update(parent_domains(e.host))
    accepted: set[str] = set()
    for host in sorted(union):
        if psl.is_public_suffix(host):
            report.reject("public_suffix", host)
            continue
        if host in ess_exact or host in ess_ancestors:
            report.reject("essential_conflict", host)
            continue
        if any(is_subdomain_or_equal(host, s) for s in ess_strict):
            report.reject("essential_descendant", host)
            continue
        if host in exceptions or any(p in exceptions for p in parent_domains(host)):
            report.reject("reviewed_exception", host)
            continue
        accepted.add(host)
    for sid, hosts in source_hosts.items():
        own = hosts & accepted
        others = set().union(*(h for s, h in source_hosts.items() if s != sid)) if len(source_hosts) > 1 else set()
        report.per_source[sid].update({"accepted": len(own), "unique_contribution": len(own - others)})
    report.unique_hosts = len(accepted)
    return accepted, report


def collapse(hosts: set[str]) -> list[str]:
    """Drop hosts already covered by a blocked ancestor (DNS/Safari match subdomains)."""
    out = [h for h in hosts if not any(p in hosts for p in parent_domains(h))]
    return sorted(out)


def adguard_rules(collapsed: list[str], version: str) -> str:
    head = [
        f"! Title: IronGuard gambling protection {version}",
        "! Generated by ironguard_pipeline; see BLOCKLIST_SOURCES.md for attribution",
    ]
    return "\n".join(head + [f"||{h}^" for h in collapsed]) + "\n"


def prioritize(collapsed: list[str], source_hosts: dict[str, set[str]], confidence: dict[str, str]) -> list[str]:
    """Order for size-limited layers: hosts confirmed by more sources first, then by
    the highest source confidence, then alphabetically (deterministic)."""
    weight = {"high": 3, "medium": 2, "low": 1}

    def key(h: str):
        listed = [sid for sid, hs in source_hosts.items() if h in hs]
        return (-len(listed), -max((weight.get(confidence.get(s, "low"), 1) for s in listed), default=0), h)

    return sorted(collapsed, key=key)


def safari_rules(collapsed: list[str], report: CompileReport, limit: int = SAFARI_RULE_LIMIT) -> list[dict]:
    """``collapsed`` must already be in priority order (see ``prioritize``)."""
    rules = []
    for h in collapsed[:limit]:
        pattern = r"^[^:]+://+([^:/]+\.)?" + re.escape(h).replace(r"\-", "-") + r"[:/]"
        rules.append({"trigger": {"url-filter": pattern}, "action": {"type": "block"}})
    report.safari_rules = len(rules)
    report.safari_truncated = max(0, len(collapsed) - limit)
    return rules


def url_filter_keys(accepted: set[str]) -> list[str]:
    """Keys for Apple's Bloom prefilter + PIR database.

    The system Punycodes the URL and enumerates sub-URLs; by default the scheme
    and a leading ``www`` are excluded and matching is case-insensitive
    (NEURLFilterManager.ParsingConfiguration docs). Hosts are therefore stored
    bare and uncollapsed, so a listed subdomain matches even if parent-domain
    enumeration behaves differently than assumed. Protection Lab verifies both.
    """
    keys = set()
    for h in accepted:
        keys.add(h[4:] if h.startswith("www.") and h.count(".") >= 2 else h)
    return sorted(keys)


def pir_textproto(keys: list[str]) -> str:
    """Input for apple/pir-service-example PIRProcessDatabase.

    Row schema (``rows { keyword: ... value: ... }``) follows the KeywordDatabase
    proto used by the Live Caller ID sample. The URL-filter value semantics are
    not documented on the pages read on 2026-12-07; value "1" = deny is our
    convention and MUST be checked against Apple's SimpleURLFilter sample data
    before production (docs/ENTITLEMENTS.md, "PIR").
    """
    lines = []
    for k in keys:
        esc = k.replace("\\", "\\\\").replace('"', '\\"')
        lines.append(f'rows {{\n  keyword: "{esc}"\n  value: "1"\n}}')
    return "\n".join(lines) + "\n"


def screen_time_priority(priority: list[str], accepted: set[str]) -> list[str]:
    """Small curated backup list for ManagedSettings, never a shard of the main list."""
    return [h for h in priority if h in accepted][:SCREEN_TIME_WEB_LIMIT]


def dumps(obj) -> str:
    return json.dumps(obj, sort_keys=True, indent=1, ensure_ascii=False)

"""Strict parsers for the list formats published by permitted sources.

Parsers never execute or interpret source content beyond extracting candidate
hostnames. Unknown syntax is counted as a reject, never silently widened into
a broader rule (e.g. adblock cosmetic filters or regex rules are dropped).
"""
from __future__ import annotations

import re
from collections import Counter
from dataclasses import dataclass, field
from typing import Iterable

from .normalize import normalize_host

MAX_LINE_LEN = 1024
_HOSTS_SINK = {"0.0.0.0", "127.0.0.1", "::", "::1", "0", "::0"}
_ADBLOCK_RE = re.compile(r"^\|\|([^\^/\$\*|]+)\^(\$[a-z0-9,=~_-]*)?$", re.I)
_DNSMASQ_RE = re.compile(r"^(?:address|local|server)=/([^/]+)/(?:[^/]*)$", re.I)


@dataclass
class ParseResult:
    hosts: set[str] = field(default_factory=set)
    rejects: Counter = field(default_factory=Counter)
    lines: int = 0

    def add(self, candidate: str) -> None:
        res = normalize_host(candidate)
        if res.ok:
            self.hosts.add(res.host)  # type: ignore[arg-type]
        else:
            self.rejects[res.reason] += 1


def _clean_lines(text: str) -> Iterable[str]:
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith(("#", "!", "//", ";", "[")):
            continue
        if len(line) > MAX_LINE_LEN:
            yield "\x00too_long"
            continue
        # strip trailing inline comments
        line = line.split(" #", 1)[0].split("\t#", 1)[0].strip()
        if line:
            yield line


def parse_domains(text: str) -> ParseResult:
    """One hostname per line (HaGeZi `domains`, Block List Project `-nl`)."""
    out = ParseResult()
    for line in _clean_lines(text):
        out.lines += 1
        if line == "\x00too_long" or " " in line or "\t" in line:
            out.rejects["malformed"] += 1
            continue
        out.add(line)
    return out


def parse_wildcard_domains(text: str) -> ParseResult:
    """`*.example.com` or `example.com` per line; both mean the domain and subdomains."""
    out = ParseResult()
    for line in _clean_lines(text):
        out.lines += 1
        if line.startswith("*."):
            line = line[2:]
        if "*" in line or " " in line:
            out.rejects["malformed"] += 1
            continue
        out.add(line)
    return out


def parse_hosts(text: str) -> ParseResult:
    """`0.0.0.0 example.com` hosts-file format. Non-sink IPs are rejected:
    a source that redirects to a real address is not a blocklist entry."""
    out = ParseResult()
    for line in _clean_lines(text):
        out.lines += 1
        parts = line.split()
        if len(parts) < 2 or parts[0] not in _HOSTS_SINK:
            out.rejects["malformed"] += 1
            continue
        for host in parts[1:]:
            if host in ("localhost", "localhost.localdomain", "local", "broadcasthost"):
                continue
            out.add(host)
    return out


def parse_adblock(text: str) -> ParseResult:
    """Only the network rule `||host^` (optionally `$important`) is accepted."""
    out = ParseResult()
    for line in _clean_lines(text):
        out.lines += 1
        if line.startswith("@@"):
            out.rejects["exception_rule_ignored"] += 1
            continue
        m = _ADBLOCK_RE.match(line)
        if not m:
            out.rejects["unsupported_syntax"] += 1
            continue
        out.add(m.group(1))
    return out


def parse_dnsmasq(text: str) -> ParseResult:
    out = ParseResult()
    for line in _clean_lines(text):
        out.lines += 1
        m = _DNSMASQ_RE.match(line)
        if not m:
            out.rejects["unsupported_syntax"] += 1
            continue
        out.add(m.group(1))
    return out


PARSERS = {
    "domains": parse_domains,
    "wildcard": parse_wildcard_domains,
    "hosts": parse_hosts,
    "adblock": parse_adblock,
    "dnsmasq": parse_dnsmasq,
}


def parse(fmt: str, text: str) -> ParseResult:
    try:
        return PARSERS[fmt](text)
    except KeyError:
        raise ValueError(f"unknown source format: {fmt}") from None

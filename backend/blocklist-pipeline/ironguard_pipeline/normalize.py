"""Hostname normalisation and validation.

Every rule that enters the IronGuard database passes through ``normalize_host``.
The function is deliberately strict: anything ambiguous is rejected rather than
guessed, because a wrong rule either leaves a gap or breaks an unrelated site.
"""
from __future__ import annotations

import ipaddress
import re
from dataclasses import dataclass

try:  # IDNA 2008 (UTS-46) when the `idna` package is present.
    import idna as _idna  # type: ignore
except Exception:  # pragma: no cover - exercised only on minimal installs
    _idna = None

MAX_HOST_LEN = 253
MAX_LABEL_LEN = 63
_LABEL_RE = re.compile(r"^(?!-)[a-z0-9-]{1,63}(?<!-)$")
_PUNY_LABEL_RE = re.compile(r"^xn--[a-z0-9-]{1,59}$")

# Special-use and private namespaces that must never appear in a public list.
RESERVED_SUFFIXES = (
    "localhost", "local", "lan", "home", "internal", "intranet", "corp",
    "home.arpa", "in-addr.arpa", "ip6.arpa", "invalid", "onion", "alt",
    "example", "test",
)


class RejectReason:
    EMPTY = "empty"
    TOO_LONG = "too_long"
    IP_LITERAL = "ip_literal"
    BAD_LABEL = "bad_label"
    SINGLE_LABEL = "single_label"
    RESERVED = "reserved_namespace"
    IDNA = "idna_error"
    WILDCARD = "wildcard"


@dataclass(frozen=True)
class NormalizeResult:
    host: str | None
    reason: str | None = None

    @property
    def ok(self) -> bool:
        return self.host is not None


def _to_ascii(label_text: str) -> str:
    if label_text.isascii():
        return label_text
    if _idna is not None:
        return _idna.encode(label_text, uts46=True, transitional=False).decode("ascii")
    return label_text.encode("idna").decode("ascii")


def normalize_host(raw: str, *, allow_reserved: bool = False) -> NormalizeResult:
    """Return the canonical A-label (punycode) form of ``raw`` or a reject reason.

    Canonical form: lower case, no trailing dot, no scheme/port/path, punycode
    for internationalised labels. ``allow_reserved`` exists only for synthetic
    probe zones in tests.
    """
    if raw is None:
        return NormalizeResult(None, RejectReason.EMPTY)
    s = raw.strip()
    if not s:
        return NormalizeResult(None, RejectReason.EMPTY)
    # Strip a URL wrapper if one slipped through a parser.
    if "://" in s:
        s = s.split("://", 1)[1]
    s = s.split("/", 1)[0].split("?", 1)[0].split("#", 1)[0]
    if "@" in s:  # userinfo is never part of a host rule
        return NormalizeResult(None, RejectReason.BAD_LABEL)
    if s.startswith("[") or s.count(":") > 1:
        try:
            ipaddress.ip_address(s.strip("[]").split("%", 1)[0])
            return NormalizeResult(None, RejectReason.IP_LITERAL)
        except ValueError:
            return NormalizeResult(None, RejectReason.BAD_LABEL)
    if ":" in s:
        s, _, port = s.partition(":")
        if not port.isdigit():
            return NormalizeResult(None, RejectReason.BAD_LABEL)
    s = s.rstrip(".")
    if "*" in s:
        return NormalizeResult(None, RejectReason.WILDCARD)
    try:
        ipaddress.ip_address(s)
        return NormalizeResult(None, RejectReason.IP_LITERAL)
    except ValueError:
        pass
    try:
        labels = [_to_ascii(lbl).lower() for lbl in s.split(".")]
    except Exception:
        return NormalizeResult(None, RejectReason.IDNA)
    if any(not lbl for lbl in labels):
        return NormalizeResult(None, RejectReason.BAD_LABEL)
    host = ".".join(labels)
    if len(host) > MAX_HOST_LEN:
        return NormalizeResult(None, RejectReason.TOO_LONG)
    for lbl in labels:
        if len(lbl) > MAX_LABEL_LEN:
            return NormalizeResult(None, RejectReason.TOO_LONG)
        if lbl.startswith("xn--"):
            if not _PUNY_LABEL_RE.match(lbl) or lbl.endswith("-"):
                return NormalizeResult(None, RejectReason.BAD_LABEL)
            try:
                if _idna is not None:
                    _idna.decode(lbl)
                else:  # stdlib fallback: the A-label must round-trip exactly
                    u = lbl[4:].encode("ascii").decode("punycode")
                    if not u or u.isascii() or "xn--" + u.encode("punycode").decode("ascii") != lbl:
                        raise ValueError(lbl)
            except Exception:
                return NormalizeResult(None, RejectReason.IDNA)
        elif not _LABEL_RE.match(lbl):
            # Underscores appear in SRV-style names but never in web hosts we block.
            return NormalizeResult(None, RejectReason.BAD_LABEL)
    if len(labels) < 2:
        return NormalizeResult(None, RejectReason.SINGLE_LABEL)
    if labels[-1].isdigit():
        return NormalizeResult(None, RejectReason.BAD_LABEL)
    if not allow_reserved:
        for suffix in RESERVED_SUFFIXES:
            if host == suffix or host.endswith("." + suffix):
                return NormalizeResult(None, RejectReason.RESERVED)
    return NormalizeResult(host)


def parent_domains(host: str) -> list[str]:
    """``a.b.c.com`` -> ``['b.c.com', 'c.com', 'com']`` (nearest first)."""
    parts = host.split(".")
    return [".".join(parts[i:]) for i in range(1, len(parts))]


def is_subdomain_or_equal(host: str, ancestor: str) -> bool:
    return host == ancestor or host.endswith("." + ancestor)

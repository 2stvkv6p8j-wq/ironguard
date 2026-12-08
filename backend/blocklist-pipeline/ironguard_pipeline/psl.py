"""Public Suffix List matcher (https://publicsuffix.org/list/ algorithm).

Used to reject blanket rules such as ``co.uk`` or ``github.io`` that would block
thousands of unrelated sites. The full list is fetched by the pipeline as a
normal source (``publicsuffix`` in config/sources.json); a small built-in
snapshot keeps tests and offline builds safe.
"""
from __future__ import annotations

from .normalize import normalize_host

# Minimal offline fallback. The production build always loads the full list.
BUILTIN_RULES = """
com
net
org
info
biz
io
co
eu
lv
com.lv
org.lv
net.lv
id.lv
ru
ee
lt
uk
co.uk
org.uk
de
fr
bet
casino
poker
games
*.ck
!www.ck
github.io
blogspot.com
herokuapp.com
cloudfront.net
appspot.com
pages.dev
vercel.app
netlify.app
azurewebsites.net
s3.amazonaws.com
"""


class PublicSuffixList:
    def __init__(self, text: str):
        self.rules: set[str] = set()
        self.wildcards: set[str] = set()
        self.exceptions: set[str] = set()
        for line in text.splitlines():
            line = line.strip()
            if not line or line.startswith("//"):
                continue
            rule = line.split()[0]
            if rule.startswith("!"):
                self.exceptions.add(self._norm(rule[1:]))
            elif rule.startswith("*."):
                self.wildcards.add(self._norm(rule[2:]))
            else:
                self.rules.add(self._norm(rule))

    @staticmethod
    def _norm(rule: str) -> str:
        if "." not in rule:  # single-label TLD rules are valid PSL entries
            return rule.encode("idna").decode("ascii").lower() if not rule.isascii() else rule.lower()
        res = normalize_host(rule, allow_reserved=True)
        return res.host or rule.lower()

    @classmethod
    def builtin(cls) -> "PublicSuffixList":
        return cls(BUILTIN_RULES)

    def public_suffix(self, host: str) -> str:
        labels = host.split(".")
        best = labels[-1]  # default rule "*"
        for i in range(len(labels)):
            cand = ".".join(labels[i:])
            if cand in self.exceptions:
                return ".".join(labels[i + 1:])
            if cand in self.rules and len(cand) > len(best):
                best = cand
            if i + 1 < len(labels):
                parent = ".".join(labels[i + 1:])
                if parent in self.wildcards and len(cand) > len(best):
                    best = cand
        return best

    def is_public_suffix(self, host: str) -> bool:
        return self.public_suffix(host) == host

    def registrable_domain(self, host: str) -> str | None:
        ps = self.public_suffix(host)
        if host == ps:
            return None
        rest = host[: -len(ps) - 1].split(".")
        return rest[-1] + "." + ps

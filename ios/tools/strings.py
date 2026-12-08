"""Generates Localizable.xcstrings catalogues (en, lv, ru) and checks coverage.

    python tools/strings.py          # check + write catalogues
    python tools/strings.py --check  # check only (CI); exit 1 on any problem

Checks:
  * every key referenced in Swift (literal or interpolated) exists in strings_table.T;
  * every dynamic key family ("layer.{}.title") has at least one entry;
  * all three languages are non-empty and use the same format specifiers in the same order
    (positional %1$@ forms are normalised).
"""
from __future__ import annotations

import json
import pathlib
import re
import sys

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from extract_keys import scan  # noqa: E402
from strings_table import DESIGN_PREFIXES, SHIELD_ACTION_PREFIXES, T, WIDGET_PREFIXES  # noqa: E402

IOS = HERE.parent
APP = IOS / "IronGuardApp"
PKG = IOS / "Packages" / "IronGuardKit" / "Sources"
LANGS = ("en", "lv", "ru")
SPEC = re.compile(r"%(?:\d+\$)?(lld|ld|d|@)|%%")
# SF Symbol names and identifiers that look like dotted keys but are not UI text.
NOT_KEYS = {"checkmark.circle.fill", "chevron.left", "chevron.right", "doc.on.doc", "ellipsis.circle",
            "eurosign.circle", "plus.circle", "shield.lefthalf.filled", "square.and.arrow.up"}


def specs(s: str) -> list[str]:
    return [m.group(1) for m in SPEC.finditer(s) if m.group(1)]


def table_pattern(source_key: str) -> re.Pattern:
    """Source key with {} placeholders -> regex over table keys."""
    parts = source_key.split(" ", 1)
    head = re.escape(parts[0]).replace(r"\{\}", r"[A-Za-z0-9_.]+")
    if len(parts) == 1:
        return re.compile("^" + head + "$")
    n = parts[1].count("{}")
    return re.compile("^" + head + "".join(r" %(?:lld|@)" for _ in range(n)) + "$")


def check() -> list[str]:
    problems: list[str] = []
    used = {**scan(APP), **scan(PKG)}
    for key, files in sorted(used.items()):
        if key in NOT_KEYS:
            continue
        # Layer detail ids ("dns.probe_blocked") are displayed as "detail.<id>".
        if "detail." + key in T:
            continue
        pat = table_pattern(key)
        if not any(pat.match(k) for k in T):
            problems.append(f"missing key: {key!r} (used in {', '.join(sorted(files))[:80]})")
    for key, vals in T.items():
        if len(vals) != 3 or any(not v.strip() for v in vals):
            problems.append(f"empty translation: {key}")
            continue
        base = specs(vals[0])
        for lang, v in zip(LANGS[1:], vals[1:]):
            if specs(v) != base:
                problems.append(f"specifier mismatch in {key} [{lang}]: {specs(v)} vs en {base}")
        declared = specs(key)
        if declared and declared != base:
            problems.append(f"key/value specifier mismatch in {key}: key {declared} vs en {base}")
    return problems


def catalogue(keys: list[str]) -> str:
    strings = {}
    for k in sorted(keys):
        strings[k] = {
            "extractionState": "manual",
            "localizations": {lang: {"stringUnit": {"state": "translated" if lang == "en" else "needs_review",
                                                    "value": T[k][i]}} for i, lang in enumerate(LANGS)},
        }
    return json.dumps({"sourceLanguage": "en", "strings": strings, "version": "1.0"}, ensure_ascii=False, indent=2) + "\n"


def write() -> dict[str, int]:
    allk = list(T)
    targets = {
        APP / "App" / "Resources" / "Localizable.xcstrings": allk,
        APP / "Extensions" / "Widgets" / "Localizable.xcstrings": [k for k in allk if k.startswith(WIDGET_PREFIXES)],
        APP / "Extensions" / "ShieldAction" / "Localizable.xcstrings": [k for k in allk if k.startswith(SHIELD_ACTION_PREFIXES)],
        PKG / "DesignSystem" / "Resources" / "Localizable.xcstrings": [k for k in allk if k.startswith(DESIGN_PREFIXES)],
    }
    out = {}
    for path, keys in targets.items():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(catalogue(keys), encoding="utf-8")
        out[str(path.relative_to(IOS))] = len(keys)
    return out


if __name__ == "__main__":
    problems = check()
    for p in problems:
        print("PROBLEM", p)
    print(f"{len(T)} keys, {len(problems)} problems")
    if problems:
        sys.exit(1)
    if "--check" not in sys.argv:
        for path, n in write().items():
            print(f"wrote {path} ({n} keys)")

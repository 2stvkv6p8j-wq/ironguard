"""Lists localization keys referenced by Swift sources.

A key is any string literal in dot notation ("protect.title"). Interpolations inside a key
("lock.commitment.cooldown \\(hours)") are reported as "{}"; strings.py declares the real
format specifier (%lld for integers, %@ for everything else, as SwiftUI generates them).
Keys built at runtime ("layer.\\(rawValue).title") are expanded in strings.py's DYNAMIC list.
"""
import pathlib
import re
import sys

INTERP = re.compile(r"\\\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\)")
LITERAL = re.compile(r'"((?:[^"\\\n]|\\.)*)"')
KEY = re.compile(r"^[a-z][a-z0-9_]*(?:\.[a-z0-9_]+|\.\{\})+(?: .*)?$")
SKIP_PREFIX = ("ig.", "com.", "group.", "ironguard.", "kern.", "goal.star", "badge.", "chart.{}")
SKIP_SUFFIX = (".json", ".bin", ".txt", ".jpg", ".igbackup", ".swift", ".txtpb")


def scan(root: pathlib.Path) -> dict[str, set[str]]:
    found: dict[str, set[str]] = {}
    for f in sorted(root.rglob("*.swift")):
        for line in f.read_text(encoding="utf-8").splitlines():
            if line.strip().startswith("//"):
                continue
            line = INTERP.sub("{}", line)          # remove interpolations before matching quotes
            for m in LITERAL.finditer(line):
                k = m.group(1)
                if not KEY.match(k) or k.startswith(SKIP_PREFIX) or k.endswith(SKIP_SUFFIX) or "://" in k:
                    continue
                found.setdefault(k, set()).add(f.relative_to(root).as_posix())
    return found


if __name__ == "__main__":
    for k, files in sorted(scan(pathlib.Path(sys.argv[1])).items()):
        print(f"{k}\t{','.join(sorted(files))[:90]}")

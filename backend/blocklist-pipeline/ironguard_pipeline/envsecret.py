"""Read a secret from NAME or from the file named by NAME_FILE (Docker/K8s secrets)."""
from __future__ import annotations

import os


def env_secret(name: str, default: str | None = None) -> str | None:
    if os.environ.get(name):
        return os.environ[name]
    path = os.environ.get(name + "_FILE")
    if path:
        with open(path, "r", encoding="utf-8") as f:
            return f.read().strip()
    return default

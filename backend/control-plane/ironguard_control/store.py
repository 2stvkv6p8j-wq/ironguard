"""Persistence. SQLite for development and tests; the SQL is kept to the common
subset so the same schema runs on PostgreSQL in production (see migrations/)."""
from __future__ import annotations

import json
import sqlite3
import threading
from pathlib import Path

SCHEMA = """
CREATE TABLE IF NOT EXISTS devices (
  id TEXT PRIMARY KEY,
  public_key BLOB NOT NULL,
  role TEXT NOT NULL CHECK (role IN ('protected','guardian')),
  created_at REAL NOT NULL,
  telemetry_opt_in INTEGER NOT NULL DEFAULT 0,
  locale TEXT
);
CREATE TABLE IF NOT EXISTS nonces (
  device_id TEXT NOT NULL,
  nonce TEXT NOT NULL,
  seen_at REAL NOT NULL,
  PRIMARY KEY (device_id, nonce)
);
CREATE TABLE IF NOT EXISTS sessions (
  id TEXT PRIMARY KEY,
  device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
  state TEXT NOT NULL,
  doc TEXT NOT NULL,
  created_at REAL NOT NULL,
  ends_at REAL NOT NULL
);
CREATE INDEX IF NOT EXISTS sessions_device ON sessions(device_id, state);
CREATE TABLE IF NOT EXISTS pairings (
  code_hash TEXT PRIMARY KEY,
  protected_device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
  expires_at REAL NOT NULL,
  used INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS guardian_links (
  protected_device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
  guardian_device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
  consented_at REAL NOT NULL,
  PRIMARY KEY (protected_device_id, guardian_device_id)
);
CREATE TABLE IF NOT EXISTS health_reports (
  device_id TEXT PRIMARY KEY REFERENCES devices(id) ON DELETE CASCADE,
  doc TEXT NOT NULL,
  reported_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS aggregates (
  device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
  period_start REAL NOT NULL,
  doc TEXT NOT NULL,
  received_at REAL NOT NULL,
  PRIMARY KEY (device_id, period_start)
);
CREATE TABLE IF NOT EXISTS audit (
  seq INTEGER PRIMARY KEY AUTOINCREMENT,
  at REAL NOT NULL,
  device_id TEXT,
  action TEXT NOT NULL,
  detail TEXT NOT NULL
);
"""


class Store:
    def __init__(self, path: str | Path = ":memory:"):
        self._lock = threading.RLock()
        self.db = sqlite3.connect(str(path), check_same_thread=False, isolation_level=None)
        self.db.row_factory = sqlite3.Row
        self.db.execute("PRAGMA foreign_keys = ON")
        self.db.executescript(SCHEMA)

    def tx(self):
        store = self

        class _Tx:
            def __enter__(self_inner):
                store._lock.acquire()
                store.db.execute("BEGIN IMMEDIATE")
                return store.db

            def __exit__(self_inner, exc_type, *_):
                try:
                    store.db.execute("ROLLBACK" if exc_type else "COMMIT")
                finally:
                    store._lock.release()
                return False

        return _Tx()

    def one(self, sql: str, *args):
        with self._lock:
            return self.db.execute(sql, args).fetchone()

    def all(self, sql: str, *args):
        with self._lock:
            return self.db.execute(sql, args).fetchall()

    def audit(self, db, at: float, device_id: str | None, action: str, detail: dict) -> None:
        # detail must never contain URLs, tokens, journal text or passcodes.
        db.execute("INSERT INTO audit(at, device_id, action, detail) VALUES (?,?,?,?)",
                   (at, device_id, action, json.dumps(detail, sort_keys=True)))

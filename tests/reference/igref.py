"""Reference implementation of IronGuard's client-side engines.

The Swift packages (ios/Packages/IronGuardKit/Sources/SavingsCore, RecoveryCore,
BackupCore) implement the same algorithms. This file produces
tests/fixtures/*.json; the Swift test suite replays those vectors, so the two
implementations must agree to the cent and to the day.

Conventions shared with Swift:
* money is integer minor units (cents); rounding of required amounts is UP to the cent
  (you never get told to save slightly too little).
* dates are calendar days (ISO yyyy-mm-dd) in the user's time zone; ``day`` ints are
  days since 1970-01-01.
* averages use half-up rounding to the cent.
"""
from __future__ import annotations

import base64
import datetime as dt
import hashlib
import hmac
import json
import math
import os
import zlib
from dataclasses import dataclass, field

from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF

EPOCH = dt.date(1970, 1, 1)
DAYS_PER_MONTH = 30.436875  # 365.2425 / 12


def day_of(iso: str) -> int:
    return (dt.date.fromisoformat(iso) - EPOCH).days


def iso_of(day: int) -> str:
    return (EPOCH + dt.timedelta(days=day)).isoformat()


def ceil_div(a: int, b: int) -> int:
    return -(-a // b)


def round_half_up(x: float) -> int:
    return int(math.floor(x + 0.5))


# --------------------------------------------------------------------- savings
@dataclass
class Income:
    amount: int            # cents per occurrence
    first_day: int
    recurrence: str        # none | weekly | biweekly | monthly
    allocation_pct: int    # 0..100 planned share saved toward this goal
    end_day: int | None = None

    def occurrences(self, after: int, until: int) -> list[int]:
        """Occurrence days d with after < d <= until."""
        out = []
        if self.recurrence == "none":
            if after < self.first_day <= until:
                out.append(self.first_day)
            return out
        if self.recurrence in ("weekly", "biweekly"):
            step = 7 if self.recurrence == "weekly" else 14
            d = self.first_day
            if d <= after:
                d += ((after - d) // step + 1) * step
            while d <= until and (self.end_day is None or d <= self.end_day):
                out.append(d)
                d += step
            return out
        if self.recurrence == "monthly":
            base = EPOCH + dt.timedelta(days=self.first_day)
            k = 0
            while True:
                y, m = divmod(base.month - 1 + k, 12)
                yy, mm = base.year + y, m + 1
                last = (dt.date(yy + (mm // 12), mm % 12 + 1, 1) - dt.timedelta(days=1)).day
                d = (dt.date(yy, mm, min(base.day, last)) - EPOCH).days
                if d > until or (self.end_day is not None and d > self.end_day):
                    return out
                if d > after:
                    out.append(d)
                k += 1
        raise ValueError(self.recurrence)

    def planned(self, after: int, until: int) -> int:
        return sum(self.amount * self.allocation_pct // 100 for _ in self.occurrences(after, until))


@dataclass
class Goal:
    target: int
    starting: int
    created_day: int
    deadline_day: int | None
    transactions: list[tuple[int, int]] = field(default_factory=list)  # (day, cents +/-)
    incomes: list[Income] = field(default_factory=list)

    def balance(self, day: int) -> int:
        return self.starting + sum(a for d, a in self.transactions if d <= day)


def savings_summary(g: Goal, today: int, window: int = 30) -> dict:
    bal = g.balance(today)
    remaining = max(0, g.target - bal)
    out: dict = {"balance": bal, "remaining": remaining,
                 "percent_x100": min(10000, (bal * 10000) // g.target) if g.target > 0 else 0,
                 "completed": bal >= g.target}
    # requirement from today (dynamic)
    if g.deadline_day is not None and remaining > 0:
        days_left = max(1, g.deadline_day - today)
        income = sum(i.planned(today, g.deadline_day) for i in g.incomes)
        need = max(0, remaining - income)
        out["days_left"] = days_left
        out["planned_income_until_deadline"] = income
        out["required_daily"] = ceil_div(need, days_left)
        out["required_weekly"] = ceil_div(need * 7, days_left) if days_left >= 7 else need
        # integer-only so Swift and Python agree exactly: month = 30.436875 days
        out["required_monthly"] = need if days_left <= 30 else ceil_div(need * 30_436_875, days_left * 1_000_000)
    # schedule (linear plan from creation to deadline)
    if g.deadline_day is not None and g.deadline_day > g.created_day:
        span = g.deadline_day - g.created_day
        elapsed = min(max(0, today - g.created_day), span)
        planned = g.starting + (g.target - g.starting) * elapsed // span
        ahead = bal - planned
        denom = g.target - g.starting
        out["planned_balance"] = planned
        out["ahead_cents"] = ahead
        # days = ahead / (denom/span); x10, half-up, integer floor division (Swift: floorDiv)
        out["ahead_days_x10"] = (2 * ahead * span * 10 + denom) // (2 * denom) if denom > 0 else 0
    # habit-based prediction
    start = max(g.created_day, today - window)
    observed_days = today - start
    if observed_days >= 7:
        delta = bal - g.balance(start)
        rate = delta / observed_days
        out["observed_daily_rate_cents"] = round_half_up(rate)
        if remaining == 0:
            out["predicted_completion"] = iso_of(today)
        else:
            out["predicted_completion"] = _simulate(g, today, bal, rate)
    return out


def _simulate(g: Goal, today: int, bal: int, rate: float, horizon: int = 3650) -> str | None:
    acc = float(bal)
    for k in range(1, horizon + 1):
        d = today + k
        acc += max(rate, 0.0)
        acc += sum(i.planned(d - 1, d) for i in g.incomes)
        if acc >= g.target:
            return iso_of(d)
    return None


def projection(g: Goal, today: int, days: int, rate: float) -> list[int]:
    acc, out = float(g.balance(today)), []
    for k in range(1, days + 1):
        d = today + k
        acc += max(rate, 0.0) + sum(i.planned(d - 1, d) for i in g.incomes)
        out.append(round_half_up(acc))
    return out


def milestones(g: Goal, pcts=(10, 25, 50, 75, 100)) -> dict[str, str | None]:
    events = sorted([(g.created_day, 0)] + g.transactions)
    reached = {}
    for p in pcts:
        threshold = ceil_div(g.target * p, 100)
        bal, hit = g.starting, None
        if bal >= threshold:
            hit = g.created_day
        else:
            for d, a in events:
                bal += a
                if bal >= threshold:
                    hit = d
                    break
        reached[str(p)] = iso_of(hit) if hit is not None else None
    return reached


def week_index(day: int) -> int:
    # ISO weeks start Monday; 1970-01-01 was a Thursday (weekday 3)
    return (day + 3) // 7


def saving_streak(transactions: list[tuple[int, int]], today: int) -> dict:
    """Weekly streak: a week counts if net deposits that week > 0. The current
    week never breaks the streak (it is still in progress)."""
    net: dict[int, int] = {}
    for d, a in transactions:
        if d <= today:
            net[week_index(d)] = net.get(week_index(d), 0) + a
    good = {w for w, v in net.items() if v > 0}
    cur_w = week_index(today)
    w = cur_w if cur_w in good else cur_w - 1
    current = 0
    while w in good:
        current += 1
        w -= 1
    longest, run, prev = 0, 0, None
    for wk in sorted(good):
        run = run + 1 if prev is not None and wk == prev + 1 else 1
        longest = max(longest, run)
        prev = wk
    return {"current_weeks": current, "longest_weeks": longest, "this_week_counted": cur_w in good}


# --------------------------------------------------------------------- recovery
def recovery_summary(start_ts: int, relapses: list[int], now_ts: int) -> dict:
    """start_ts: user-reported gambling-free start (unix s). relapses: unix s of
    reported gambling episodes; each restarts the gambling-free streak. Blocked
    attempts are NOT inputs here: a block is the system working, not a relapse."""
    marks = sorted([start_ts] + [r for r in relapses if start_ts <= r <= now_ts])
    streaks = [b - a for a, b in zip(marks, marks[1:] + [now_ts])]
    current = now_ts - marks[-1]
    return {"current_seconds": current,
            "current_days": current // 86400,
            "current_hours": (current % 86400) // 3600,
            "current_minutes": (current % 3600) // 60,
            "longest_seconds": max(streaks),
            "relapse_count": len(marks) - 1}


def protection_streak(verified_days: set[int], today: int) -> dict:
    """verified_days: UTC days with a valid server-signed health receipt showing
    all required layers verified. Today without a receipt yet does not break it."""
    d = today if today in verified_days else today - 1
    cur = 0
    while d in verified_days:
        cur += 1
        d -= 1
    longest, run, prev = 0, 0, None
    for x in sorted(verified_days):
        run = run + 1 if prev is not None and x == prev + 1 else 1
        longest, prev = max(longest, run), x
    return {"current_days": cur, "longest_days": longest}


def uptime(verified_days: set[int], session_days: list[int]) -> dict:
    """Share of locked days with verified protection, and the gaps."""
    sd = sorted(set(session_days))
    if not sd:
        return {"uptime_x100": 0, "gaps": []}
    ok = sum(1 for d in sd if d in verified_days)
    gaps, start = [], None
    for d in sd:
        if d not in verified_days and start is None:
            start = d
        if d in verified_days and start is not None:
            gaps.append([iso_of(start), iso_of(d - 1)]); start = None
    if start is not None:
        gaps.append([iso_of(start), iso_of(sd[-1])])
    return {"uptime_x100": ok * 10000 // len(sd), "gaps": gaps}


RECOVERY_MILESTONE_DAYS = [1, 3, 7, 14, 30, 60, 90, 180, 365, 730, 1095]


def money_estimate(weekly_spend_cents: int, gambling_free_seconds: int) -> int:
    """Clearly-labelled ESTIMATE: what the user said they used to spend per week."""
    return weekly_spend_cents * gambling_free_seconds // (7 * 86400)


# --------------------------------------------------------------------- backup
CROCKFORD = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
MAGIC = b"IGBK"
VERSION = 1


def recovery_code_from_bytes(raw16: bytes) -> str:
    """128-bit secret -> 26 Crockford base32 chars + 1 check char, grouped by 5/6."""
    n = int.from_bytes(raw16, "big")
    chars = []
    for _ in range(26):
        chars.append(CROCKFORD[n & 31]); n >>= 5
    body = "".join(reversed(chars))
    check = CROCKFORD[sum(CROCKFORD.index(c) * (i + 1) for i, c in enumerate(body)) % 32]
    s = body + check
    return "-".join(s[i:i + 5] for i in range(0, 25, 5)) + "-" + s[25:]


def parse_recovery_code(code: str) -> bytes:
    s = code.upper().replace("-", "").replace(" ", "")
    s = s.replace("O", "0").replace("I", "1").replace("L", "1")
    if len(s) != 27 or any(c not in CROCKFORD for c in s):
        raise ValueError("malformed recovery code")
    body, check = s[:26], s[26]
    if CROCKFORD[sum(CROCKFORD.index(c) * (i + 1) for i, c in enumerate(body)) % 32] != check:
        raise ValueError("recovery code checksum mismatch")
    n = 0
    for c in body:
        n = (n << 5) | CROCKFORD.index(c)
    if n >> 128:
        raise ValueError("recovery code out of range")
    return n.to_bytes(16, "big")


def _key(secret: bytes, salt: bytes) -> bytes:
    return HKDF(algorithm=hashes.SHA256(), length=32, salt=salt, info=b"ironguard-backup-v1").derive(secret)


def encrypt_backup(payload: dict, secret: bytes, salt: bytes | None = None, nonce: bytes | None = None) -> bytes:
    salt = salt or os.urandom(16)
    nonce = nonce or os.urandom(12)
    header = MAGIC + bytes([VERSION]) + salt + nonce
    plain = json.dumps(payload, sort_keys=True, separators=(",", ":")).encode()
    comp = zlib.compressobj(9, zlib.DEFLATED, -15)  # raw DEFLATE == Apple COMPRESSION_ZLIB
    body = comp.compress(plain) + comp.flush()
    return header + AESGCM(_key(secret, salt)).encrypt(nonce, body, header)


def decrypt_backup(blob: bytes, secret: bytes) -> dict:
    if blob[:4] != MAGIC or blob[4] != VERSION or len(blob) < 4 + 1 + 16 + 12 + 16:
        raise ValueError("not an IronGuard backup")
    header, salt, nonce = blob[:33], blob[5:21], blob[21:33]
    body = AESGCM(_key(secret, salt)).decrypt(nonce, blob[33:], header)
    return json.loads(zlib.decompress(body, -15))


def merge_lock_on_restore(local: dict | None, backup: dict | None, server: dict | None) -> dict | None:
    """Restoring may only make an active lock STRICTER. Any source can extend the
    end time or add layers; none can shorten, remove layers or end it early.
    ``server`` (signed, verified by caller) is authoritative for state when present."""
    cands = [s for s in (local, backup, server) if s]
    if not cands:
        return None
    if server and server.get("state") in ("ended_expired", "ended_recovery"):
        # the server confirms a legitimate end; local/backup cannot resurrect or extend an ended lock
        return dict(server)
    active = [s for s in cands if s.get("state") in ("active", "recovery_pending")]
    if not active:
        return max(cands, key=lambda s: s["ends_at"])
    out = dict(max(active, key=lambda s: s["ends_at"]))
    out["layers"] = sorted(set().union(*(set(s.get("layers", [])) for s in active)))
    out["ends_at"] = max(s["ends_at"] for s in active)
    return out


def verified_days_from_receipts(receipts: list[dict], server_pub, required_layers: set[str]) -> set[int]:
    """Only server-signed receipts count as verified protection; edited or
    unsigned entries are ignored (they can still appear as 'self-reported')."""
    days = set()
    for r in receipts:
        if "payload_json" in r:
            msg = r["payload_json"].encode()
        else:  # legacy shape used in unit tests
            msg = json.dumps(r["payload"], sort_keys=True, separators=(",", ":")).encode()
        try:
            server_pub.verify(base64.b64decode(r["sig_b64"]), msg)
        except Exception:
            continue
        payload = json.loads(msg)  # trust only the signed bytes, never the side copy
        layers = payload.get("layers", {})
        if all(layers.get(l) == "verified" for l in required_layers):
            days.add(payload["utc_day"])
    return days


def hmac_tag(key: bytes, data: bytes) -> str:
    return hmac.new(key, data, hashlib.sha256).hexdigest()

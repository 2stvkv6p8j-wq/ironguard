"""Lock-session commitment rules (pure functions, no I/O).

Commitment policy, as shown to the user before LOCK:
* The end time can be moved LATER, never earlier, through the app or API.
* Layers can be ADDED, never removed, while the session is active.
* Early release exists only as documented recovery:
    - ``cooldown``  : the user requests release; protection stays fully active for
                      a cooling-off delay chosen at lock time (24h-7d); the request
                      can be cancelled; after the delay the session ends.
    - ``guardian``  : a paired guardian who consented approves the request with
                      their own authenticated device. No PIN or shared secret.
* ``repair``      : a narrowly scoped, time-boxed pause of ONE network layer that is
                    breaking essential connectivity (e.g. DNS on a captive portal).
                    It never ends the session and auto-expires (max 60 min, 3/day).
"""
from __future__ import annotations

import secrets
from dataclasses import dataclass

HOUR = 3600.0
DAY = 24 * HOUR
MIN_DURATION = 1 * HOUR
MAX_DURATION = 366 * DAY
ALLOWED_LAYERS = {"url_filter", "dns", "screen_time_apps", "screen_time_web", "safari",
                  "install_restriction", "removal_restriction", "guardian", "financial_checklist"}
REPAIRABLE_LAYERS = {"dns", "url_filter"}
COOLDOWN_RANGE_H = (24, 168)
REPAIR_MAX_S = 60 * 60
REPAIR_MAX_PER_DAY = 3
CONSENT_TEXT_VERSIONS = {"2026-12-commitment-v1"}


class PolicyError(Exception):
    def __init__(self, code: str, status: int = 409):
        super().__init__(code)
        self.code = code
        self.status = status


@dataclass
class Clock:
    now: float


def validate_create(body: dict, now: float, has_guardian: bool) -> dict:
    try:
        ends_at = float(body["ends_at"])
        layers = sorted(set(body["layers"]))
        commitment = body["commitment"]
        consent = body["consent"]
        policy_version = str(body["policy_version"])
        config_hash = str(body["config_hash"])
        tz = str(body.get("timezone", "UTC"))[:64]
    except (KeyError, TypeError, ValueError):
        raise PolicyError("invalid_body", 400) from None
    if not (MIN_DURATION <= ends_at - now <= MAX_DURATION):
        raise PolicyError("duration_out_of_range", 400)
    if not layers or not set(layers) <= ALLOWED_LAYERS:
        raise PolicyError("invalid_layers", 400)
    kind = commitment.get("kind") if isinstance(commitment, dict) else None
    if kind == "cooldown":
        hours = commitment.get("cooldown_hours")
        if not isinstance(hours, int) or not COOLDOWN_RANGE_H[0] <= hours <= COOLDOWN_RANGE_H[1]:
            raise PolicyError("invalid_cooldown", 400)
        commitment = {"kind": "cooldown", "cooldown_hours": hours}
    elif kind == "guardian":
        if not has_guardian:
            raise PolicyError("guardian_not_paired", 400)
        commitment = {"kind": "guardian"}
    else:
        raise PolicyError("invalid_commitment", 400)
    if not isinstance(consent, dict) or consent.get("text_version") not in CONSENT_TEXT_VERSIONS \
            or consent.get("accepted") is not True:
        raise PolicyError("consent_required", 400)
    if len(config_hash) != 64 or any(c not in "0123456789abcdef" for c in config_hash):
        raise PolicyError("invalid_config_hash", 400)
    return {
        "id": "ses_" + secrets.token_urlsafe(16),
        "state": "active",
        "starts_at": now,
        "ends_at": ends_at,
        "timezone": tz,
        "layers": layers,
        "commitment": commitment,
        "consent": {"text_version": consent["text_version"], "accepted_at": now},
        "policy_version": policy_version,
        "config_hash": config_hash,
        "recovery": None,
        "repairs": [],
        "history": [{"at": now, "event": "created"}],
    }


def effective_state(doc: dict, now: float) -> str:
    """Server-side reconciliation: expiry and matured cooldowns resolve lazily."""
    if doc["state"] in ("ended_expired", "ended_recovery", "ended_deleted"):
        return doc["state"]
    if now >= doc["ends_at"]:
        return "ended_expired"
    rec = doc.get("recovery")
    if rec and rec.get("status") == "approved" and now >= rec["effective_at"]:
        return "ended_recovery"
    return "recovery_pending" if rec and rec.get("status") in ("pending", "approved") else "active"


def reconcile(doc: dict, now: float) -> dict:
    st = effective_state(doc, now)
    if st != doc["state"]:
        doc["state"] = st
        doc["history"].append({"at": now, "event": st})
    return doc


def _require_active(doc: dict) -> None:
    if doc["state"] not in ("active", "recovery_pending"):
        raise PolicyError("session_not_active")


def extend(doc: dict, new_ends_at: float, now: float) -> dict:
    _require_active(doc)
    if new_ends_at <= doc["ends_at"]:
        raise PolicyError("commitment_forbids_shortening")
    if new_ends_at - now > MAX_DURATION:
        raise PolicyError("duration_out_of_range", 400)
    doc["history"].append({"at": now, "event": "extended", "from": doc["ends_at"], "to": new_ends_at})
    doc["ends_at"] = new_ends_at
    return doc


def add_layers(doc: dict, layers: list[str], now: float) -> dict:
    _require_active(doc)
    new = set(layers)
    if not new <= ALLOWED_LAYERS:
        raise PolicyError("invalid_layers", 400)
    if not set(doc["layers"]) <= new:
        raise PolicyError("commitment_forbids_weakening")
    doc["layers"] = sorted(new)
    doc["history"].append({"at": now, "event": "layers_changed", "layers": doc["layers"]})
    return doc


def request_recovery(doc: dict, reason: str, now: float) -> dict:
    _require_active(doc)
    if reason not in ("personal", "essential_access", "configuration_fault", "guardian_requested"):
        raise PolicyError("invalid_reason", 400)
    if doc.get("recovery") and doc["recovery"]["status"] in ("pending", "approved"):
        raise PolicyError("recovery_already_pending")
    rec = {"requested_at": now, "reason": reason, "status": "pending"}
    if doc["commitment"]["kind"] == "cooldown":
        rec["status"] = "approved"
        rec["effective_at"] = now + doc["commitment"]["cooldown_hours"] * HOUR
    doc["recovery"] = rec
    doc["state"] = "recovery_pending"
    doc["history"].append({"at": now, "event": "recovery_requested", "reason": reason})
    return doc


def cancel_recovery(doc: dict, now: float) -> dict:
    rec = doc.get("recovery")
    if not rec or rec["status"] not in ("pending", "approved") or doc["state"] != "recovery_pending":
        raise PolicyError("no_pending_recovery")
    rec["status"] = "cancelled"
    rec["cancelled_at"] = now
    doc["state"] = "active"
    doc["history"].append({"at": now, "event": "recovery_cancelled"})
    return doc


def guardian_decide(doc: dict, approve: bool, guardian_id: str, now: float) -> dict:
    rec = doc.get("recovery")
    if doc["commitment"]["kind"] != "guardian" or not rec or rec["status"] != "pending":
        raise PolicyError("no_guardian_decision_pending")
    rec["status"] = "approved" if approve else "declined"
    rec["decided_by"] = guardian_id
    rec["decided_at"] = now
    if approve:
        rec["effective_at"] = now
    else:
        doc["state"] = "active"
    doc["history"].append({"at": now, "event": "guardian_" + rec["status"]})
    return doc


def start_repair(doc: dict, layer: str, minutes: int, now: float) -> dict:
    _require_active(doc)
    if layer not in REPAIRABLE_LAYERS or layer not in doc["layers"]:
        raise PolicyError("layer_not_repairable", 400)
    if not 1 <= minutes <= REPAIR_MAX_S // 60:
        raise PolicyError("invalid_repair_duration", 400)
    recent = [r for r in doc["repairs"] if now - r["started_at"] < DAY]
    if len(recent) >= REPAIR_MAX_PER_DAY:
        raise PolicyError("repair_limit_reached", 429)
    if any(r["ends_at"] > now for r in doc["repairs"]):
        raise PolicyError("repair_already_active")
    r = {"layer": layer, "started_at": now, "ends_at": now + minutes * 60}
    doc["repairs"].append(r)
    doc["history"].append({"at": now, "event": "repair_started", "layer": layer, "minutes": minutes})
    return doc

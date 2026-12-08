"""Generate cross-language fixtures in tests/fixtures/ from the reference engines.
Run: python tests/reference/make_vectors.py   (deterministic output)"""
from __future__ import annotations

import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
import igref as R  # noqa: E402

OUT = Path(__file__).resolve().parents[1] / "fixtures"


def goal_json(g: R.Goal) -> dict:
    return {"target": g.target, "starting": g.starting, "created": R.iso_of(g.created_day),
            "deadline": R.iso_of(g.deadline_day) if g.deadline_day is not None else None,
            "transactions": [[R.iso_of(d), a] for d, a in g.transactions],
            "incomes": [{"amount": i.amount, "first": R.iso_of(i.first_day), "recurrence": i.recurrence,
                         "allocation_pct": i.allocation_pct, "end": R.iso_of(i.end_day) if i.end_day else None}
                        for i in g.incomes]}


def savings_cases():
    d = R.day_of
    cases = []
    # 1 simple on-schedule goal
    g = R.Goal(100_000, 0, d("2026-01-01"), d("2026-12-31"),
               [(d("2026-01-15"), 10_000), (d("2026-02-15"), 10_000), (d("2026-03-15"), 8_000)])
    cases.append(("steady_saver", g, "2026-04-01"))
    # 2 behind schedule with a withdrawal
    g = R.Goal(50_000, 5_000, d("2026-06-01"), d("2026-09-01"),
               [(d("2026-06-10"), 4_000), (d("2026-06-20"), -3_000), (d("2026-07-01"), 2_000)])
    cases.append(("behind_with_withdrawal", g, "2026-07-15"))
    # 3 monthly salary allocation reduces required rate
    g = R.Goal(300_000, 20_000, d("2026-01-01"), d("2027-01-01"), [(d("2026-01-31"), 15_000)],
               [R.Income(250_000, d("2026-01-25"), "monthly", 10)])
    cases.append(("salary_allocation", g, "2026-02-10"))
    # 4 month-end income clamps (Jan 31 -> Feb 28)
    g = R.Goal(80_000, 0, d("2026-01-01"), d("2026-06-30"), [],
               [R.Income(40_000, d("2026-01-31"), "monthly", 25), R.Income(10_000, d("2026-03-03"), "none", 100),
                R.Income(5_000, d("2026-01-02"), "biweekly", 50, d("2026-04-01"))])
    cases.append(("income_mix_month_end", g, "2026-02-01"))
    # 5 completed goal
    g = R.Goal(20_000, 0, d("2026-01-01"), d("2026-03-01"), [(d("2026-01-05"), 12_000), (d("2026-02-01"), 9_000)])
    cases.append(("completed", g, "2026-02-10"))
    # 6 no deadline, prediction only
    g = R.Goal(150_000, 10_000, d("2026-03-01"), None,
               [(d("2026-03-05"), 2_500), (d("2026-03-12"), 2_500), (d("2026-03-19"), 2_500), (d("2026-03-26"), 2_500)])
    cases.append(("no_deadline_prediction", g, "2026-03-31"))
    # 7 deadline passed, still short
    g = R.Goal(10_000, 0, d("2026-01-01"), d("2026-02-01"), [(d("2026-01-10"), 3_000)])
    cases.append(("deadline_passed", g, "2026-02-20"))
    # 8 too little history for prediction (< 7 days)
    g = R.Goal(10_000, 0, d("2026-05-01"), d("2026-08-01"), [(d("2026-05-02"), 1_000)])
    cases.append(("young_goal", g, "2026-05-04"))
    out = []
    for name, g, today in cases:
        t = R.day_of(today)
        s = R.savings_summary(g, t)
        rate = s.get("observed_daily_rate_cents", 0)
        out.append({"name": name, "goal": goal_json(g), "today": today, "expected": s,
                    "milestones": R.milestones(g),
                    "streak": R.saving_streak(g.transactions, t),
                    "projection_30": R.projection(g, t, 30, float(rate)) if "observed_daily_rate_cents" in s else None})
    return out


def recovery_cases():
    T = 1_767_225_600  # 2026-01-01T00:00:00Z
    return [
        {"name": "fresh", "start": T, "relapses": [], "now": T + 3 * 86400 + 5 * 3600 + 7 * 60,
         "expected": R.recovery_summary(T, [], T + 3 * 86400 + 5 * 3600 + 7 * 60)},
        {"name": "relapse_resets_current_not_longest", "start": T, "relapses": [T + 40 * 86400],
         "now": T + 50 * 86400, "expected": R.recovery_summary(T, [T + 40 * 86400], T + 50 * 86400)},
        {"name": "relapse_before_start_ignored", "start": T, "relapses": [T - 86400], "now": T + 86400,
         "expected": R.recovery_summary(T, [T - 86400], T + 86400)},
    ]


def protection_cases():
    base = R.day_of("2026-03-01")
    verified = {base + i for i in range(10)} - {base + 4}
    session = [base + i for i in range(12)]
    return [{"verified": sorted(R.iso_of(d) for d in verified), "session_days": [R.iso_of(d) for d in session],
             "today": R.iso_of(base + 10),
             "streak": R.protection_streak(verified, base + 10), "uptime": R.uptime(verified, session)}]


def backup_cases():
    secret = bytes(range(16))
    code = R.recovery_code_from_bytes(secret)
    payload = {"schema": "ironguard.backup/1", "goals": [{"id": "g1", "name": "Rīga → Lisbon ✈", "target": 120000}],
               "recovery": {"start": 1767225600}}
    blob = R.encrypt_backup(payload, secret, salt=b"S" * 16, nonce=b"N" * 12)
    import base64
    return {"secret_hex": secret.hex(), "recovery_code": code, "payload": payload,
            "blob_b64": base64.b64encode(blob).decode()}


IOS_FIX = Path(__file__).resolve().parents[2] / "ios" / "Packages" / "IronGuardKit" / "Tests" / "IronGuardKitTests" / "Fixtures"


def main():
    files = {
        "savings_vectors.json": json.dumps(savings_cases(), indent=1, ensure_ascii=False),
        "recovery_vectors.json": json.dumps({"recovery": recovery_cases(), "protection": protection_cases(),
                                             "milestone_days": R.RECOVERY_MILESTONE_DAYS}, indent=1),
        "backup_vectors.json": json.dumps(backup_cases(), indent=1, ensure_ascii=False),
    }
    for out in (OUT, IOS_FIX):
        if sys.platform == "win32":  # allow paths beyond MAX_PATH
            out = Path("\\\\?\\" + str(out.resolve()))
        out.mkdir(parents=True, exist_ok=True)
        for name, text in files.items():
            (out / name).write_text(text, "utf-8")
    print("fixtures written to", OUT, "and", IOS_FIX)


if __name__ == "__main__":
    main()

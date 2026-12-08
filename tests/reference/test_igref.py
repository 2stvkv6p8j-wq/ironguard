"""Hand-checked expectations for the reference engines (independent of the fixtures)."""
import base64
import json
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
import igref as R  # noqa: E402
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey  # noqa: E402

d = R.day_of


class SavingsMath(unittest.TestCase):
    def test_required_rates_round_up(self):
        g = R.Goal(10_000, 0, d("2026-01-01"), d("2026-01-31"))
        s = R.savings_summary(g, d("2026-01-01"))
        self.assertEqual(s["days_left"], 30)
        self.assertEqual(s["required_daily"], 334)       # 10000/30 = 333.33 -> 334
        self.assertEqual(s["required_weekly"], 2334)     # 70000/30 = 2333.3 -> 2334
        self.assertEqual(s["required_monthly"], 10_000)  # under a month: all of it

    def test_dynamic_recalculation_after_deposit_and_deadline_change(self):
        g = R.Goal(10_000, 0, d("2026-01-01"), d("2026-01-31"))
        before = R.savings_summary(g, d("2026-01-11"))["required_daily"]
        g.transactions.append((d("2026-01-11"), 4_000))
        after = R.savings_summary(g, d("2026-01-11"))["required_daily"]
        self.assertEqual((before, after), (500, 300))
        g.deadline_day = d("2026-02-10")
        self.assertEqual(R.savings_summary(g, d("2026-01-11"))["required_daily"], 200)

    def test_ahead_behind_in_cents_and_days(self):
        g = R.Goal(36_500, 0, d("2026-01-01"), d("2027-01-01"), [(d("2026-01-05"), 2_000)])
        s = R.savings_summary(g, d("2026-01-11"))   # plan: 100/day -> 1000 planned
        self.assertEqual(s["planned_balance"], 1_000)
        self.assertEqual(s["ahead_cents"], 1_000)
        self.assertEqual(s["ahead_days_x10"], 100)   # 10.0 days ahead
        g.transactions.append((d("2026-01-12"), -2_000))
        s = R.savings_summary(g, d("2026-01-21"))
        self.assertEqual(s["ahead_cents"], -2_000)
        self.assertEqual(s["ahead_days_x10"], -200)

    def test_income_reduces_requirement_and_counts_only_future(self):
        inc = R.Income(100_000, d("2026-01-25"), "monthly", 10)  # 100 EUR saved per month
        self.assertEqual(inc.occurrences(d("2026-01-25"), d("2026-04-30")), [d("2026-02-25"), d("2026-03-25"), d("2026-04-25")])
        g = R.Goal(50_000, 0, d("2026-01-01"), d("2026-04-30"), incomes=[inc])
        s = R.savings_summary(g, d("2026-01-30"))
        self.assertEqual(s["planned_income_until_deadline"], 30_000)
        self.assertEqual(s["required_daily"], R.ceil_div(20_000, 90))

    def test_month_end_clamping(self):
        inc = R.Income(1, d("2026-01-31"), "monthly", 100)
        self.assertEqual([R.iso_of(x) for x in inc.occurrences(d("2026-01-30"), d("2026-04-30"))],
                         ["2026-01-31", "2026-02-28", "2026-03-31", "2026-04-30"])

    def test_prediction_and_no_progress(self):
        g = R.Goal(10_000, 0, d("2026-01-01"), None, [(d("2026-01-01") + i, 100) for i in range(1, 11)])
        s = R.savings_summary(g, d("2026-01-11"))
        self.assertEqual(s["observed_daily_rate_cents"], 100)
        self.assertEqual(s["predicted_completion"], "2026-04-11")  # 9000 left / 100 per day = Jan 11 + 90 days
        flat = R.Goal(10_000, 0, d("2026-01-01"), None)
        self.assertIsNone(R.savings_summary(flat, d("2026-01-20"))["predicted_completion"])

    def test_milestones_and_weekly_streak(self):
        g = R.Goal(1_000, 0, d("2026-01-05"), None, [(d("2026-01-06"), 300), (d("2026-01-14"), 300), (d("2026-01-20"), -100), (d("2026-01-21"), 600)])
        m = R.milestones(g)
        self.assertEqual((m["25"], m["50"], m["100"]), ("2026-01-06", "2026-01-14", "2026-01-21"))
        st = R.saving_streak(g.transactions, d("2026-01-22"))
        self.assertEqual(st, {"current_weeks": 3, "longest_weeks": 3, "this_week_counted": True})
        # a missed week breaks it; the in-progress week does not
        st = R.saving_streak([(d("2026-01-06"), 100), (d("2026-01-20"), 100)], d("2026-01-27"))
        self.assertEqual((st["current_weeks"], st["longest_weeks"]), (1, 1))


class RecoveryMath(unittest.TestCase):
    def test_streaks_independent_of_blocks(self):
        T = 1_767_225_600
        s = R.recovery_summary(T, [T + 10 * 86400], T + 12 * 86400 + 3600)
        self.assertEqual((s["current_days"], s["current_hours"], s["longest_seconds"], s["relapse_count"]),
                         (2, 1, 10 * 86400, 1))

    def test_protection_streak_and_uptime(self):
        days = {10, 11, 12, 14, 15}
        self.assertEqual(R.protection_streak(days, 16), {"current_days": 2, "longest_days": 3})
        self.assertEqual(R.protection_streak(days, 15)["current_days"], 2)
        u = R.uptime(days, list(range(10, 17)))
        self.assertEqual(u["uptime_x100"], 5 * 10000 // 7)
        self.assertEqual(u["gaps"], [[R.iso_of(13), R.iso_of(13)], [R.iso_of(16), R.iso_of(16)]])

    def test_money_estimate(self):
        self.assertEqual(R.money_estimate(7_000, 14 * 86400), 14_000)


class BackupCrypto(unittest.TestCase):
    def test_code_roundtrip_and_typos(self):
        secret = bytes.fromhex("00112233445566778899aabbccddeeff")
        code = R.recovery_code_from_bytes(secret)
        self.assertEqual(len(code.replace("-", "")), 27)
        self.assertEqual(R.parse_recovery_code(code.lower()), secret)
        self.assertEqual(R.parse_recovery_code(code.replace("0", "O")), secret)  # human-friendly
        bad = code[:-1] + ("0" if code[-1] != "0" else "1")
        with self.assertRaises(ValueError):
            R.parse_recovery_code(bad)

    def test_encrypt_decrypt_and_tamper(self):
        secret = b"k" * 16
        blob = R.encrypt_backup({"a": 1, "name": "Ūdens"}, secret)
        self.assertEqual(R.decrypt_backup(blob, secret), {"a": 1, "name": "Ūdens"})
        with self.assertRaises(Exception):
            R.decrypt_backup(blob, b"x" * 16)
        tampered = bytearray(blob); tampered[40] ^= 1
        with self.assertRaises(Exception):
            R.decrypt_backup(bytes(tampered), secret)
        hdr = bytearray(blob); hdr[6] ^= 1  # salt is authenticated as AAD
        with self.assertRaises(Exception):
            R.decrypt_backup(bytes(hdr), secret)

    def test_restore_can_only_strengthen_lock(self):
        local = {"state": "active", "ends_at": 1000, "layers": ["dns"]}
        backup = {"state": "active", "ends_at": 500, "layers": ["dns", "url_filter"]}
        m = R.merge_lock_on_restore(local, backup, None)
        self.assertEqual((m["ends_at"], m["layers"]), (1000, ["dns", "url_filter"]))
        # a backup that claims an earlier end or "ended" cannot shorten an active lock
        m = R.merge_lock_on_restore(local, {"state": "ended_recovery", "ends_at": 10, "layers": []}, None)
        self.assertEqual(m["ends_at"], 1000)
        # after reinstall (no local state) the backup restores the original deadline
        self.assertEqual(R.merge_lock_on_restore(None, backup, None)["ends_at"], 500)
        # the server's legitimate end wins
        self.assertEqual(R.merge_lock_on_restore(local, backup, {"state": "ended_expired", "ends_at": 900})["state"], "ended_expired")

    def test_only_signed_receipts_count_as_verified(self):
        k = Ed25519PrivateKey.generate()

        def receipt(day, layers):
            p = {"utc_day": day, "layers": layers}
            sig = k.sign(json.dumps(p, sort_keys=True, separators=(",", ":")).encode())
            return {"payload": p, "sig_b64": base64.b64encode(sig).decode()}

        good = receipt(5, {"dns": "verified", "url_filter": "verified"})
        partial = receipt(6, {"dns": "verified", "url_filter": "failed"})
        forged = dict(receipt(7, {"dns": "verified", "url_filter": "verified"}))
        forged["payload"] = {"utc_day": 8, "layers": {"dns": "verified", "url_filter": "verified"}}
        days = R.verified_days_from_receipts([good, partial, forged], k.public_key(), {"dns", "url_filter"})
        self.assertEqual(days, {5})


class FixturesUpToDate(unittest.TestCase):
    def test_fixtures_match_reference(self):
        import make_vectors as M
        fx = Path(__file__).resolve().parents[1] / "fixtures"
        self.assertEqual(json.loads((fx / "savings_vectors.json").read_text("utf-8")),
                         json.loads(json.dumps(M.savings_cases(), ensure_ascii=False)))
        b = json.loads((fx / "backup_vectors.json").read_text("utf-8"))
        self.assertEqual(R.decrypt_backup(base64.b64decode(b["blob_b64"]), bytes.fromhex(b["secret_hex"])), b["payload"])
        self.assertEqual(R.parse_recovery_code(b["recovery_code"]).hex(), b["secret_hex"])


if __name__ == "__main__":
    unittest.main()

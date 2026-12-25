"""Durable budget controls; fake plans only, no transport or credentials."""
import copy
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sqlite3
import sys
import tempfile
import threading
import unittest

QA = Path(__file__).resolve().parents[1] / "scripts/qa"
sys.path.insert(0, str(QA))
from campaign_budget import BudgetError, Ledger, canonical, cost


def sample_plan():
    def lane(id_, provider):
        return {"id": id_, "provider": provider,
                "protocol": "openai_chat" if provider == "openai" else "ollama_chat",
                "base_url": "https://api.openai.com/v1" if provider == "openai" else "https://ollama.com/api",
                "model": "fixture-model" if provider == "openai" else "fixture:latest",
                "context_tokens_bound": 1000, "max_completion_tokens": 100,
                "input_usd_micros_per_million": 1000000, "output_usd_micros_per_million": 2000000,
                "max_posts": 10, "budget_usd_micros": 100000,
                "use_max_completion_tokens": True, "service_tier": "default" if provider == "openai" else None,
                "reasoning_effort": None}
    return {"protocol": "nimagent-live-campaign/1", "campaign_id": "fixture-campaign", "version": "fixture-v1",
            "sdk_sha": "a" * 40, "harness_sha": "b" * 40,
            "budget_usd_micros": 100000, "max_posts": 20,
            "provider_budgets_usd_micros": {"openai": 100000, "ollama": 100000},
            "lanes": [lane("oa", "openai"), lane("ol", "ollama")],
            "jobs": [{"id": ident, "lane_id": lane_id, "case_id": "fixture", "architecture": "react",
                      "repetition": 1, "max_posts": 4}
                     for ident, lane_id in (("oa-one", "oa"), ("oa-two", "oa"), ("ol-one", "ol"))]}


@unittest.skipUnless(os.name == "posix", "The private campaign ledger requires POSIX")
class BudgetTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="nimagent-budget-test-")
        self.addCleanup(self.temporary.cleanup)
        self.path = Path(self.temporary.name) / "budget.sqlite"
        self.plan = sample_plan()
        self.authorization = "c" * 64

    def ledger(self, plan=None):
        return Ledger(self.path, plan or self.plan, self.authorization)

    def test_advisory_read_does_not_contend_for_reserved_writer_lock(self):
        ledger = self.ledger()
        ledger.reserve("oa-one", 1, "d" * 64)
        # BEGIN IMMEDIATE reserves the sole writer but permits consistent
        # readers. The old advisory path competed for that writer lock.
        db = sqlite3.connect(self.path, timeout=1)
        try:
            db.execute("BEGIN IMMEDIATE")
            self.assertTrue(ledger.admission("oa-two")["allowed"])
            self.assertEqual(len(ledger.attempts()), 1)
            self.assertEqual(len(ledger.job_attempts("oa-one")), 1)
        finally:
            db.rollback()
            db.close()
        self.assertEqual(ledger.reserve("oa-two", 1, "e" * 64)["ordinal"], 1)

    def test_rounding_and_plan_input_are_preserved(self):
        ledger = self.ledger()
        hold = cost(self.plan["lanes"][0], 1000, 100)
        self.assertEqual(hold, 1200)
        self.plan["budget_usd_micros"] = 0
        row = ledger.reserve("oa-one", 1, "d" * 64)
        self.assertEqual(row["reserved_usd_micros"], hold)
        self.assertEqual(self.path.stat().st_mode & 0o777, 0o600)

    def test_unknown_reservation_survives_real_process_exit(self):
        program = "from campaign_budget import Ledger; import json,os,sys; p=json.load(sys.stdin); Ledger(sys.argv[1],p,'c'*64).reserve('oa-one',1,'d'*64); os._exit(23)"
        run = subprocess.run([sys.executable, "-c", program, str(self.path)], input=json.dumps(self.plan),
                             text=True, env={"PYTHONPATH": str(QA), "PYTHONDONTWRITEBYTECODE": "1"}, timeout=10)
        self.assertEqual(run.returncode, 23)
        ledger = self.ledger()
        self.assertEqual(ledger.summary()["accounted_usd_micros"], 1200)
        with self.assertRaisesRegex(BudgetError, "already_reserved"):
            ledger.reserve("oa-one", 1, "d" * 64)
        ledger.close_job("oa-one")
        self.assertEqual(ledger.attempts()[0]["status"], "unknown")
        self.assertFalse(ledger.summary()["cleanup_allowed"])
        self.assertFalse(ledger.admission("oa-one")["allowed"])
        with self.assertRaisesRegex(BudgetError, "unknown_attempt"):
            ledger.reserve("oa-one", 2, "e" * 64)

    def test_usage_settlement_is_exact_and_idempotent(self):
        ledger = self.ledger()
        reserved = ledger.reserve("oa-one", 1, "d" * 64)
        args = dict(http_status=200, usage={"prompt_tokens": 10, "completion_tokens": 4, "total_tokens": 14}, response_id="fixture-response-1")
        result = ledger.finish(reserved["attempt_id"], **args)
        self.assertEqual(result["charged_usd_micros"], 18)
        self.assertEqual(ledger.finish(reserved["attempt_id"], **args), result)
        with self.assertRaisesRegex(BudgetError, "conflicting"):
            ledger.finish(reserved["attempt_id"], http_status=200, usage={"prompt_tokens": 11, "completion_tokens": 4, "total_tokens": 15})
        self.assertTrue(ledger.summary()["cleanup_allowed"])

    def test_invalid_or_missing_usage_keeps_full_reservation(self):
        for usage in (None, {}, {"prompt_tokens": True, "completion_tokens": 1, "total_tokens": 2},
                      {"prompt_tokens": 10, "completion_tokens": 2, "total_tokens": 99},
                      {"prompt_tokens": 1001, "completion_tokens": 2, "total_tokens": 1003}):
            with self.subTest(usage=usage), tempfile.TemporaryDirectory() as root:
                ledger = Ledger(Path(root)/"budget", self.plan, self.authorization)
                reservation = ledger.reserve("oa-one", 1, "d"*64)
                result = ledger.finish(reservation["attempt_id"], http_status=200, usage=usage)
                self.assertEqual(result["status"], "unknown")
                self.assertEqual(result["accounted_usd_micros"], 1200)
                self.assertFalse(result["usage_reported"])

    def test_cache_estimate_is_separate_from_conservative_accounting(self):
        self.plan["lanes"][0]["cached_input_usd_micros_per_million"] = 250000
        ledger = self.ledger()
        reservation = ledger.reserve("oa-one", 1, "d" * 64)
        usage = {"prompt_tokens": 10, "completion_tokens": 4, "total_tokens": 14,
                 "prompt_tokens_details": {"cached_tokens": 8},
                 "completion_tokens_details": {"reasoning_tokens": 3}}
        outcome = dict(http_status=200, usage=usage, response_id="cache-fixture")
        row = ledger.finish(reservation["attempt_id"], **outcome)
        self.assertEqual(row["cached_prompt_tokens"], 8)
        self.assertEqual(row["reasoning_tokens"], 3)
        self.assertEqual(row["estimated_usd_micros"], 12)
        self.assertEqual(row["charged_usd_micros"], 18)
        self.assertEqual(row["accounted_usd_micros"], 18)
        self.assertEqual(ledger.summary()["remaining_usd_micros"], 100000 - 18)
        self.assertEqual(ledger.finish(reservation["attempt_id"], **outcome), row)

    def test_optional_usage_absence_null_zero_and_missing_price_are_distinct(self):
        cases = [({}, None), ({"prompt_tokens_details": None, "completion_tokens_details": None}, None),
                 ({"prompt_tokens_details": {"cached_tokens": None},
                   "completion_tokens_details": {"reasoning_tokens": None}}, None),
                 ({"prompt_tokens_details": {"cached_tokens": 0},
                   "completion_tokens_details": {"reasoning_tokens": 0}}, 0)]
        for details, count in cases:
            for priced in (False, True):
                with self.subTest(details=details, priced=priced), tempfile.TemporaryDirectory() as root:
                    plan = sample_plan()
                    if priced:
                        plan["lanes"][0]["cached_input_usd_micros_per_million"] = 250000
                    ledger = Ledger(Path(root)/"budget", plan, self.authorization)
                    reserved = ledger.reserve("oa-one", 1, "d" * 64)
                    usage = dict(prompt_tokens=10, completion_tokens=4, total_tokens=14, **details)
                    row = ledger.finish(reserved["attempt_id"], http_status=200, usage=usage)
                    self.assertEqual(row["status"], "settled")
                    self.assertEqual(row["cached_prompt_tokens"], count)
                    self.assertEqual(row["reasoning_tokens"], count)
                    self.assertEqual(row["estimated_usd_micros"], 18 if priced and count == 0 else None)

    def test_invalid_optional_token_counters_keep_the_original_hold(self):
        invalid_details = [
            {"prompt_tokens_details": {"cached_tokens": value}} for value in (True, -1, 11, 0.5, "8")]
        invalid_details += [{"completion_tokens_details": {"reasoning_tokens": value}}
                            for value in (True, -1, 5, 0.5, "3")]
        invalid_details += [{"prompt_tokens_details": []}, {"completion_tokens_details": "private"}]
        for details in invalid_details:
            with self.subTest(details=details), tempfile.TemporaryDirectory() as root:
                ledger = Ledger(Path(root)/"budget", self.plan, self.authorization)
                reserved = ledger.reserve("oa-one", 1, "d" * 64)
                usage = dict(prompt_tokens=10, completion_tokens=4, total_tokens=14, **details)
                row = ledger.finish(reserved["attempt_id"], http_status=200, usage=usage)
                self.assertEqual(row["status"], "unknown")
                self.assertEqual(row["accounted_usd_micros"], 1200)
                self.assertIsNone(row["cached_prompt_tokens"])
                self.assertIsNone(row["reasoning_tokens"])
                self.assertIsNone(row["estimated_usd_micros"])

    def test_cache_price_and_tool_reasoning_are_explicit_validated_profiles(self):
        changes = [lambda lane: lane.update(cached_input_usd_micros_per_million=True),
                   lambda lane: lane.update(cached_input_usd_micros_per_million=-1),
                   lambda lane: lane.update(cached_input_usd_micros_per_million=1000001),
                   lambda lane: lane.update(openai_tool_reasoning_effort="unexpected")]
        for change in changes:
            plan = sample_plan()
            change(plan["lanes"][0])
            with self.subTest(plan=plan), self.assertRaises(BudgetError):
                self.ledger(plan)
        self.plan["lanes"][1]["openai_tool_reasoning_effort"] = "none"
        with self.assertRaisesRegex(BudgetError, "invalid_tool_reasoning_profile"):
            self.ledger()

    def test_global_lane_job_and_request_caps_refuse_before_reservation(self):
        changes = [lambda p: p.update(budget_usd_micros=1199), lambda p: p.update(max_posts=0),
                   lambda p: p["lanes"][0].update(budget_usd_micros=1199),
                   lambda p: p["lanes"][0].update(max_posts=0), lambda p: p["jobs"][0].update(max_posts=0)]
        for change in changes:
            with tempfile.TemporaryDirectory() as root:
                plan = sample_plan()
                change(plan)
                ledger = Ledger(Path(root)/"budget", plan, self.authorization)
                self.assertFalse(ledger.admission("oa-one")["allowed"])
                with self.assertRaises(BudgetError):
                    ledger.reserve("oa-one", 1, "d"*64)
                self.assertEqual(ledger.attempts(), [])

    def test_provider_pool_is_shared_by_distinct_models_and_rounds(self):
        other = dict(self.plan["lanes"][0], id="oa-other", model="fixture-other")
        self.plan["lanes"].append(other)
        self.plan["jobs"][1]["lane_id"] = "oa-other"
        self.plan["provider_budgets_usd_micros"]["openai"] = 1200
        ledger = self.ledger()
        first = ledger.reserve("oa-one", 1, "d"*64)
        ledger.finish(first["attempt_id"], reason="transport_unknown")
        self.assertFalse(ledger.admission("oa-two")["allowed"])
        with self.assertRaisesRegex(BudgetError, "cost_limit"):
            ledger.reserve("oa-two", 1, "e"*64)
        self.assertTrue(ledger.admission("ol-one")["allowed"])
        provider = next(row for row in ledger.summary()["providers"] if row["provider"] == "openai")
        self.assertEqual(provider["accounted_usd_micros"], 1200)

    def test_credentials_rejection_blocks_all_provider_lanes_only(self):
        other = dict(self.plan["lanes"][0], id="oa-other", model="fixture-other")
        self.plan["lanes"].append(other)
        self.plan["jobs"][1]["lane_id"] = "oa-other"
        ledger = self.ledger()
        first = ledger.reserve("oa-one", 1, "d"*64)
        ledger.finish(first["attempt_id"], http_status=401, reason="http_error")
        with self.assertRaisesRegex(BudgetError, "provider_credentials"):
            ledger.reserve("oa-two", 1, "e"*64)
        self.assertEqual(ledger.admission("oa-two")["reason"], "provider_credentials_rejected")
        self.assertTrue(ledger.admission("ol-one")["allowed"])
        self.assertFalse(ledger.summary()["cleanup_allowed"])

    def test_configuration_rejection_stops_only_its_lane_and_never_refunds(self):
        self.plan["lanes"].append(dict(self.plan["lanes"][0], id="oa-other", model="fixture-other"))
        self.plan["jobs"].append(dict(self.plan["jobs"][0], id="oa-other-job", lane_id="oa-other"))
        for status in (400, 404, 422):
            with self.subTest(status=status), tempfile.TemporaryDirectory() as root:
                ledger = Ledger(Path(root)/"budget", self.plan, self.authorization)
                first = ledger.reserve("oa-one", 1, "d"*64)
                row = ledger.finish(first["attempt_id"], http_status=status, reason="http_error",
                                    provider_error={"type": "invalid_request_error", "code": "unsupported_parameter",
                                                    "param": "reasoning_effort", "message": "private message"})
                self.assertEqual(row["status"], "unknown")
                self.assertEqual(row["accounted_usd_micros"], 1200)
                self.assertEqual(row["provider_error_code"], "unsupported_parameter")
                self.assertNotIn("private message", json.dumps(row))
                self.assertEqual(ledger.admission("oa-two")["reason"], "lane_configuration_rejected")
                with self.assertRaisesRegex(BudgetError, "lane_configuration_rejected"):
                    ledger.reserve("oa-two", 1, "e"*64)
                self.assertTrue(ledger.admission("oa-other-job")["allowed"])
                self.assertTrue(ledger.admission("ol-one")["allowed"])
                reopened = Ledger(Path(root)/"budget", self.plan, self.authorization)
                self.assertEqual(reopened.admission("oa-two")["reason"], "lane_configuration_rejected")
                self.assertEqual(reopened.summary()["accounted_usd_micros"], 1200)
                self.assertTrue(reopened.summary()["lanes"][0]["configuration_rejected"])

    def test_provider_diagnostic_only_retains_known_vocabulary(self):
        ledger = self.ledger()
        first = ledger.reserve("oa-one", 1, "d"*64)
        row = ledger.finish(first["attempt_id"], http_status=400, reason="http_error",
                            provider_error={"type": "secret-type", "code": ["unsupported_parameter"],
                                            "param": "https://private.invalid/?key=secret", "message": "secret"})
        for field in ("provider_error_type", "provider_error_code", "provider_error_param"):
            self.assertIsNone(row[field])
        self.assertNotIn("secret", json.dumps(row))

    def test_carryover_is_debited_without_fabricating_new_attempts(self):
        self.plan["provider_budget_carryover_usd_micros"] = {"openai": 98800, "ollama": 0}
        ledger = self.ledger()
        before = ledger.summary()
        self.assertEqual(before["reserved_posts"], 0)
        self.assertEqual(before["carryover_usd_micros"], 98800)
        self.assertEqual(before["current_campaign_usd_micros"], 0)
        self.assertEqual(before["accounted_usd_micros"], 98800)
        first = ledger.reserve("oa-one", 1, "d"*64)
        ledger.finish(first["attempt_id"], reason="transport_unknown")
        self.assertEqual(ledger.admission("oa-two")["reason"], "cost_limit_exhausted")
        with self.assertRaisesRegex(BudgetError, "cost_limit_exhausted"):
            ledger.reserve("oa-two", 1, "e"*64)
        after = ledger.summary()
        self.assertEqual(after["accounted_usd_micros"], 100000)
        self.assertEqual(after["reserved_posts"], 1)
        provider = next(row for row in after["providers"] if row["provider"] == "openai")
        self.assertEqual(provider["carryover_usd_micros"], 98800)
        self.assertEqual(provider["current_campaign_usd_micros"], 1200)
        self.assertEqual(provider["remaining_usd_micros"], 0)
        reopened = self.ledger()
        self.assertEqual(reopened.summary(), after)
        changed = copy.deepcopy(self.plan)
        changed["provider_budget_carryover_usd_micros"]["openai"] = 0
        with self.assertRaisesRegex(BudgetError, "plan_or_authorization_changed"):
            self.ledger(changed)

    def test_carryover_provider_limit_does_not_consume_the_other_provider(self):
        self.plan["budget_usd_micros"] = 200000
        self.plan["provider_budget_carryover_usd_micros"] = {"openai": 99000}
        ledger = self.ledger()
        self.assertEqual(ledger.admission("oa-one")["reason"], "cost_limit_exhausted")
        self.assertTrue(ledger.admission("ol-one")["allowed"])
        ledger.reserve("ol-one", 1, "d" * 64)
        providers = {row["provider"]: row for row in ledger.summary()["providers"]}
        self.assertEqual(providers["openai"]["accounted_usd_micros"], 99000)
        self.assertEqual(providers["ollama"]["accounted_usd_micros"], 1200)
        self.assertEqual(providers["ollama"]["carryover_usd_micros"], 0)

    def test_invalid_carryover_is_refused(self):
        for value in (None, [], {"other": 10}, {"openai": True}, {"openai": -1}, {"openai": 1.5}):
            plan = sample_plan()
            plan["provider_budget_carryover_usd_micros"] = value
            with self.subTest(value=value), self.assertRaises(BudgetError):
                self.ledger(plan)

    def test_legacy_rows_are_preserved_by_additive_migration(self):
        identity = canonical({"protocol": "nimagent-campaign-budget/1", "campaign_id": self.plan["campaign_id"],
                              "plan_sha256": hashlib.sha256(canonical(self.plan).encode()).hexdigest(),
                              "authorization_sha256": self.authorization})
        with sqlite3.connect(self.path) as db:
            db.execute("CREATE TABLE metadata (singleton INTEGER PRIMARY KEY, identity TEXT NOT NULL)")
            db.execute("INSERT INTO metadata VALUES(1,?)", (identity,))
            db.execute("""CREATE TABLE attempts (
                attempt_id TEXT PRIMARY KEY, job_id TEXT NOT NULL, lane_id TEXT NOT NULL,
                ordinal INTEGER NOT NULL, request_sha256 TEXT NOT NULL, status TEXT NOT NULL,
                reserved_usd_micros INTEGER NOT NULL, charged_usd_micros INTEGER, http_status INTEGER,
                response_id TEXT UNIQUE, prompt_tokens INTEGER, completion_tokens INTEGER,
                total_tokens INTEGER, usage_reported INTEGER NOT NULL DEFAULT 0, reason TEXT NOT NULL,
                UNIQUE(job_id,ordinal))""")
            original = ("a"*64, "oa-one", "oa", 1, "d"*64, "unknown", 1200, None, 400,
                        None, None, None, None, 0, "http_error")
            db.execute("INSERT INTO attempts VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", original)
            old_columns = [row[1] for row in db.execute("PRAGMA table_info(attempts)")]
        self.path.chmod(0o600)
        ledger = self.ledger()
        with sqlite3.connect(self.path) as db:
            self.assertEqual(db.execute("SELECT " + ",".join(old_columns) + " FROM attempts").fetchone(), original)
            self.assertEqual(db.execute("SELECT identity FROM metadata").fetchone()[0], identity)
        row = ledger.attempts()[0]
        for field in ("cached_prompt_tokens", "reasoning_tokens", "estimated_usd_micros",
                      "provider_error_type", "provider_error_code", "provider_error_param"):
            self.assertIsNone(row[field])
        self.assertEqual(ledger.summary()["carryover_usd_micros"], 0)
        self.assertEqual(ledger.summary()["accounted_usd_micros"], 1200)
        self.assertEqual(ledger.admission("oa-two")["reason"], "lane_configuration_rejected")

    def test_concurrent_reservations_cannot_overspend(self):
        self.plan["budget_usd_micros"] = 1200
        first, second = self.ledger(), self.ledger()
        barrier = threading.Barrier(2)
        def reserve(ledger, job):
            barrier.wait()
            try:
                ledger.reserve(job, 1, "d"*64)
                return True
            except BudgetError:
                return False
        with ThreadPoolExecutor(max_workers=2) as pool:
            a = pool.submit(reserve, first, "oa-one")
            b = pool.submit(reserve, second, "oa-two")
            self.assertEqual(sum((a.result(timeout=10), b.result(timeout=10))), 1)
        self.assertEqual(first.summary()["accounted_usd_micros"], 1200)

    def test_policy_or_authorization_change_cannot_reopen(self):
        self.ledger()
        changed = copy.deepcopy(self.plan)
        changed["lanes"][0]["input_usd_micros_per_million"] += 1
        for plan, auth in ((changed, self.authorization), (self.plan, "e"*64)):
            with self.assertRaisesRegex(BudgetError, "plan_or_authorization_changed"):
                Ledger(self.path, plan, auth)

    def test_invalid_bounds_and_duplicate_identities_are_refused(self):
        for value in (True, -1, 0.1, 1 << 64):
            plan = copy.deepcopy(self.plan)
            plan["budget_usd_micros"] = value
            with self.assertRaises(BudgetError):
                self.ledger(plan)
        ledger = self.ledger()
        with self.assertRaisesRegex(BudgetError, "unknown_job"):
            ledger.reserve("missing", 1, "d"*64)
        with self.assertRaisesRegex(BudgetError, "ordinal_gap"):
            ledger.reserve("oa-one", 2, "d"*64)

    def test_symlink_and_public_directory_refused(self):
        target = self.path.with_name("other")
        target.write_text("unchanged")
        self.path.symlink_to(target)
        with self.assertRaises(BudgetError):
            self.ledger()
        self.assertEqual(target.read_text(), "unchanged")
        self.path.unlink()
        self.path.parent.chmod(0o755)
        try:
            with self.assertRaisesRegex(BudgetError, "not_private"):
                self.ledger()
        finally:
            self.path.parent.chmod(0o700)


if __name__ == "__main__":
    unittest.main()

"""Durable budget controls; fake plans only, no transport or credentials."""
import copy
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import unittest

QA = Path(__file__).resolve().parents[1] / "scripts/qa"
sys.path.insert(0, str(QA))
from campaign_budget import BudgetError, Ledger, cost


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

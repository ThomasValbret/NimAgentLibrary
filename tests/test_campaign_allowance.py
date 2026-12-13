"""An explicit new available allowance, preserving the real ledger boundary."""
import copy
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts/qa"))
import campaign
from campaign_budget import Ledger
from campaign_lineage import budget_snapshot, claim_budget_successor
import campaign_live as live
from campaign_plan import PROTOCOL, lane_policies, sha256
import campaign_publication as publication

ALLOWANCE = "openai-eur5-2026-12-13"
CAPS = {"openai": 4000000, "ollama": 8000000}


class AvailableAllowance(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.source = self.root / "parent"
        lanes = [dict(lane, max_posts=13) for lane in lane_policies(None, None, CAPS, 2048)]
        self.plan = {"protocol": PROTOCOL, "campaign_id": "parent", "version": "current",
            "sdk_sha": "a" * 40, "harness_sha": "a" * 40, "budget_usd_micros": 12000000,
            "provider_budgets_usd_micros": dict(CAPS), "max_posts": 13, "lanes": lanes,
            "jobs": [{"id": f"{i:05d}", "lane_id": "openai-1" if i == 1 else "openai-2",
                      "max_posts": 1} for i in range(1, 14)]}
        self.ledger = self.save_campaign(self.source, self.plan)
        first = self.ledger.reserve("00001", 1, "b" * 64)
        self.ledger.finish(first["attempt_id"], http_status=200, response_id="known-usage",
            usage={"prompt_tokens": 150001, "completion_tokens": 135, "total_tokens": 150136})
        # Reconstruct the historical holds; the current gateway would stop
        # after the first configuration rejection instead of sending twelve.
        attempts = [self.ledger.reserve(f"{i:05d}", 1, "c" * 64) for i in range(2, 14)]
        for row in attempts:
            self.ledger.finish(row["attempt_id"], http_status=400)
        self.summary(self.source, self.plan, self.ledger)
        self.assertEqual(self.ledger.summary()["accounted_usd_micros"], 3770809)

    def save_campaign(self, path, plan):
        path.mkdir(mode=0o700)
        campaign.atomic_json(path / "plan.json", plan)
        campaign.atomic_json(path / "owner.json", {"campaign_id": plan["campaign_id"], "sdk_sha": plan["sdk_sha"]})
        auth = live.authorize(plan, path, sha256(plan))
        return Ledger(path / "budget.sqlite3", plan, auth)

    def summary(self, path, plan, ledger):
        campaign.atomic_json(path / "summary.json", {"complete": True, "source_clean": True,
            "plan_sha256": sha256(plan), "expected": len(plan["jobs"]), "recorded": len(plan["jobs"]),
            "budget": ledger.summary()})

    def child(self, source=None, caps=None, *, allowance=ALLOWANCE, name="child"):
        lineage = budget_snapshot(source or self.source, caps or CAPS, allowance_id=allowance)
        actual = lineage.get("provider_budgets_usd_micros", caps or CAPS)
        child = dict(self.plan, campaign_id=name, version="context", budget_lineage=lineage,
            provider_budgets_usd_micros=actual, budget_usd_micros=sum(actual.values()),
            provider_budget_carryover_usd_micros=lineage["provider_budget_carryover_usd_micros"])
        child["lanes"] = [dict(lane, max_posts=13) for lane in lane_policies(None, None, actual, 2048)]
        return child

    def settings(self, extra, source=None):
        with patch.object(live, "main", return_value=0) as entry:
            campaign.main(["--campaign-version", "context", "--plan", "--carry-budget-from",
                           str(source or self.source), *extra])
        return live.settings_from_args(entry.call_args.args[0])

    def test_available_five_euros_does_not_subtract_the_old_holds_twice(self):
        names = ("plan.json", "summary.json", "authorization.json", "budget.sqlite3")
        before = {name: (self.source / name).read_bytes() for name in names}
        child = self.child()
        ledger = self.save_campaign(self.root / "child", child)
        providers = {row["provider"]: row for row in ledger.summary()["providers"]}
        self.assertEqual(providers["openai"]["budget_usd_micros"], 9180809)
        self.assertEqual(providers["openai"]["carryover_usd_micros"], 3770809)
        self.assertEqual(providers["openai"]["remaining_usd_micros"], 5410000)
        self.assertEqual(providers["ollama"]["budget_usd_micros"], 8000000)
        self.assertEqual(child["budget_lineage"]["unresolved_attempts"], 12)
        self.assertEqual({name: (self.source / name).read_bytes() for name in names}, before)
        with redirect_stdout(io.StringIO()) as output:
            live.display_plan(dict(child, repetitions=2), self.root / "child")
        self.assertIn("remaining 5.410000", output.getvalue())
        self.assertIn("EUR 5.00 = USD 5.41 available", output.getvalue())

    def test_repeated_same_command_is_stable_and_a_sibling_cannot_spend(self):
        first = self.settings(["--budget-allowance", ALLOWANCE])
        second = self.settings(["--budget-allowance", ALLOWANCE])
        self.assertEqual(first, second)
        self.assertEqual(first["provider_budgets_usd_micros"], {"openai": 9180809, "ollama": 8000000})
        child = self.child()
        claim_budget_successor(self.source, child)
        claim_budget_successor(self.source, child)
        with self.assertRaisesRegex(campaign.CampaignError, "already belongs"):
            claim_budget_successor(self.source, dict(child, campaign_id="sibling"))

    def test_a_completed_child_carries_remaining_funds_without_reapplying_allowance(self):
        child = self.child()
        claim_budget_successor(self.source, child)
        directory = self.root / "child"
        ledger = self.save_campaign(directory, child)
        attempt = ledger.reserve("00001", 1, "e" * 64)
        ledger.finish(attempt["attempt_id"], http_status=200, response_id="child-usage",
                      usage={"prompt_tokens": 100000, "completion_tokens": 0, "total_tokens": 100000})
        self.summary(directory, child, ledger)
        with self.assertRaisesRegex(campaign.CampaignError, "already applied"):
            self.settings(["--budget-allowance", ALLOWANCE], directory)
        continued = self.settings([], directory)
        self.assertEqual(continued["provider_budgets_usd_micros"]["openai"], 9180809)
        self.assertNotIn("budget_allowance", continued["budget_lineage"])
        self.assertEqual(continued["budget_lineage"]["applied_budget_allowances"], [ALLOWANCE])
        next_plan = self.child(directory, continued["provider_budgets_usd_micros"], allowance=None, name="next")
        claim_budget_successor(directory, next_plan)
        next_dir = self.root / "next"
        next_ledger = self.save_campaign(next_dir, next_plan)
        self.summary(next_dir, next_plan, next_ledger)
        provider = next(row for row in next_ledger.summary()["providers"] if row["provider"] == "openai")
        self.assertEqual(provider["remaining_usd_micros"], 5370000)
        with self.assertRaisesRegex(campaign.CampaignError, "already applied"):
            budget_snapshot(next_dir, continued["provider_budgets_usd_micros"], allowance_id=ALLOWANCE)

    def test_allowance_does_not_authorize_another_provider_or_a_forged_ceiling(self):
        with self.assertRaisesRegex(campaign.CampaignError, "cannot raise"):
            budget_snapshot(self.source, {"openai": 4000000, "ollama": 9000000}, allowance_id=ALLOWANCE)
        forged = copy.deepcopy(self.child())
        forged["provider_budgets_usd_micros"]["openai"] += 1
        with self.assertRaises(campaign.CampaignError):
            claim_budget_successor(self.source, forged)
        self.assertFalse((self.source / "budget-successor.json").exists())

    def test_old_continuation_snapshot_and_raise_refusal_are_preserved(self):
        old = budget_snapshot(self.source, CAPS)
        self.assertNotIn("budget_allowance", old)
        self.assertNotIn("applied_budget_allowances", old)
        self.assertNotIn("provider_budgets_usd_micros", old)
        with self.assertRaisesRegex(campaign.CampaignError, "cannot raise"):
            self.settings(["--provider-budget-usd", "openai:5.41"])
        with self.assertRaises(campaign.CampaignError):
            self.settings(["--budget-allowance", "unknown"])
        with self.assertRaises(campaign.CampaignError):
            self.settings(["--budget-allowance", ALLOWANCE, "--provider-budget-usd", "openai:5.41"])

    def test_allowance_requires_context_and_predecessor_before_any_preparation(self):
        for args in (["--plan", "--budget-allowance", ALLOWANCE],
                     ["--campaign-version", "context", "--plan", "--budget-allowance", ALLOWANCE]):
            with self.subTest(args=args), patch.object(campaign, "clean_revision") as revision, \
                 self.assertRaisesRegex(campaign.CampaignError, "requires context and"):
                campaign.main(args)
            revision.assert_not_called()

    def test_public_allowance_trace_drops_private_fields(self):
        child = self.child()
        child["budget_lineage"]["budget_allowance"]["private_path"] = "/private/account"
        public = publication._public_plan(child)
        allowance = public["budget_lineage"]["budget_allowance"]
        self.assertEqual(allowance["id"], ALLOWANCE)
        self.assertEqual(allowance["available_usd_micros"], 5410000)
        self.assertNotIn("private", json.dumps(public))
        self.assertEqual(public["budget_lineage"]["applied_budget_allowances"], [ALLOWANCE])


if __name__ == "__main__":
    unittest.main()

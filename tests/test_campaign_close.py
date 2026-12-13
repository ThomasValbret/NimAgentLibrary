"""Explicit closure against a real local Git checkout and SQLite ledger."""
import copy
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts/qa"))
import campaign
from campaign_budget import Ledger
from campaign_close import close_incomplete
from campaign_lineage import budget_snapshot, claim_budget_successor
import campaign_live as live
from campaign_plan import freeze_inputs, lane_policies, sha256


class CloseIncomplete(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.repo = self.root / "repository"
        self.repo.mkdir()
        self.git(self.repo, "init", "--quiet")
        (self.repo / "source.txt").write_text("frozen context source\n")
        self.git(self.repo, "add", "source.txt")
        self.git(self.repo, "-c", "user.name=Campaign fixture", "-c", "user.email=fixture@example.invalid",
                 "commit", "--quiet", "-m", "local fixture")
        self.sha = self.git(self.repo, "rev-parse", "HEAD").strip()
        self.output = self.root / "campaign"
        self.output.mkdir(mode=0o700)
        self.settings = {"version": "context"}
        live.claim_output(self.output, self.repo, self.sha, "close-fixture", self.settings)
        self.git(self.repo, "clone", "--quiet", "--local", str(self.repo), str(self.output / "sdk"))
        catalogue = {"architectures": ["react"], "experiment": "context",
                     "experiment_version": "context-comparison/1", "composition_policies": ["full", "composer"],
                     "cases": [{"id": "context-documents-16k", "case_hash": "a" * 64,
                         "corpus_sha256": "b" * 64, "updated_corpus_sha256": "c" * 64,
                         "corpus_target_tokens": 16384, "question_count": 3,
                         "composer_document_limit": 32, "max_posts": 12}]}
        larger = dict(catalogue["cases"][0], id="context-documents-64k", corpus_target_tokens=65536)
        catalogue["cases"].append(larger)
        caps = {"openai": 4000000}
        lanes = lane_policies(["openai"], ["openai:gpt-4.1-mini-2025-04-14"], caps, 2048)
        self.plan = freeze_inputs(sdk_sha=self.sha, harness_sha=self.sha, version="context",
            catalogue=catalogue, lanes=lanes, repetitions=1, budget_usd_micros=4000000,
            request_seconds=120, job_seconds=900, toolchain={}, binaries={}, publication={},
            campaign_id="close-fixture", provider_budgets=caps)
        # A two-job exact authorized ledger fixture isolates closure semantics.
        self.plan["jobs"] = self.plan["jobs"][:2]
        self.plan["max_posts"] = sum(job["max_posts"] for job in self.plan["jobs"])
        campaign.atomic_json(self.output / "plan.json", self.plan)
        self.auth = live.authorize(self.plan, self.output, provided=sha256(self.plan))
        self.ledger = Ledger(self.output / "budget.sqlite3", self.plan, self.auth)
        self.env = {key: value for key, value in os.environ.items() if not key.endswith("API_KEY")}

    @staticmethod
    def git(directory, *arguments):
        return subprocess.check_output(["git", "-c", "core.hooksPath=/dev/null", *arguments],
                                       cwd=directory, text=True, stderr=subprocess.PIPE)

    def receipt(self, index=0, status="invalid_harness", pid=None):
        job = self.plan["jobs"][index]
        campaign.private_subdirectory(self.output / "receipts")
        campaign.private_subdirectory(self.output / "logs")
        log = self.output / "logs" / (job["id"] + ".log")
        log.write_text("Existing observed worker outcome.\n")
        record = {"protocol": live.PROTOCOL, "plan_sha256": sha256(self.plan),
                  "job_id": job["id"], "id": job["id"], "status": status,
                  "failure_class": "invalid_harness", "pid": pid,
                  "log_sha256": campaign.file_hash(log)}
        path = self.output / "receipts" / (job["id"] + ".json")
        campaign.atomic_json(path, record)
        return path

    def test_invalid_outcome_preserved_and_unstarted_job_closed_without_network_or_keys(self):
        path = self.receipt()
        original = path.read_bytes()
        with patch("socket.create_connection", side_effect=AssertionError("network")), \
             patch("campaign_credentials.load_credentials", side_effect=AssertionError("keys")), \
             patch.object(live, "load_credentials", side_effect=AssertionError("keys")), \
             patch.object(live, "execute_jobs", side_effect=AssertionError("worker")), \
             patch.object(live, "offline_gate", side_effect=AssertionError("tests")):
            summary = close_incomplete(self.output, self.env)
        self.assertTrue(summary["complete"])
        self.assertTrue(summary["closed_without_replay"])
        self.assertFalse(summary["qualified"])
        self.assertEqual(summary["counts"], {"blocked": 1, "invalid_harness": 1})
        self.assertEqual(path.read_bytes(), original)
        missing = campaign.read_json(self.output / "receipts" / (self.plan["jobs"][1]["id"] + ".json"))
        self.assertEqual(missing["failure_class"], "operator_closed")
        self.assertEqual(missing["elapsed_seconds"], 0)
        self.assertNotIn("result_sha256", missing)
        self.assertNotIn("metrics", missing)
        self.assertEqual(budget_snapshot(self.output, {"openai": 4000000})["source_attempts"], 0)
        summary_path = self.output / "summary.json"
        saved = summary_path.read_bytes(), summary_path.stat().st_mtime_ns
        self.assertEqual(close_incomplete(self.output, self.env), summary)
        self.assertEqual((summary_path.read_bytes(), summary_path.stat().st_mtime_ns), saved)

    def test_completed_predecessor_cannot_be_rewritten_by_closure(self):
        records = [campaign.read_json(self.receipt(index, status="failed")) for index in (0, 1)]
        live.write_summary(self.plan, self.output, records, self.ledger.summary(), source_clean=True)
        lineage = budget_snapshot(self.output, {"openai": 4000000})
        child = dict(self.plan, campaign_id="child", budget_lineage=lineage,
                     provider_budget_carryover_usd_micros=lineage["provider_budget_carryover_usd_micros"])
        claim_budget_successor(self.output, child)
        path = self.output / "summary.json"
        saved = path.read_bytes(), path.stat().st_mtime_ns
        with self.assertRaisesRegex(campaign.CampaignError, "already complete"):
            close_incomplete(self.output, self.env)
        self.assertEqual((path.read_bytes(), path.stat().st_mtime_ns), saved)
        claim_budget_successor(self.output, child)

    def test_missing_worker_receipt_with_reserved_post_is_indeterminate_and_hold_survives(self):
        path = self.receipt()
        original = path.read_bytes()
        job = self.plan["jobs"][1]
        reservation = self.ledger.reserve(job["id"], 1, "d" * 64)
        amount = self.ledger.summary()["accounted_usd_micros"]
        summary = close_incomplete(self.output, self.env)
        self.assertEqual(summary["counts"], {"indeterminate": 1, "invalid_harness": 1})
        self.assertEqual(self.ledger.attempts()[0]["status"], "unknown")
        self.assertEqual(summary["budget"]["accounted_usd_micros"], amount)
        self.assertGreater(amount, 0)
        self.assertEqual(path.read_bytes(), original)
        receipt = campaign.read_json(self.output / "receipts" / (job["id"] + ".json"))
        self.assertEqual(receipt["failure_class"], "indeterminate")
        self.assertNotIn("elapsed_seconds", receipt)
        snapshot = budget_snapshot(self.output, {"openai": 4000000})
        self.assertEqual(snapshot["provider_budget_carryover_usd_micros"]["openai"], amount)
        self.assertEqual(snapshot["unresolved_attempts"], 1)

    def test_live_worker_refused_before_any_closure_write(self):
        process = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(30)"],
                                   start_new_session=True)
        try:
            path = self.receipt(status="running", pid=process.pid)
            original = path.read_bytes()
            with self.assertRaisesRegex(campaign.CampaignError, "still running"):
                close_incomplete(self.output, self.env)
            self.assertEqual(path.read_bytes(), original)
            self.assertFalse((self.output / "summary.json").exists())
        finally:
            process.terminate()
            process.wait(timeout=5)

    def test_changed_plan_missing_authorization_and_dirty_checkout_refused(self):
        changed = copy.deepcopy(self.plan)
        changed["max_posts"] += 1
        campaign.atomic_json(self.output / "plan.json", changed)
        with self.assertRaisesRegex(campaign.CampaignError, "authorization"):
            close_incomplete(self.output, self.env)
        campaign.atomic_json(self.output / "plan.json", self.plan)
        (self.output / "sdk/source.txt").write_text("uncommitted source change")
        with self.assertRaises(campaign.CampaignError):
            close_incomplete(self.output, self.env)
        self.git(self.output / "sdk", "restore", "source.txt")
        (self.output / "authorization.json").unlink()
        with patch("builtins.input", side_effect=AssertionError("prompt")), \
             self.assertRaisesRegex(campaign.CampaignError, "existing exact-plan authorization"):
            close_incomplete(self.output, self.env)

    def test_stale_running_uses_existing_recovery_and_changed_log_is_refused(self):
        path = self.receipt(status="running", pid=None)
        summary = close_incomplete(self.output, self.env)
        self.assertEqual(summary["counts"], {"blocked": 1, "indeterminate": 1})
        self.assertEqual(campaign.read_json(path)["status"], "indeterminate")
        (self.output / "logs" / (self.plan["jobs"][0]["id"] + ".log")).write_text("changed")
        with self.assertRaisesRegex(campaign.CampaignError, "evidence changed"):
            close_incomplete(self.output, self.env)

    def test_crash_after_authorization_can_create_an_empty_matching_ledger(self):
        (self.output / "budget.sqlite3").unlink()
        summary = close_incomplete(self.output, self.env)
        self.assertEqual(summary["counts"], {"blocked": 2})
        self.assertEqual(summary["budget"]["reserved_posts"], 0)
        self.assertEqual(summary["budget"]["accounted_usd_micros"], 0)


if __name__ == "__main__":
    unittest.main()

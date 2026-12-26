"""Reporting recovery regression; no network, credentials or workers."""
import fcntl
import gzip
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts/qa"))
import campaign as offline
import campaign_catalogue as campaign
import campaign_live as live
import catalogue_recover_report as recovery
from campaign_budget import Ledger
from campaign_plan import sha256
from catalogue_multilingual_fixtures import REPORT_CASES, DELEGATE_CASES


class RecoveryTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        old = os.umask(0o077)
        self.addCleanup(os.umask, old)
        self.root = Path(self.temp.name)
        self.output = self.root / "plans/test/540/output"
        self.output.mkdir(parents=True, mode=0o700)
        self.stage = self.root / "staging"
        self.stage.mkdir(mode=0o700)
        self.plan = campaign.build_plan("a"*40, {
            "version": campaign.VERSION, "models": ["deepseek-v4.1-flash:1017"],
            "repetitions": 1, "catalogue_token_cap": 2048, "budget_usd_micros": 3_000_000,
            "cases": [REPORT_CASES[0], DELEGATE_CASES[0]], "max_steps": 24,
            "architectures": ["react"], "arms": ["omit=stable", "before_history=recovery_only"],
            "editor_modes": ["hashline"], "effort_modes": ["budget_hints"],
        }, {}, "b"*64)
        self.digest = sha256(self.plan)
        self.records = []
        with offline.campaign_lock(self.output):
            offline.atomic_json(self.output / "plan.json", self.plan)
            authorization = live.authorize(self.plan, self.output, self.digest)
            offline.atomic_json(self.output / "ledger-started.json", {"plan_sha256": self.digest})
            self.ledger = Ledger(self.output / "budget.sqlite3", self.plan, authorization)
            # Charge a real durable reservation without using a provider.
            self.ledger.reserve(self.plan["jobs"][0]["id"], 1, "c"*64)
            self.ledger.close_job(self.plan["jobs"][0]["id"])
            for subdir in ("receipts", "logs", "results"):
                (self.output / subdir).mkdir(mode=0o700)
            for job in self.plan["jobs"]:
                log = self.output / "logs" / (job["id"] + ".log")
                log.write_text("private fixture text not for publication")
                row = {"job_id": job["id"], "plan_sha256": self.digest, "status": "failed",
                       "log_sha256": offline.file_hash(log), "authority_pass": True}
                result = self.output / "results" / (job["id"] + ".json")
                offline.atomic_json(result, {"metrics": {}, "checks": {}})
                row["result_sha256"] = offline.file_hash(result)
                offline.atomic_json(self.output / "receipts" / (job["id"] + ".json"), row)
                self.records.append(row)
            live.write_summary(self.plan, self.output, self.records, self.ledger.summary())

    def hashes(self):
        return {p.relative_to(self.output): offline.file_hash(p)
                for p in self.output.rglob("*") if p.is_file()}

    def run_recovery(self):
        with patch.object(campaign, "load_credentials", side_effect=AssertionError("credential access")), \
             patch.object(campaign, "preflight_availability", side_effect=AssertionError("network")), \
             patch.object(live, "execute_jobs", side_effect=AssertionError("execution")):
            return recovery.recover(self.output, self.digest, self.stage, "d"*40, "run-test-recovery")

    def test_depth_three_report_preserves_source_and_ledger(self):
        before = self.hashes()
        self.assertEqual(recovery.locate_plan(self.root, 540, self.digest), self.output)
        result = self.run_recovery()
        self.assertEqual(before, self.hashes())
        self.assertEqual(result["new_physical_posts"], 0)
        self.assertEqual(result["physical_posts"], 1)
        self.assertTrue(result["qualified"])
        report = json.loads((self.stage/"2/catalogue-comparison.json").read_bytes())
        self.assertEqual(report["sdk_sha"], "a"*40)
        self.assertEqual(report["plan_sha256"], self.digest)
        self.assertEqual(report["fixed_effort_mode"], "budget_hints")
        self.assertNotIn("effort_comparison", report)
        with gzip.open(self.stage/"3/catalogue-trajectories.jsonl.gz", "rt") as stream:
            rows = [json.loads(line) for line in stream]
        self.assertEqual(len(rows), len(self.plan["jobs"]))
        self.assertTrue(all(r["sdk_sha"] == "a"*40 for r in rows))
        self.assertEqual(json.loads((self.stage/"2/catalogue-recovery.json").read_bytes()), result)
        self.assertNotIn("private fixture text", json.dumps(report))

    def test_partial_terminal_set_remains_incomplete(self):
        last = self.records.pop()
        (self.output/"receipts"/(last["job_id"]+".json")).unlink()
        live.write_summary(self.plan, self.output, self.records, self.ledger.summary())
        before = self.hashes()
        result = self.run_recovery()
        self.assertFalse(result["complete"])
        self.assertFalse(result["qualified"])
        self.assertEqual(result["recorded"], result["planned"]-1)
        self.assertEqual(before, self.hashes())

    def test_tampering_and_active_campaign_refuse_without_writes(self):
        before = self.hashes()
        with (self.output/".lock").open("rb") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            with self.assertRaises(BlockingIOError):
                self.run_recovery()
        self.assertEqual(before, self.hashes())
        path = self.output/"logs"/(self.records[0]["job_id"]+".log")
        path.write_text("tampered")
        before = self.hashes()
        with self.assertRaises(offline.CampaignError):
            self.run_recovery()
        self.assertEqual(before, self.hashes())
        self.assertEqual(list(self.stage.iterdir()), [])

    def test_running_receipt_is_never_reconciled(self):
        path = self.output/"receipts"/(self.records[0]["job_id"]+".json")
        offline.atomic_json(path, dict(self.records[0], status="running"))
        before = self.hashes()
        with self.assertRaisesRegex(ValueError, "nonterminal_receipt"):
            self.run_recovery()
        self.assertEqual(before, self.hashes())

    def test_wrong_digest_or_ledger_summary_refuses(self):
        before = self.hashes()
        with self.assertRaisesRegex(ValueError, "plan_identity_mismatch"):
            recovery.recover(self.output, "e"*64, self.stage, "d"*40)
        self.assertEqual(before, self.hashes())
        summary = offline.read_json(self.output/"summary.json")
        summary["budget"]["reserved_posts"] = 0
        offline.atomic_json(self.output/"summary.json", summary)
        before = self.hashes()
        with self.assertRaisesRegex(ValueError, "ledger_summary_mismatch"):
            self.run_recovery()
        self.assertEqual(before, self.hashes())


if __name__ == "__main__":
    unittest.main()

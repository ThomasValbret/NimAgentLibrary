"""Legacy live snapshot, automated proof and monotone operator exclusions."""
import hashlib
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts/qa"))
import campaign
import campaign_live as live
from campaign_budget import Ledger
from campaign_control import Control, select
from catalogue_performance import observe
from campaign_plan import sha256
from test_campaign_parallelism import plan


class PerformanceTests(unittest.TestCase):
    def test_legacy_observer_is_read_only_without_control_or_credentials(self):
        with tempfile.TemporaryDirectory() as directory:
            out = Path(directory)
            p = plan(3, count=3)
            campaign.atomic_json(out/"plan.json", p)
            ledger = Ledger(out/"budget.sqlite3", p, "f"*64)
            for name in ("receipts", "private-evidence"):
                (out/name).mkdir()
            first, second, _ = p["jobs"]
            attempt = ledger.reserve(first["id"], 1, "e"*64)
            ledger.finish(attempt["attempt_id"], http_status=200,
                          usage={"prompt_tokens":10,"completion_tokens":2,"total_tokens":12})
            archive = out/"private-evidence"/(first["id"]+".zip")
            with zipfile.ZipFile(archive, "w") as z:
                z.writestr("private/initial-journal.json", json.dumps([
                    {"kind": "jekInferenceCompleted", "durationMs": 120, "message": "PRIVATE_SENTINEL"},
                    {"kind": "jekToolCompleted", "durationMs": 30, "attributes":{"toolName":"workCommand"}}]))
            campaign.atomic_json(out/"receipts"/(first["id"]+".json"), {
                "plan_sha256":sha256(p), "job_id":first["id"], "status":"failed",
                "elapsed_seconds":2, "metrics":{"elapsed_ms":1500,"inferences":1,
                    "context_manifests":[{"catalogue_preparation_us":500}]},
                "private_evidence_sha256":campaign.file_hash(archive), "prompt":"PRIVATE_SENTINEL"})
            campaign.atomic_json(out/"receipts"/(second["id"]+".json"), {
                "plan_sha256":sha256(p), "job_id":second["id"], "status":"running"})
            before = {q.relative_to(out):hashlib.sha256(q.read_bytes()).hexdigest()
                      for q in out.rglob("*") if q.is_file()}
            report = observe(out, journals=True)
            after = {q.relative_to(out):hashlib.sha256(q.read_bytes()).hexdigest()
                     for q in out.rglob("*") if q.is_file()}
            self.assertEqual(before, after)
            self.assertEqual(report["ledger"], "observed")
            model = report["by_model"][0]
            self.assertEqual(model["states"], {"failed":1,"running":1,"not_seen":1})
            self.assertEqual(model["timing"]["worker_wall_ms"]["p50"],2000)
            self.assertEqual(model["timing"]["sdk_inference_ms"]["p50"],120)
            self.assertEqual(model["timing"]["sdk_verify_command_ms"]["p50"],30)
            self.assertEqual(model["physical_posts"],1)
            self.assertNotIn("PRIVATE_SENTINEL", json.dumps(report))
            self.assertEqual(model["timing"]["provider_ms"]["n"],0)
            self.assertIsNone(model["timing"]["provider_ms"]["p50"])
            self.assertFalse((out/"operator-control-enabled.json").exists())
            with self.assertRaises(FileNotFoundError):
                Control(out,p)

    def test_control_filters_exact_configuration_and_cannot_remove_exclusions(self):
        with tempfile.TemporaryDirectory() as directory:
            out = Path(directory)
            p = plan(3, count=3, models=["gpt-oss:120b","gemma4:31b"])
            control = Control(out,p,enable=True)
            selected = select(p, model="gemma4:31b")
            self.assertEqual(len(selected),3)
            self.assertEqual(control.exclude(selected)["newly_excluded"],3)
            self.assertEqual(control.exclude(selected[:1])["newly_excluded"],0)
            self.assertEqual(control.snapshot(),set(selected))
            self.assertFalse(control.excluded(p["jobs"][0]["id"]))
            self.assertTrue(control.excluded(selected[0]))
            with self.assertRaises(ValueError):
                select(p)
            (out/"operator-exclusions.json").write_text("{}")
            self.assertTrue(control.excluded(p["jobs"][0]["id"]))

    def test_excluded_jobs_are_censored_and_never_reserve(self):
        with tempfile.TemporaryDirectory() as directory:
            out = Path(directory)
            p = plan(3,count=3)
            ledger = Ledger(out/"budget.sqlite3",p,"f"*64)
            Control(out,p,enable=True).exclude([j["id"] for j in p["jobs"]])
            with patch.object(live.offline,"clean_revision",return_value=p["sdk_sha"]):
                records, summary = live.execute_jobs(p,out,out,{},Path("worker"),None,{},ledger,
                    lambda *a,**kw: self.fail("excluded job reached gateway"))
            self.assertTrue(summary["complete"])
            self.assertFalse(summary["qualified"])
            self.assertTrue(all(r["status"]=="blocked" and r["failure_class"]=="operator_excluded" for r in records))
            self.assertEqual(ledger.attempts(),[])
            with patch.object(live.offline,"clean_revision",return_value=p["sdk_sha"]):
                again, _ = live.execute_jobs(p,out,out,{},Path("worker"),None,{},ledger,
                    lambda *a,**kw: self.fail("excluded job was replayed"))
            self.assertEqual(again,records)


if __name__ == "__main__":
    unittest.main()

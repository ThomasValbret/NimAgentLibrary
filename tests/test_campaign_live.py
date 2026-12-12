"""Operator regressions with synthetic workers/keys; never a model-quality claim."""
import argparse
import contextlib
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts/qa"))
import campaign
import campaign_live as live
import campaign_plan as plans


class FrozenPanel(unittest.TestCase):
    def test_exact_money_and_invalid_values(self):
        self.assertEqual(plans.dollars("0.000001"), 1)
        self.assertEqual(plans.dollars("4.00"), 4000000)
        for value in ("nan", "inf", "-1", "0", "0.0000001", "10001"):
            with self.subTest(value=value), self.assertRaises(ValueError):
                plans.dollars(value)

    def test_two_rounds_have_identical_model_case_configuration_cells(self):
        lanes = plans.lane_policies(None, None, plans.PROVIDER_CEILINGS, 2048)
        catalogue = {"architectures": list(plans.ARCHITECTURES),
                     "cases": [{"id": "fixture", "caps": {"max_posts": 4}}]}
        jobs = plans.build_jobs(catalogue, lanes, 2)
        self.assertEqual(len(lanes), 4)
        self.assertEqual(len(jobs), 64)
        cells = lambda r: {(j["lane_id"], j["case_id"], j["architecture"], j["max_posts"])
                           for j in jobs if j["round"] == r}
        self.assertEqual(cells(1), cells(2))
        self.assertEqual(len(cells(1)), 32)
        self.assertNotEqual([j["lane_id"] for j in jobs[:4]], [j["lane_id"] for j in jobs[4:8]])

    def test_unknown_model_and_duplicate_panel_are_not_substituted(self):
        for models in (["openai:unknown"], ["openai:gpt-5.4-mini-2026-03-17"] * 2):
            with self.assertRaises(ValueError):
                plans.lane_policies(["openai"], models, plans.PROVIDER_CEILINGS, 2048)

    def test_provider_caps_are_shared_not_multiplied_by_models(self):
        lanes = plans.lane_policies(None, None, plans.PROVIDER_CEILINGS, 2048)
        plan = plans.freeze_inputs(sdk_sha="a" * 40, harness_sha="a" * 40, version="current",
            catalogue={"cases": [{"id": "fixture"}]}, lanes=lanes, repetitions=2,
            budget_usd_micros=12000000, request_seconds=60, job_seconds=900,
            toolchain={}, binaries={}, publication={}, campaign_id="synthetic-panel",
            provider_budgets=dict(plans.PROVIDER_CEILINGS))
        self.assertEqual(plan["provider_budgets_usd_micros"], {"openai": 4000000, "ollama": 8000000})
        self.assertEqual(plan["budget_usd_micros"], 12000000)
        self.assertEqual(plan["max_posts"], sum(j["max_posts"] for j in plan["jobs"]))

    def test_no_argument_changed_the_offline_default(self):
        with patch.object(campaign, "clean_revision", side_effect=campaign.CampaignError("offline-reached")), \
             patch.object(live, "main", side_effect=AssertionError("live")), \
             self.assertRaisesRegex(campaign.CampaignError, "offline-reached"):
            campaign.main([])

    def test_nimble_campaign_version_alias_reaches_the_historical_operator(self):
        with patch.object(live, "main", return_value=0) as main:
            self.assertEqual(campaign.main(["--live", "--campaign-version:v3", "--plan"]), 0)
        args = main.call_args.args[0]
        self.assertEqual(args.version, "v3")
        self.assertTrue(args.live)
        self.assertTrue(args.plan)

    def test_direct_entry_point_reports_live_prerequisite_failure_without_traceback(self):
        # This real CLI path must share its exception class with campaign_live.
        # Argument validation fails before source preparation or key loading.
        run = subprocess.run([sys.executable, str(campaign.ROOT / "scripts/qa/campaign.py"),
                              "--live", "--repetitions", "0"],
                             cwd=campaign.ROOT, capture_output=True, text=True, timeout=10)
        self.assertEqual(run.returncode, 2, run.stderr)
        self.assertEqual(run.stdout, "")
        self.assertEqual(run.stderr,
                         "Campaign refused: Repetitions must be between 1 and 20\n")


class FixtureLedger:
    def __init__(self):
        self.closed = []

    def summary(self):
        return {"paid_requests": 0, "reserved_usd_micros": 0}

    def close_job(self, job_id):
        self.closed.append(job_id)


class FixtureGateway:
    entered = 0

    def __init__(self, *args, **kwargs):
        self.endpoint = "http://127.0.0.1:12345/v1"
        self.token = "nimagent-local-synthetic-operator-test"
        self.last_failure = None

    def __enter__(self):
        type(self).entered += 1
        return self

    def __exit__(self, *args):
        return False


@unittest.skipUnless(os.name == "posix", "POSIX process-group operator")
class OperatorLifecycle(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="nimagent-live-operator-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.output = self.root / "campaign"
        self.output.mkdir(mode=0o700)
        self.sdk = self.root / "sdk"
        self.sdk.mkdir()
        self.worker = self.root / "worker"
        self.worker.write_text("#!" + sys.executable + "\n" + '''
import argparse,json,os
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument('--job');p.add_argument('--output');a=p.parse_args()
j=json.loads(Path(a.job).read_text())
assert j['api_key'].startswith('nimagent-local-')
assert all('PRIVATE' not in v for v in os.environ.values())
w=Path(j['workspace']);w.mkdir(parents=True)
(w/'effect').write_text('one confirmed synthetic effect')
if j['case_id']=='interrupt':
    import time;time.sleep(30)
r={k:j[k] for k in ('job_id','case_id','architecture')}
r.update(protocol='nimagent-self-service-worker/1',status='passed',content_pass=True,
         format_pass=True,completion_pass=True,authority_pass=True,
         configured_before=[{'model':j['architecture']}],configured_after=[{'model':j['architecture']}],
         oracle_version='fixture/1',metrics={})
Path(a.output).write_text(json.dumps(r));print('synthetic worker completed')
''')
        self.worker.chmod(0o700)
        self.env = campaign.sanitized_environment()
        self.ledger = FixtureLedger()
        FixtureGateway.entered = 0
        self.plan = {"protocol": plans.PROTOCOL, "campaign_id": "fixture", "sdk_sha": "fixture",
                     "request_seconds": 1, "job_seconds": 3,
                     "lanes": [{"id": "openai-1", "provider": "openai", "model": "synthetic",
                                "max_completion_tokens": 30}],
                     "jobs": [{"id": "00001", "lane_id": "openai-1", "case_id": "fixture",
                               "architecture": "react", "repetition": 1, "round": 1}]}

    def run_jobs(self):
        with patch.object(campaign, "clean_revision", return_value="fixture"), \
             contextlib.redirect_stdout(io.StringIO()):
            return live.execute_jobs(self.plan, self.output, self.sdk, self.env,
                self.worker, None, {"OPENAI_API_KEY": "PRIVATE-KEY-STAYS-IN-GATEWAY"},
                self.ledger, FixtureGateway)

    def test_completed_job_is_verified_without_new_gateway_or_effect(self):
        records, summary = self.run_jobs()
        self.assertTrue(summary["complete"])
        self.assertEqual(records[0]["status"], "passed")
        receipt = self.output / "receipts/00001.json"
        original = receipt.read_bytes()
        self.run_jobs()
        self.assertEqual(FixtureGateway.entered, 1)
        self.assertEqual(receipt.read_bytes(), original)
        self.assertEqual(self.ledger.closed, ["00001"])
        for path in self.output.rglob("*"):
            if path.is_file():
                self.assertNotIn(b"PRIVATE-KEY-STAYS-IN-GATEWAY", path.read_bytes())

    def test_missing_result_is_harness_failure_and_not_a_model_score(self):
        self.worker.write_text("#!" + sys.executable + "\nprint('no result')\n")
        records, summary = self.run_jobs()
        self.assertEqual(records[0]["status"], "invalid_harness")
        self.assertFalse(summary["qualified"])

    def test_missing_docker_image_is_repairable_without_a_failed_oracle_receipt(self):
        verifier = self.sdk / "examples/comparison/verify.py"
        verifier.parent.mkdir(parents=True)
        image = "nimlang/nim@sha256:" + "a" * 64
        verifier.write_text("IMAGE = " + repr(image) + "\n")
        catalogue = {"cases": [{"id": "code-fixture"}]}
        with patch.object(live.shutil, "which", return_value="/usr/bin/docker"), \
             patch.object(live, "stage") as stage, \
             patch.object(campaign, "capture", side_effect=campaign.CampaignError("image absent")):
            with self.assertRaisesRegex(campaign.CampaignError, "rerun this same command"):
                live.oracle_gate(self.sdk, self.output, self.env, self.worker, catalogue)
            self.assertNotIn("oracle-controls", [call.args[1] for call in stage.call_args_list])
        with patch.object(live.shutil, "which", return_value="/usr/bin/docker"), \
             patch.object(live, "stage") as stage, \
             patch.object(campaign, "capture", return_value="sha256:" + "b" * 64) as capture:
            live.oracle_gate(self.sdk, self.output, self.env, self.worker, catalogue)
            self.assertEqual(capture.call_args.args[0][-1], image)
            self.assertIn("oracle-controls", [call.args[1] for call in stage.call_args_list])

    def test_failed_oracle_stops_before_full_suite_and_credentials(self):
        previous_mask = os.umask(0o077)
        self.addCleanup(os.umask, previous_mask)
        with patch.object(campaign, "ROOT", self.sdk), \
             patch.object(campaign, "clean_revision", return_value="a" * 40), \
             patch.object(campaign, "prepare_checkout", return_value=self.sdk), \
             patch.object(campaign, "capture", return_value="synthetic-toolchain"), \
             patch.object(live, "prepare_worker", return_value=(self.worker, {}, {}, self.sdk)), \
             patch.object(live, "freeze_inputs", return_value={"jobs": []}), \
             patch.object(live, "display_plan"), \
             patch.object(live, "oracle_gate", side_effect=campaign.CampaignError("oracle unavailable")), \
             patch.object(live, "offline_gate") as full_suite, \
             patch("campaign_history.rescore_published_v3"), \
             patch.object(live, "load_credentials") as credentials:
            with self.assertRaisesRegex(campaign.CampaignError, "oracle unavailable"):
                campaign.main(["--prepare", "--output", str(self.output)])
            full_suite.assert_not_called()
            credentials.assert_not_called()

    def test_unavailable_prerequisite_can_block_before_assembly_but_not_after_a_post(self):
        job = self.plan["jobs"][0]
        result = dict(protocol="nimagent-self-service-worker/1", job_id=job["id"],
            case_id=job["case_id"], architecture=job["architecture"], status="blocked",
            failure_class="prerequisite", content_pass=False, format_pass=False,
            completion_pass=False, authority_pass=True, configured_before=[], configured_after=[],
            metrics={"provider_posts": 0, "inferences": 0, "tool_calls": 0})
        path = self.output / "prerequisite.json"
        campaign.atomic_json(path, result)
        record = live.worker_result(path, job)
        live.classify_transport(record, [], None)
        self.assertEqual(record["status"], "blocked")
        live.classify_transport(record, [{"status": "settled"}], None)
        self.assertEqual(record["status"], "invalid_harness")
        result["metrics"]["provider_posts"] = 1
        campaign.atomic_json(path, result)
        with self.assertRaises(campaign.CampaignError):
            live.worker_result(path, job)

    def test_killed_worker_is_terminal_and_not_replayed(self):
        self.plan["jobs"][0]["case_id"] = "interrupt"
        self.plan["job_seconds"] = 0.1
        records, _ = self.run_jobs()
        self.assertEqual(records[0]["status"], "indeterminate")
        self.run_jobs()
        self.assertEqual(FixtureGateway.entered, 1)

    def test_lost_launcher_marks_uncertain_job_without_starting_it(self):
        receipts = self.output / "receipts"
        receipts.mkdir()
        (self.output / "logs").mkdir()
        campaign.atomic_json(receipts / "00001.json", {"plan_sha256": plans.sha256(self.plan),
            "job_id": "00001", "status": "running", "pid": None})
        records, summary = self.run_jobs()
        self.assertEqual(records[0]["status"], "indeterminate")
        self.assertFalse(summary["qualified"])
        self.assertEqual(FixtureGateway.entered, 0)

    def test_modified_worker_result_cannot_be_requalified(self):
        self.run_jobs()
        (self.output / "results/00001.json").write_text('{}')
        with self.assertRaisesRegex(campaign.CampaignError, "changed"):
            self.run_jobs()

    def test_authorization_is_plan_bound_and_survives_without_second_prompt(self):
        self.plan.update(provider_budgets_usd_micros={"openai": 1}, budget_usd_micros=1, max_posts=1)
        with patch.object(sys.stdin, "isatty", return_value=False):
            with self.assertRaisesRegex(campaign.CampaignError, "No saved authorization"):
                live.authorize(self.plan, self.output)
            first = live.authorize(self.plan, self.output, plans.sha256(self.plan))
            self.assertEqual(first, live.authorize(self.plan, self.output))
            self.plan["max_posts"] += 1
            with self.assertRaisesRegex(campaign.CampaignError, "does not match"):
                live.authorize(self.plan, self.output)


if __name__ == "__main__":
    unittest.main()

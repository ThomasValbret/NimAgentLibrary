"""Independent process/evidence checks for the zero-paid campaign launcher."""
import contextlib
import io
import json
import multiprocessing
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts/qa"))
import campaign
from campaign_credentials import sanitized_environment


def hold_lock(output, ready, release):
    with campaign.campaign_lock(Path(output)):
        ready.set()
        release.wait(5)


@unittest.skipUnless(os.name == "posix", "The campaign operator currently targets POSIX")
class CampaignTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="nimagent-runner-test-")
        self.root = Path(self.temporary.name)
        self.output = self.root / "campaign"
        self.output.mkdir(mode=0o700)
        self.checkout = self.root / "sdk"
        self.checkout.mkdir()
        self.env = sanitized_environment()

    def tearDown(self):
        self.temporary.cleanup()

    def plan(self, scripts, timeout=3):
        jobs = [{"id": f"{i + 1:04d}", "argv": [sys.executable, "-c", script],
                 "artifact": None, "dependencies": []} for i, script in enumerate(scripts)]
        return {"protocol": campaign.PROTOCOL, "sdk_sha": "fixture", "commands": jobs,
                "timeout_seconds": timeout}

    def run_plan(self, plan):
        with contextlib.redirect_stdout(io.StringIO()):
            return campaign.run_tests(plan, self.checkout, self.output, self.env)

    def summary(self):
        return json.loads((self.output / "summary.json").read_text())

    def test_failure_and_timeout_do_not_hide_later_tests(self):
        plan = self.plan(["print('first')", "raise SystemExit(7)",
                          "import time; time.sleep(20)", "print('last')"], timeout=0.3)
        started = time.monotonic()
        self.assertEqual(self.run_plan(plan), 1)
        self.assertLess(time.monotonic() - started, 5)
        summary = self.summary()
        self.assertEqual(summary["counts"], {"passed": 2, "failed": 1, "timeout": 1})
        self.assertTrue(summary["complete"])
        self.assertFalse(summary["qualified"])
        self.assertIn("last", (self.output / "logs/0004.log").read_text())

    def test_completed_campaign_is_verified_without_reexecution(self):
        plan = self.plan(["from pathlib import Path; p=Path('count'); p.write_text(p.read_text()+'x' if p.exists() else 'x')"])
        self.assertEqual(self.run_plan(plan), 0)
        original = (self.output / "receipts/0001.json").read_bytes()
        self.assertEqual(self.run_plan(plan), 0)
        self.assertEqual((self.checkout / "count").read_text(), "x")
        self.assertEqual((self.output / "receipts/0001.json").read_bytes(), original)

    def test_modified_log_invalidates_previous_success(self):
        plan = self.plan(["print('witness')"])
        self.assertEqual(self.run_plan(plan), 0)
        (self.output / "logs/0001.log").write_text("replacement")
        with self.assertRaises(campaign.CampaignError):
            self.run_plan(plan)
        self.assertFalse(self.summary()["qualified"])

    def test_missing_log_and_receipt_mismatch_are_not_passes(self):
        plan = self.plan(["print('witness')"])
        self.assertEqual(self.run_plan(plan), 0)
        (self.output / "logs/0001.log").unlink()
        with self.assertRaises(campaign.CampaignError):
            self.run_plan(plan)
        path = self.output / "receipts/0001.json"
        receipt = json.loads(path.read_text())
        receipt["command_sha256"] = "different"
        campaign.atomic_json(path, receipt)
        with self.assertRaisesRegex(campaign.CampaignError, "identity"):
            self.run_plan(plan)

    def test_receipt_cannot_turn_nonzero_exit_into_pass(self):
        plan = self.plan(["raise SystemExit(7)"])
        self.assertEqual(self.run_plan(plan), 1)
        path = self.output / "receipts/0001.json"
        receipt = json.loads(path.read_text())
        receipt["status"] = "passed"
        campaign.atomic_json(path, receipt)
        with self.assertRaisesRegex(campaign.CampaignError, "contradicts"):
            self.run_plan(plan)
        self.assertFalse(self.summary()["qualified"])

    def test_receipt_elapsed_time_must_be_finite(self):
        plan = self.plan(["print('witness')"])
        self.assertEqual(self.run_plan(plan), 0)
        path = self.output / "receipts/0001.json"
        receipt = json.loads(path.read_text())
        receipt["elapsed_seconds"] = float("nan")
        campaign.atomic_json(path, receipt)
        with self.assertRaisesRegex(campaign.CampaignError, "elapsed"):
            self.run_plan(plan)

    def test_crash_before_launch_stays_indeterminate_and_missing_jobs_continue(self):
        plan = self.plan(["raise RuntimeError('must not run')", "print('next')"])
        receipts = self.output / "receipts"
        receipts.mkdir()
        campaign.atomic_json(receipts / "0001.json",
            dict(campaign.receipt_identity(plan, plan["commands"][0]), status="running", pid=None))
        self.assertEqual(self.run_plan(plan), 1)
        self.assertEqual(self.summary()["counts"], {"indeterminate": 1, "passed": 1})
        self.assertIn("not replayed", (self.output / "logs/0001.log").read_text())

    def test_interrupted_receipt_does_not_interrupt_every_resume(self):
        plan = self.plan(["raise RuntimeError('must not replay')", "print('continued')"])
        receipts, logs = self.output / "receipts", self.output / "logs"
        receipts.mkdir()
        logs.mkdir()
        log = logs / "0001.log"
        log.write_text("interrupted by operator\n")
        campaign.atomic_json(receipts / "0001.json",
            dict(campaign.receipt_identity(plan, plan["commands"][0]), status="interrupted",
                 pid=None, returncode=None, log_sha256=campaign.file_hash(log)))
        self.assertEqual(self.run_plan(plan), 1)
        self.assertEqual(self.summary()["counts"], {"interrupted": 1, "passed": 1})
        self.assertIn("continued", (logs / "0002.log").read_text())

    def test_live_interrupted_process_blocks_resume(self):
        plan = self.plan(["print('must not run')"])
        process = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(20)"],
                                   start_new_session=True, env=self.env)
        try:
            receipts = self.output / "receipts"
            receipts.mkdir()
            campaign.atomic_json(receipts / "0001.json",
                dict(campaign.receipt_identity(plan, plan["commands"][0]), status="running", pid=process.pid))
            with self.assertRaisesRegex(campaign.CampaignError, "still present"):
                self.run_plan(plan)
        finally:
            campaign.stop_group(process)

    def test_failed_producer_blocks_stale_binary(self):
        (self.checkout / "stale").write_text("do not execute")
        plan = self.plan(["raise SystemExit(3)", "from pathlib import Path; Path('bad').touch()"])
        plan["commands"][0]["artifact"] = "stale"
        plan["commands"][1]["dependencies"] = ["0001"]
        self.assertEqual(self.run_plan(plan), 1)
        self.assertEqual(self.summary()["counts"], {"failed": 1, "blocked": 1})
        self.assertFalse((self.checkout / "bad").exists())

    def test_missing_successful_producer_artifact_blocks_dependent(self):
        plan = self.plan(["from pathlib import Path; Path('binary').write_text('v1')",
                          "from pathlib import Path; Path('bad').touch()"])
        plan["commands"][0]["artifact"] = "binary"
        plan["commands"][1]["dependencies"] = ["0001"]
        self.assertEqual(self.run_plan(plan), 0)
        (self.checkout / "binary").unlink()
        (self.checkout / "bad").unlink()
        (self.output / "receipts/0002.json").unlink()
        (self.output / "logs/0002.log").unlink()
        self.assertEqual(self.run_plan(plan), 1)
        self.assertFalse((self.checkout / "bad").exists())

    def test_missing_declared_output_is_failed_qualification_and_resumes(self):
        plan = self.plan(["print('zero exit without the promised output')"])
        plan["commands"][0]["artifact"] = "missing"
        self.assertEqual(self.run_plan(plan), 1)
        self.assertEqual(self.summary()["counts"], {"invalid_output": 1})
        receipt = (self.output / "receipts/0001.json").read_bytes()
        self.assertEqual(self.run_plan(plan), 1)
        self.assertEqual((self.output / "receipts/0001.json").read_bytes(), receipt)

    def test_deadline_stops_descendant_in_same_process_group(self):
        witness = self.checkout / "late-effect"
        child = "import time; from pathlib import Path; time.sleep(1.0); Path('late-effect').touch()"
        parent = f"import subprocess,sys,time; subprocess.Popen([sys.executable,'-c',{child!r}]); time.sleep(20)"
        plan = self.plan([parent], timeout=0.2)
        self.assertEqual(self.run_plan(plan), 1)
        time.sleep(1.1)
        self.assertFalse(witness.exists())

    def test_test_cannot_start_before_pid_checkpoint(self):
        witness = self.checkout / "should-not-exist"

        def refuse_checkpoint(pid):
            # The child has been spawned but must still be waiting on its pipe.
            time.sleep(0.1)
            self.assertFalse(witness.exists())
            raise campaign.CampaignError("checkpoint unavailable")

        with self.assertRaisesRegex(campaign.CampaignError, "checkpoint unavailable"):
            campaign.run_process([sys.executable, "-c", "from pathlib import Path; Path('should-not-exist').touch()"],
                cwd=self.checkout, env=self.env, log=self.output / "gate.log", timeout=3,
                started=refuse_checkpoint)
        self.assertFalse(witness.exists())

    def test_source_change_prevents_qualification(self):
        plan = self.plan(["print('pass')"])
        with contextlib.redirect_stdout(io.StringIO()):
            code = campaign.run_tests(plan, self.checkout, self.output, self.env, source_check=lambda: False)
        self.assertEqual(code, 1)
        self.assertFalse(self.summary()["source_clean"])
        self.assertFalse(self.summary()["qualified"])

    def test_symlink_evidence_subdirectory_is_refused(self):
        outside = self.root / "unrelated"
        outside.mkdir()
        (self.output / "logs").symlink_to(outside, target_is_directory=True)
        with self.assertRaisesRegex(campaign.CampaignError, "symlink"):
            self.run_plan(self.plan(["print('do not run')"]))
        self.assertEqual(list(outside.iterdir()), [])

    def test_lock_excludes_a_second_real_process(self):
        context = multiprocessing.get_context("fork")
        ready, release = context.Event(), context.Event()
        process = context.Process(target=hold_lock, args=(self.output, ready, release))
        process.start()
        try:
            self.assertTrue(ready.wait(3))
            with self.assertRaisesRegex(campaign.CampaignError, "Another process"):
                with campaign.campaign_lock(self.output):
                    self.fail("second campaign acquired the lock")
        finally:
            release.set()
            process.join(3)
            if process.is_alive():
                process.kill()
                process.join()
        with campaign.campaign_lock(self.output):
            pass

    def test_changed_plan_does_not_replace_original(self):
        path = self.output / "plan.json"
        first = self.plan(["print('one')"])
        campaign.freeze_plan(path, first)
        before = path.read_bytes()
        with self.assertRaises(campaign.CampaignError):
            campaign.freeze_plan(path, self.plan(["print('two')"]))
        self.assertEqual(path.read_bytes(), before)

    def test_atomic_records_are_private_and_reject_symlinks(self):
        target = self.output / "receipt.json"
        campaign.atomic_json(target, {"done": True})
        self.assertEqual(target.stat().st_mode & 0o777, 0o600)
        link = self.output / "link.json"
        link.symlink_to(target)
        with self.assertRaises(campaign.CampaignError):
            campaign.atomic_json(link, {"done": False})
        self.assertEqual(json.loads(target.read_text()), {"done": True})

    def test_nimble_colon_options_and_separator(self):
        self.assertEqual(campaign.normalize_arguments(["--", "--output:/tmp/path with spaces", "--timeout:3"]),
                         ["--output=/tmp/path with spaces", "--timeout=3"])

    def test_credential_check_emits_only_provenance(self):
        value = "fictional-budget-sentinel"
        with patch.dict(os.environ, {"NIMAGENT_OPENAI_API_KEY": value}, clear=True), \
             contextlib.redirect_stdout(io.StringIO()) as output:
            self.assertEqual(campaign.main(["--check-credentials"]), 0)
        self.assertNotIn(value, output.getvalue())
        report = json.loads(output.getvalue())
        self.assertEqual(report["available"], ["OPENAI_API_KEY"])
        self.assertEqual(report["network_requests"], 0)

    def test_inventory_uses_all_shards_and_preserves_binary_dependency(self):
        raw = ("QA_COMMAND nim c -o:build/tests/consumer -r tests/consumer.nim\n"
               "QA_COMMAND build/tests/consumer . heldOut\n")
        with patch.object(campaign, "capture", return_value=raw) as capture:
            jobs = campaign.test_inventory(self.checkout, self.output,
                {"NIMAGENT_QA_SHARD_COUNT": "4", "NIMAGENT_QA_SHARD_INDEX": "3"}, 2)
        passed_env = capture.call_args.kwargs["env"]
        self.assertEqual(passed_env["NIMAGENT_QA_SHARD_COUNT"], "1")
        self.assertEqual(passed_env["NIMAGENT_QA_SHARD_INDEX"], "0")
        self.assertEqual(jobs[1]["dependencies"], ["0001"])
        self.assertIn("--nimcache:" + str((self.output / "compiler-cache/0001").resolve()), jobs[0]["argv"])
        self.assertIn("--reject", capture.call_args.args[0])
        self.assertIn("--offline", capture.call_args.args[0])

    def test_compiler_outputs_stay_outside_discovered_checkout(self):
        raw = "QA_COMMAND nim c -o:build/tests/consumer -r tests/consumer.nim\n"
        # A tiny compiler stand-in writes a real generated C file at the path
        # it receives. Discovery must not encounter this output in the SDK.
        writer = ("import sys; from pathlib import Path; "
                  "p=Path(next(a.split(':',1)[1] for a in sys.argv[1:] if a.startswith('--nimcache:'))); "
                  "p.mkdir(parents=True,exist_ok=True); (p/'generated.c').write_text('/* compiler output */')")
        other = self.root / "another-campaign"
        other.mkdir(mode=0o700)
        caches = []
        for output in (self.output, other):
            with patch.object(campaign, "capture", return_value=raw):
                job = campaign.test_inventory(self.checkout, output, self.env, 2)[0]
            subprocess.run([sys.executable, "-c", writer, *job["argv"][2:]],
                           cwd=self.checkout, env=self.env, check=True, timeout=5)
            self.assertEqual(list(self.checkout.rglob("generated.c")), [])
            cache = Path(next(a.split(":", 1)[1] for a in job["argv"] if a.startswith("--nimcache:")))
            self.assertTrue(cache.is_absolute())
            self.assertTrue((cache / "generated.c").is_file())
            caches.append(cache)
        self.assertNotEqual(caches[0], caches[1])

    def test_compiler_cache_symlinks_are_refused(self):
        raw = "QA_COMMAND nim c test.nim\n"
        outside = self.root / "outside"
        outside.mkdir()
        for relative in ("compiler-cache", "compiler-cache/0001"):
            with self.subTest(relative=relative):
                link = self.output / relative
                link.parent.mkdir(exist_ok=True)
                link.symlink_to(outside, target_is_directory=True)
                try:
                    with patch.object(campaign, "capture", return_value=raw), \
                         self.assertRaisesRegex(campaign.CampaignError, "symlink"):
                        campaign.test_inventory(self.checkout, self.output, self.env, 2)
                finally:
                    link.unlink()
        self.assertEqual(list(outside.iterdir()), [])

    def test_empty_duplicate_or_unproduced_inventory_fails(self):
        for raw in ("", "QA_COMMAND x\nQA_COMMAND x\n", "QA_COMMAND build/tests/old\n",
                    "QA_COMMAND nim c test.nim\nQA_COMMAND nim c test.nim\n"):
            with self.subTest(raw=raw), patch.object(campaign, "capture", return_value=raw):
                with self.assertRaises(campaign.CampaignError):
                    campaign.test_inventory(self.checkout, self.output, self.env, 2)

    def test_no_live_cli_path_is_exposed(self):
        with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit) as result:
            campaign.main(["--execute"])
        self.assertEqual(result.exception.code, 2)


if __name__ == "__main__":
    unittest.main()

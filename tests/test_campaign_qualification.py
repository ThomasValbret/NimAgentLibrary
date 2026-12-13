"""Qualification reuse with local Git repositories and synthetic native receipts.

No Nim compiler, provider or original native test is executed. The one refreshed
Python command runs a tiny independent fixture suite in the target checkout.
"""
import contextlib
import hashlib
import io
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts/qa"))
import campaign
import campaign_qualification as qualification


def write_json(path, value):
    path.write_text(json.dumps(value, sort_keys=True, indent=2) + "\n")


def snapshot(root):
    return {str(path.relative_to(root)): hashlib.sha256(path.read_bytes()).hexdigest()
            for path in root.rglob("*") if path.is_file() and not path.is_symlink()}


@unittest.skipUnless(os.name == "posix", "The campaign launcher currently targets POSIX")
class QualificationReuse(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="nimagent-qualification-test-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.repo = self.root / "target-sdk"
        self.repo.mkdir()
        self.env = {"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": str(self.root),
                    "NIMAGENT_OPENAI_API_KEY": "synthetic-must-be-filtered", "OPENAI_API_KEY": "synthetic-foreign"}
        self.versions = {"nim": "synthetic Nim Compiler 2.4.2", "nimble": "synthetic Nimble 0.26.2"}
        self.write(".gitignore", "build/\n__pycache__/\n")
        self.write("src/runtime.nim", "discard\n")
        self.write("config.nims", "# synthetic tool configuration\n")
        self.write("nimble.lock", "{}\n")
        self.write("deps/local.nim", "discard\n")
        self.write("tests/test_native.nim", "discard\n")
        self.write("nimagent.nimble", 'task test, "Native tests":\n  discard\n\ntask campaign, "Offline campaign":\n  discard\n\ntask examples, "Examples":\n  discard\n')
        self.write("tests/test_campaign_probe.py", '''import os
from pathlib import Path
import unittest

class CurrentControls(unittest.TestCase):
    def test_refreshed_controls(self):
        self.assertNotIn("NIMAGENT_OPENAI_API_KEY", os.environ)
        self.assertNotIn("OPENAI_API_KEY", os.environ)
        marker = Path("build/python-controls-runs")
        marker.parent.mkdir(exist_ok=True)
        marker.write_text(marker.read_text() + "run\\n" if marker.exists() else "run\\n")
''')
        self.git("init", "-q")
        self.source_revision = self.commit("source fixture")
        self.source = self.root / "historical-offline"
        self.source.mkdir(mode=0o700)
        self.source_sdk = self.source / "sdk"
        shutil.copytree(self.repo, self.source_sdk)
        self.make_evidence()
        self.write("docs/context-comparison.md", "Current campaign documentation.\n")
        self.write("scripts/qa/campaign_context.py", "# campaign-only fixture change\n")
        self.revision = self.commit("context infrastructure and documentation")
        self.output = self.root / "new-context-campaign"
        self.output.mkdir(mode=0o700)

    def write(self, name, text, repo=None):
        path = (repo or self.repo) / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        return path

    def git(self, *args, repo=None):
        env = {key: value for key, value in self.env.items() if not key.endswith("API_KEY")}
        return subprocess.check_output(["git", "-c", "core.hooksPath=/dev/null", *args],
                                       cwd=repo or self.repo, env=env, text=True,
                                       stderr=subprocess.DEVNULL).strip()

    def commit(self, message, repo=None):
        self.git("add", ".", repo=repo)
        self.git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "commit", "-qm", message,
                 repo=repo)
        return self.git("rev-parse", "HEAD", repo=repo)

    def inventory(self, evidence):
        commands = [{"id": f"{i:04d}",
                     "argv": ["nim", "c", "--nimcache:" + str(evidence / "compiler-cache" / f"{i:04d}"),
                              "--path:src", "-o:build/tests/native_" + str(i), "-r", "tests/native_" + str(i) + ".nim"],
                     "dependencies": [], "artifact": "build/tests/native_" + str(i)} for i in range(1, 148)]
        commands.append({"id": "0148", "argv": list(qualification.PYTHON_CONTROLS), "dependencies": [], "artifact": None})
        return commands

    def make_evidence(self):
        for directory in ("receipts", "logs"):
            (self.source / directory).mkdir(mode=0o700)
        (self.source / ".lock").touch(mode=0o600)
        write_json(self.source / "owner.json", {"protocol": campaign.PROTOCOL,
                   "repository": str(self.repo), "sdk_sha": self.source_revision})
        self.source_plan = {"protocol": campaign.PROTOCOL, "sdk_sha": self.source_revision,
                            "toolchain": self.versions,
                            "platform": {"system": platform.system(), "machine": platform.machine()},
                            "timeout_seconds": 10, "commands": self.inventory(self.source),
                            "paid_requests": 0, "live_enabled": False}
        write_json(self.source / "plan.json", self.source_plan)
        records = {}
        for job in self.source_plan["commands"]:
            log = self.source / "logs" / (job["id"] + ".log")
            log.write_text("Synthetic passed native evidence; no native command ran in this test.\n")
            record = dict(campaign.receipt_identity(self.source_plan, job), status="passed", returncode=0,
                          elapsed_seconds=0, log_sha256=campaign.file_hash(log))
            if job["artifact"]:
                record["artifact_sha256"] = "0" * 64
            write_json(self.source / "receipts" / (job["id"] + ".json"), record)
            records[job["id"]] = record
        campaign.write_summary(self.source_plan, self.source, records, source_clean=True)

    def reuse(self, *, source=None, versions=None, inventory=None):
        def fake_inventory(checkout, output, env, timeout):
            self.assertEqual(checkout, self.repo)
            self.assertEqual(output, self.output / "offline-reuse")
            self.assertNotIn("OPENAI_API_KEY", env)
            return self.inventory(output) if inventory is None else inventory
        with patch.object(campaign, "test_inventory", side_effect=fake_inventory), contextlib.redirect_stdout(io.StringIO()):
            return qualification.reuse_offline(self.repo, self.output, self.env, self.revision,
                                               versions or self.versions, source or self.source, 10, 5)

    def summary(self):
        return json.loads((self.output / "offline-reuse/summary.json").read_text())

    def assert_no_python_run(self):
        self.assertFalse((self.repo / "build/python-controls-runs").exists())

    def assert_refused_readonly(self, pattern):
        before = snapshot(self.source)
        with self.assertRaisesRegex(campaign.CampaignError, pattern):
            self.reuse()
        self.assertEqual(snapshot(self.source), before)
        self.assert_no_python_run()
        self.assertFalse(self.summary()["qualified"])

    def test_campaign_and_docs_only_reuse_is_explicit_and_source_immutable(self):
        before = snapshot(self.source)
        result = self.reuse()
        summary = self.summary()
        self.assertEqual(result, campaign.file_hash(self.output / "offline-reuse/summary.json"))
        self.assertTrue(summary["qualified"])
        self.assertFalse(summary["live_campaign_qualified"])
        self.assertTrue(summary["current_context_controls_required"])
        self.assertEqual(summary["source_receipts_verified"], 148)
        self.assertEqual(summary["native_commands_reused"], 147)
        self.assertEqual(summary["native_commands_executed"], 0)
        self.assertEqual(summary["test_commands_run"], [qualification.PYTHON_CONTROLS])
        self.assertEqual(summary["source_sdk_sha"], self.source_revision)
        self.assertEqual(summary["target_sdk_sha"], self.revision)
        self.assertEqual(summary["source_qualification_sha256"], campaign.file_hash(self.source / "summary.json"))
        self.assertEqual(summary["source_plan_sha256"], campaign.digest(self.source_plan))
        self.assertEqual(summary["paid_requests"], 0)
        self.assertNotIn("counts", summary)
        self.assertNotIn("receipts", summary)
        self.assertEqual(summary["changed_paths"], ["docs/context-comparison.md", "scripts/qa/campaign_context.py"])
        self.assertEqual((self.repo / "build/python-controls-runs").read_text(), "run\n")
        self.assertEqual(snapshot(self.source), before)
        # A second launch revalidates the old chain and its own Python receipt,
        # without silently running either set of tests again.
        self.assertEqual(self.reuse(), result)
        self.assertEqual((self.repo / "build/python-controls-runs").read_text(), "run\n")
        self.assertEqual(snapshot(self.source), before)

    def test_live_parent_and_offline_owner_pointing_to_live_sdk_are_supported(self):
        live = self.root / "historical-live"
        live.mkdir()
        moved = live / "offline"
        self.source.rename(moved)
        self.source = moved
        (moved / "sdk").rename(live / "sdk")
        self.source_sdk = live / "sdk"
        # Build a synthetic live/offline chain using its actual frozen paths.
        shutil.rmtree(moved / "receipts")
        shutil.rmtree(moved / "logs")
        self.make_evidence()
        write_json(moved / "owner.json", {"protocol": campaign.PROTOCOL,
                   "repository": str(self.source_sdk), "sdk_sha": self.source_revision})
        write_json(live / "plan.json", {"protocol": "nimagent-live-campaign/fixture"})
        before = snapshot(live)
        self.reuse(source=live)
        self.assertEqual(self.summary()["source_path"], str(moved))
        self.assertEqual(snapshot(live), before)

    def test_changed_historical_sdk_revision_is_refused(self):
        self.write("src/runtime.nim", "echo 2\n", self.source_sdk)
        self.commit("changed historical runtime", self.source_sdk)
        self.assert_refused_readonly("historical SDK checkout changed revision")

    def test_dirty_historical_sdk_is_refused(self):
        self.write("config.nims", "# dirty historical configuration\n", self.source_sdk)
        self.assert_refused_readonly("Commit or isolate source changes")

    def test_tampered_log_is_refused_without_rewriting_receipts(self):
        (self.source / "logs/0074.log").write_text("Modified evidence\n")
        self.assert_refused_readonly("test log is missing or modified")

    def test_running_receipt_is_not_repaired_or_replayed(self):
        path = self.source / "receipts/0148.json"
        record = json.loads(path.read_text())
        record.update(status="running", returncode=None, pid=None)
        write_json(path, record)
        self.assert_refused_readonly("historical command did not pass")

    def test_tampered_receipt_command_identity_is_refused(self):
        path = self.source / "receipts/0001.json"
        record = json.loads(path.read_text())
        record["command_sha256"] = "a" * 64
        write_json(path, record)
        self.assert_refused_readonly("receipt identity differs")

    def test_missing_receipt_and_symlink_log_are_refused(self):
        path = self.source / "receipts/0148.json"
        saved = path.read_bytes()
        path.unlink()
        self.assert_refused_readonly("receipts or logs are missing")
        path.write_bytes(saved)
        log = self.source / "logs/0148.log"
        log.unlink()
        log.symlink_to(self.source / "logs/0147.log")
        self.assert_refused_readonly("unsafe evidence file")

    def test_changed_toolchain_or_platform_is_refused(self):
        before = snapshot(self.source)
        with self.assertRaisesRegex(campaign.CampaignError, "toolchain, platform or timeout"):
            self.reuse(versions=dict(self.versions, nim="a different Nim"))
        self.assertEqual(snapshot(self.source), before)
        plan = dict(self.source_plan, platform={"system": "Different", "machine": "Different"})
        write_json(self.source / "plan.json", plan)
        self.assert_refused_readonly("toolchain, platform or timeout")

    def test_incomplete_or_paid_summary_cannot_be_reused(self):
        path = self.source / "summary.json"
        baseline = json.loads(path.read_text())
        for key, value in (("qualified", False), ("complete", False), ("source_clean", False),
                           ("paid_requests", 1), ("paid_requests", False), ("expected", 147)):
            with self.subTest(key=key, value=value):
                write_json(path, dict(baseline, **{key: value}))
                self.assert_refused_readonly("summary is incomplete or inconsistent")

    def test_changed_runtime_native_tests_config_or_deps_are_refused(self):
        for path in ("src/runtime.nim", "tests/test_native.nim", "config.nims", "nimble.lock", "deps/local.nim"):
            with self.subTest(path=path):
                self.write(path, "changed\n")
                self.revision = self.commit("disallowed change " + path)
                # Each attempted reuse has its own output identity.
                self.output = self.root / ("target-output-" + self.revision)
                self.output.mkdir(mode=0o700)
                self.assert_refused_readonly("SDK, native tests, configuration or dependencies changed")

    def test_nimble_campaign_task_only_change_is_accepted(self):
        path = self.repo / "nimagent.nimble"
        path.write_text(path.read_text().replace('"Offline campaign"', '"Offline or live context campaign"'))
        self.revision = self.commit("campaign description only")
        self.reuse()
        self.assertIn("nimagent.nimble", self.summary()["changed_paths"])

    def test_nimble_native_task_change_is_refused_even_if_inventory_mock_matches(self):
        path = self.repo / "nimagent.nimble"
        path.write_text(path.read_text().replace('task test, "Native tests":\n  discard',
                                                  'task test, "Native tests":\n  echo "changed"'))
        self.revision = self.commit("native task change")
        self.assert_refused_readonly("nimagent.nimble changed outside task campaign")

    def test_inventory_must_match_except_exact_owned_cache_relocation(self):
        for alteration in ("argument", "cache"):
            inventory = self.inventory(self.output / "offline-reuse")
            if alteration == "argument":
                inventory[0]["argv"].append("-d:differentTest")
            else:
                inventory[0]["argv"][2] = "--nimcache:/tmp/another-cache"
            before = snapshot(self.source)
            with self.subTest(alteration=alteration), self.assertRaises(campaign.CampaignError):
                self.reuse(inventory=inventory)
            self.assertEqual(snapshot(self.source), before)
            self.assert_no_python_run()

    def test_isolated_code_oracle_change_has_context_only_scope(self):
        self.write("examples/comparison/verify.py", "# only relevant to code campaigns\n")
        self.revision = self.commit("code oracle maintenance")
        self.reuse()
        self.assertIn("does not qualify the code oracle", self.summary()["scope"])

    def test_current_python_failure_preserves_historical_qualification(self):
        self.write("tests/test_campaign_probe.py", "raise RuntimeError('current controls must fail')\n")
        self.revision = self.commit("failing current campaign controls")
        before = snapshot(self.source)
        with self.assertRaisesRegex(campaign.CampaignError, "refreshed campaign Python controls failed"):
            self.reuse()
        self.assertEqual(snapshot(self.source), before)
        self.assertFalse(self.summary()["qualified"])
        refreshed = json.loads((self.output / "offline-reuse/python-controls/summary.json").read_text())
        self.assertEqual(refreshed["expected"], 1)
        self.assertEqual(refreshed["counts"], {"failed": 1})

    def test_later_source_tampering_invalidates_previous_derived_qualification(self):
        self.reuse()
        (self.source / "logs/0003.log").write_text("later tampering\n")
        before = snapshot(self.source)
        with self.assertRaisesRegex(campaign.CampaignError, "test log is missing or modified"):
            self.reuse()
        self.assertFalse(self.summary()["qualified"])
        self.assertEqual(snapshot(self.source), before)
        self.assertEqual((self.repo / "build/python-controls-runs").read_text(), "run\n")


if __name__ == "__main__":
    unittest.main()

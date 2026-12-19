"""Recovery regressions with synthetic qualified receipts and fake project keys.

No Nim test, HTTP server or provider is run. Existing controller receipt reuse
is exercised directly with subprocess execution forbidden.
"""
import contextlib
import hashlib
import importlib.util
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

sys.dont_write_bytecode = True
QA = Path(__file__).resolve().parents[1] / "scripts/qa"
sys.path.insert(0, str(QA))
import campaign_resume as resume


def write_json(path, value):
    path.write_text(json.dumps(value, indent=2, sort_keys=True) + "\n")


def snapshot(root):
    return {str(path.relative_to(root)): hashlib.sha256(path.read_bytes()).hexdigest()
            for path in root.rglob("*") if path.is_file() and not path.is_symlink()}


@unittest.skipUnless(os.name == "posix", "Original campaign is POSIX-only")
class QualifiedResume(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.seed_directory = tempfile.TemporaryDirectory(prefix="nimagent-resume-seed-")
        cls.seed = Path(cls.seed_directory.name) / "repo"
        qa = cls.seed / "scripts/qa"
        qa.mkdir(parents=True)
        for name in ("campaign.py", "campaign_live.py", "campaign_plan.py",
                     "campaign_credentials.py", "campaign_budget.py", "campaign_gateway.py"):
            shutil.copyfile(QA / name, qa / name)
        env = {"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": cls.seed_directory.name}
        def git(*args):
            return subprocess.check_output(["git", "-c", "core.hooksPath=/dev/null", *args],
                                           cwd=cls.seed, env=env, stderr=subprocess.DEVNULL, text=True).strip()
        git("init", "-q")
        git("add", "scripts")
        git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "commit", "-qm", "fixture")
        cls.revision = git("rev-parse", "HEAD")

    @classmethod
    def tearDownClass(cls):
        cls.seed_directory.cleanup()

    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix="nimagent-resume-test-")
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.repo = self.root / "operator"
        self.output = self.root / "existing-campaign"
        self.output.mkdir(mode=0o700)
        self.sdk = self.output / "sdk"
        shutil.copytree(self.seed, self.repo)
        shutil.copytree(self.seed, self.sdk)
        for relative in ("offline", "offline/receipts", "offline/logs", "stages", "stage-logs", "worker-bin"):
            (self.output / relative).mkdir(mode=0o700)
        for path in (self.output / ".lock", self.output / "offline/.lock"):
            path.touch(mode=0o600)
        (self.output / "worker-bin/campaign-worker").write_bytes(b"synthetic existing worker binary")
        (self.output / "worker-bin/nimagent-confine").write_bytes(b"synthetic existing oracle binary")
        self.key_file = self.root / "keys"
        self.key_file.write_text(
            "OtherProject\nOPENAI_API_KEY=foreign-before-secret\n\n"
            "NimAgentLibrary\nOPENAI_API_KEY=selected-openai-secret\n\n"
            "OLLAMA_API_KEY=selected-ollama-secret\n\n"
            "AnotherProject\nOPENAI_API_KEY=foreign-after-secret\n")
        self.key_file.chmod(0o600)
        self.env = {"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": str(self.root),
                    "NIMAGENT_OPENAI_API_KEY": "stale-scoped-secret",
                    "NIMAGENTLIBRARY_OPENAI_API_KEY": "conflicting-alias-secret",
                    "OPENAI_API_KEY": "foreign-global-secret", "OTHER_API_KEY": "unrelated-secret",
                    "HTTPS_PROXY": "http://proxy-user:proxy-secret@invalid", "LD_PRELOAD": "injected-loader",
                    "PYTHONPATH": "injected-python"}
        self.settings = {"version": "current", "providers": ["openai", "ollama"], "models": [],
            "provider_budgets_usd_micros": {"openai": 4000000, "ollama": 8000000},
            "repetitions": 2, "max_completion_tokens": 2048, "request_seconds": 60,
            "job_seconds": 900, "offline_timeout": 180, "remote": "origin", "publish_branch": "qa/live-campaigns"}
        self.make_evidence()

    def make_evidence(self, python=None):
        with resume.original_modules(self.repo) as api:
            self.api = api
            owner = {"protocol": api.plans.PROTOCOL, "repository": str(self.repo),
                     "operator_sha": self.revision, "sdk_sha": self.revision, "campaign_id": "same-existing-campaign",
                     "settings_sha256": api.plans.sha256(self.settings), "owned_paths": ["scratch", "compiler-cache", "worker-bin"]}
            write_json(self.output / "owner.json", owner)
            write_json(self.output / "settings.json", self.settings)
            catalogue = {"protocol": "nimagent-self-service-worker/1", "cases": [{"id": "code-fixture", "max_posts": 2}]}
            lanes = api.plans.lane_policies(self.settings["providers"], self.settings["models"],
                                          self.settings["provider_budgets_usd_micros"], self.settings["max_completion_tokens"])
            self.plan = api.plans.freeze_inputs(sdk_sha=self.revision, harness_sha=self.revision, version="current",
                catalogue=catalogue, lanes=lanes, repetitions=self.settings["repetitions"],
                budget_usd_micros=sum(self.settings["provider_budgets_usd_micros"].values()),
                request_seconds=self.settings["request_seconds"], job_seconds=self.settings["job_seconds"],
                toolchain={"nim": "synthetic Nim 2.4.2", "nimble": "synthetic Nimble"},
                binaries={"worker_sha256": api.offline.file_hash(self.output / "worker-bin/campaign-worker")},
                campaign_id=owner["campaign_id"], publication={"remote": self.settings["remote"], "branch": self.settings["publish_branch"]},
                provider_budgets=self.settings["provider_budgets_usd_micros"])
            self.plan["operator_sha"] = self.revision
            write_json(self.output / "plan.json", self.plan)
            offline = self.output / "offline"
            write_json(offline / "owner.json", {"protocol": api.offline.PROTOCOL,
                       "repository": str(self.sdk), "sdk_sha": self.revision})
            self.offline_plan = {"protocol": api.offline.PROTOCOL, "sdk_sha": self.revision,
                "toolchain": self.plan["toolchain"], "platform": {"system": platform.system(), "machine": platform.machine()},
                "timeout_seconds": self.settings["offline_timeout"], "paid_requests": 0, "live_enabled": False,
                "commands": [{"id": f"{i:04d}", "argv": ["never-launch-this-test", str(i)],
                              "dependencies": [], "artifact": None} for i in range(1, 149)]}
            write_json(offline / "plan.json", self.offline_plan)
            records = {}
            for job in self.offline_plan["commands"]:
                log = offline / "logs" / (job["id"] + ".log")
                log.write_text("Synthetic passed qualification evidence\n")
                record = dict(api.offline.receipt_identity(self.offline_plan, job), status="passed", returncode=0,
                              elapsed_seconds=0, log_sha256=api.offline.file_hash(log))
                write_json(offline / "receipts" / (job["id"] + ".json"), record)
                records[job["id"]] = record
            api.offline.write_summary(self.offline_plan, offline, records, source_clean=True)
            self.stage_argv = resume.stage_commands(self.output, catalogue, python or sys.executable)
            for name, argv in self.stage_argv.items():
                log = self.output / "stage-logs" / (name + ".log")
                log.write_text("Synthetic passed preflight evidence\n")
                record = {"stage": name, "command_sha256": api.plans.sha256(argv), "cwd": str(self.sdk),
                          "status": "passed", "returncode": 0, "elapsed_seconds": 0, "log_sha256": api.offline.file_hash(log)}
                if name in {"compile-worker", "compile-confinement"}:
                    binary = "campaign-worker" if name == "compile-worker" else "nimagent-confine"
                    record["artifact_sha256"] = api.offline.file_hash(self.output / "worker-bin" / binary)
                write_json(self.output / "stages" / (name + ".json"), record)
            write_json(self.output / "historical-rescore-v2.json", {"synthetic": True, "paid_requests": 0})
            write_json(self.output / "preflight.json", {
                "plan_sha256": api.plans.sha256(self.plan), "offline_summary_sha256": api.offline.file_hash(offline / "summary.json"),
                "oracles_passed": True, "historical_offline_summary_sha256": None,
                "historical_rescore_sha256": api.offline.file_hash(self.output / "historical-rescore-v2.json"),
                "oracle_binary_sha256": api.offline.file_hash(self.output / "worker-bin/nimagent-confine"), "paid_requests": 0})
            authorization = {"protocol": api.plans.PROTOCOL, "plan_sha256": api.plans.sha256(self.plan),
                             "provider_budgets_usd_micros": self.plan["provider_budgets_usd_micros"],
                             "budget_usd_micros": self.plan["budget_usd_micros"], "max_posts": self.plan["max_posts"]}
            write_json(self.output / "authorization.json", authorization)
            # A real SQLite ledger with a durable reservation, but no HTTP request.
            spec = importlib.util.spec_from_file_location("fixture_budget", self.repo / "scripts/qa/campaign_budget.py")
            budget = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(budget)
            path = self.output / "budget.sqlite3"
            if path.exists():
                path.unlink()
            ledger = budget.Ledger(path, self.plan, api.plans.sha256(authorization))
            ledger.reserve(self.plan["jobs"][0]["id"], 1, "d" * 64)

    def prepare(self, **kwargs):
        return resume.prepare_resume(self.repo, self.output, self.key_file, environ=self.env, **kwargs)

    @contextlib.contextmanager
    def adapter_fixture(self):
        # Both sides of this synthetic fixture use current code. Production
        # pins remain unchanged: the historical metadata-only adapter must NOT
        # accept the new paid transport just because this test moved forward.
        value = hashlib.sha256((self.repo / "scripts/qa/campaign_gateway.py").read_bytes()).hexdigest()
        companion = hashlib.sha256((QA / "campaign_gateway.py").read_bytes()).hexdigest()
        with patch.object(resume, "LEGACY_GATEWAY_SHA256", value), \
             patch.object(resume, "CLOUD_GATEWAY_SHA256", companion):
            yield

    def test_existing_evidence_ledger_and_sources_are_byte_identical(self):
        before = snapshot(self.root)
        invocation = self.prepare()
        self.assertEqual(snapshot(self.root), before)
        self.assertEqual(invocation.receipts, 148)
        self.assertEqual(invocation.stages, 5)
        self.assertEqual(invocation.argv[1], str(self.repo / "scripts/qa/campaign.py"))
        self.assertEqual(invocation.argv[invocation.argv.index("--output") + 1], str(self.output))
        self.assertNotIn("--new", invocation.argv)
        self.assertNotIn("--authorize-plan", invocation.argv)
        self.assertFalse(any(self.repo.rglob("__pycache__")))
        self.assertFalse(any(self.sdk.rglob("__pycache__")))

    def test_real_original_controller_reuses_receipts_without_launching_tests(self):
        invocation = self.prepare()
        output = io.StringIO()
        with resume.original_modules(self.repo) as api, contextlib.redirect_stdout(output), \
             patch.object(api.offline, "run_process", side_effect=AssertionError("A test was launched")) as launch:
            for name, argv in resume.stage_commands(self.output, self.plan["catalogue"], invocation.argv[0]).items():
                binary = {"compile-worker": "campaign-worker", "compile-confinement": "nimagent-confine"}.get(name)
                api.live.stage(self.output, name, argv, cwd=self.sdk, env={}, timeout=1,
                               artifact=self.output / "worker-bin" / binary if binary else None)
            code = api.offline.run_tests(self.offline_plan, self.sdk, self.output / "offline", {}, source_check=lambda: True)
            self.assertEqual(code, 0)
            launch.assert_not_called()
        self.assertEqual(output.getvalue().count(" passed: "), 148)
        self.assertNotIn("secret", output.getvalue())

    def test_settings_round_trip_real_parser_preserves_int_and_float_hashes(self):
        observed = []
        for explicit_floats in (False, True):
            if explicit_floats:
                self.settings.update(offline_timeout=180.0, job_seconds=900.0,
                    models=["openai:gpt-4.1-mini-2025-04-14", "ollama:gpt-oss:120b"],
                    provider_budgets_usd_micros={"openai": 3125001, "ollama": 7250000},
                    repetitions=3, max_completion_tokens=1024, request_seconds=37,
                    remote="frozen-remote", publish_branch="qa/frozen-existing")
                self.make_evidence()
            invocation = self.prepare()
            with resume.original_modules(self.repo) as api:
                collected = []
                old_umask = os.umask(0o077)
                try:
                    with patch.object(api.live, "main", side_effect=lambda args: collected.append(args) or 0):
                        self.assertEqual(api.offline.main(invocation.argv[2:]), 0)
                finally:
                    os.umask(old_umask)
                parsed = api.live.settings_from_args(collected[0])
                expected_hash = api.plans.sha256(self.settings)
                self.assertEqual(api.plans.sha256(parsed), expected_hash)
                self.assertEqual(collected[0].output, self.output)
                self.assertFalse(collected[0].new)
                self.assertIsNone(collected[0].authorize_plan)
                observed.append(expected_hash)
        self.assertNotEqual(*observed)

    def test_shared_source_accepts_only_exact_project_without_changing_metadata(self):
        self.key_file.chmod(0o644)
        if os.geteuid() == 0:
            os.chown(self.key_file, 65534, 65534)
        before = self.key_file.stat()
        content = self.key_file.read_bytes()
        invocation = self.prepare()
        compatible = self.prepare(allow_shared=True)
        self.assertEqual(invocation.environment, compatible.environment)
        self.assertEqual(invocation.argv, compatible.argv)
        after = self.key_file.stat()
        self.assertEqual((before.st_uid, before.st_gid, before.st_mode), (after.st_uid, after.st_gid, after.st_mode))
        self.assertEqual(self.key_file.read_bytes(), content)
        self.assertEqual({key: value for key, value in invocation.environment.items() if "API_KEY" in key},
                         {"NIMAGENT_OPENAI_API_KEY": "selected-openai-secret",
                          "NIMAGENT_OLLAMA_API_KEY": "selected-ollama-secret"})
        for name in ("HTTPS_PROXY", "LD_PRELOAD", "PYTHONPATH"):
            self.assertNotIn(name, invocation.environment)
        self.assertNotIn("secret", repr(invocation))

    def test_only_selected_provider_is_exported(self):
        self.settings["providers"] = ["ollama"]
        self.settings["provider_budgets_usd_micros"] = {"ollama": 8000000}
        self.make_evidence()
        invocation = self.prepare(allow_shared=True)
        self.assertEqual({key for key in invocation.environment if "API_KEY" in key}, {"NIMAGENT_OLLAMA_API_KEY"})

    def test_invalid_key_refuses_before_evidence_work_and_never_exposes_values(self):
        self.key_file.write_text('nimagent\nOPENAI_API_KEY="unterminated-selected-secret\n')
        with patch.object(resume, "verify_evidence", side_effect=AssertionError("Long verification started")) as verify:
            with self.assertRaises(resume.ResumeError) as error:
                self.prepare(allow_shared=True)
            verify.assert_not_called()
        self.assertNotIn("selected-secret", str(error.exception))
        self.assertIn("Unterminated", str(error.exception))

    def test_shared_override_retains_regular_nofollow_and_size_guards(self):
        source = self.root / "original-keys"
        self.key_file.rename(source)
        self.key_file.symlink_to(source)
        with self.assertRaises(resume.ResumeError):
            self.prepare(allow_shared=True)
        self.key_file.unlink()
        os.mkfifo(self.key_file)
        with self.assertRaisesRegex(resume.ResumeError, "regular"):
            self.prepare(allow_shared=True)
        self.key_file.unlink()
        self.key_file.write_bytes(b"x" * (1024 * 1024 + 1))
        with self.assertRaisesRegex(resume.ResumeError, "size limit"):
            self.prepare(allow_shared=True)

    def test_missing_tampered_and_running_receipts_refuse_without_repair(self):
        path = self.output / "offline/receipts/0103.json"
        original = path.read_bytes()
        for mutation in ("missing", "identity", "running", "failed", "log"):
            path.write_bytes(original)
            log = self.output / "offline/logs/0103.log"
            original_log = log.read_bytes()
            if mutation == "missing":
                path.unlink()
            elif mutation == "log":
                log.write_text("changed log")
            else:
                record = json.loads(original)
                if mutation == "identity":
                    record["command_sha256"] = "0" * 64
                else:
                    record.update(status=mutation, returncode=None if mutation == "running" else 1)
                write_json(path, record)
            before = snapshot(self.output)
            with self.subTest(mutation=mutation), self.assertRaises(resume.ResumeError):
                self.prepare()
            self.assertEqual(snapshot(self.output), before)
            log.write_bytes(original_log)

    def test_preflight_link_binary_and_python_stages_must_match(self):
        for relative in ("preflight.json", "worker-bin/campaign-worker", "stages/oracle-controls.json"):
            path = self.output / relative
            original = path.read_bytes()
            if relative == "worker-bin/campaign-worker":
                path.write_bytes(b"changed binary")
            else:
                record = json.loads(original)
                record["offline_summary_sha256" if relative == "preflight.json" else "command_sha256"] = "0" * 64
                write_json(path, record)
            before = snapshot(self.output)
            with self.subTest(relative=relative), self.assertRaises(resume.ResumeError):
                self.prepare(python=Path(sys.executable))
            self.assertEqual(snapshot(self.output), before)
            path.write_bytes(original)

    def test_exact_available_symlink_alias_is_retained_and_wrong_alias_refuses(self):
        alias = self.root / "original-python"
        alias.symlink_to(sys.executable)
        self.make_evidence(python=str(alias))
        with self.assertRaisesRegex(resume.ResumeError, "No available Python"):
            self.prepare(python=Path(sys.executable))
        invocation = self.prepare(python=alias)
        self.assertEqual(invocation.argv[0], str(alias))
        alias.unlink()
        with self.assertRaisesRegex(resume.ResumeError, "No available Python"):
            self.prepare(python=alias)

    def test_uncommon_installation_is_found_by_names_only_fallback(self):
        installation = self.root / "custom-install/bin"
        installation.mkdir(parents=True)
        alias = installation / "python3"
        alias.symlink_to(sys.executable)
        # Restrict unrelated roots in this deterministic filesystem-search test;
        # /tmp traversal is real, including the arbitrary installation folder.
        real_scan = os.scandir
        def scan(path):
            path = Path(path)
            if path == self.root.parent:
                return real_scan(self.root)
            if path == self.root or self.root in path.parents:
                return real_scan(path)
            raise FileNotFoundError
        with patch.object(resume.os, "scandir", side_effect=scan), \
             patch.object(resume.subprocess, "run", side_effect=AssertionError("Discovery executed a file")):
            candidates = list(resume.python_candidates(self.repo, {"PATH": "", "HOME": str(self.root / "empty-home")}, seconds=2))
        self.assertIn(str(alias), candidates)

    def test_missing_or_empty_existing_ledger_never_creates_a_new_budget(self):
        (self.output / "receipts").mkdir()
        write_json(self.output / "receipts/00001.json", {"synthetic_live_activity": True})
        ledger = self.output / "budget.sqlite3"
        for missing in (True, False):
            if ledger.exists():
                ledger.unlink()
            if not missing:
                ledger.touch()
            before = snapshot(self.output)
            with self.subTest(missing=missing), self.assertRaisesRegex(resume.ResumeError, "budget"):
                self.prepare()
            self.assertEqual(snapshot(self.output), before)

    def test_first_live_start_keeps_budget_absent_until_original_controller(self):
        (self.output / "budget.sqlite3").unlink()
        (self.output / "authorization.json").unlink()
        self.prepare()
        self.assertFalse((self.output / "budget.sqlite3").exists())
        self.assertFalse((self.output / "authorization.json").exists())

    def test_wrong_head_or_dirty_original_refuses_unchanged(self):
        source = self.repo / "scripts/qa/campaign.py"
        original = source.read_bytes()
        source.write_bytes(original + b"\n# local edit\n")
        before = snapshot(self.output)
        with self.assertRaisesRegex(resume.ResumeError, "clean"):
            self.prepare()
        self.assertEqual(snapshot(self.output), before)
        source.write_bytes(original)
        owner_path = self.output / "owner.json"
        owner = json.loads(owner_path.read_text())
        owner["operator_sha"] = "0" * 40
        write_json(owner_path, owner)
        before = snapshot(self.output)
        with self.assertRaisesRegex(resume.ResumeError, "ownership"):
            self.prepare()
        self.assertEqual(snapshot(self.output), before)

    def test_cli_check_only_and_exec_handoff_do_not_log_keys(self):
        argv = ["--repo", str(self.repo), "--output", str(self.output), "--key-file", str(self.key_file),
                "--allow-shared-key-file", "--python", sys.executable]
        self.key_file.chmod(0o644)
        for check in (True, False):
            stdout, stderr = io.StringIO(), io.StringIO()
            before = snapshot(self.root)
            with patch.dict(os.environ, self.env, clear=True), patch.object(resume.os, "execve") as execute, \
                 contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
                self.assertEqual(resume.main(argv + (["--check-only"] if check else [])), 0)
            self.assertEqual(snapshot(self.root), before)
            self.assertNotIn("secret", stdout.getvalue() + stderr.getvalue())
            self.assertIn("148/148", stdout.getvalue())
            if check:
                execute.assert_not_called()
            else:
                execute.assert_called_once()
                executable, command, env = execute.call_args.args
                self.assertEqual(executable, command[0])
                self.assertEqual(env["NIMAGENT_OPENAI_API_KEY"], "selected-openai-secret")
                self.assertIn("re-read receipts", stdout.getvalue())

    def test_cloud_adapter_preparation_is_read_only_and_exactly_scoped(self):
        before = snapshot(self.root)
        with self.adapter_fixture():
            invocation = self.prepare(ollama_cloud_digests=True)
        self.assertEqual(snapshot(self.root), before)
        self.assertEqual(invocation.adapter["plan_sha256"], self.api.plans.sha256(self.plan))
        self.assertEqual(invocation.adapter["original_operator_sha"], self.revision)
        self.assertEqual(invocation.adapter["inference_transport"], "original")
        self.assertEqual(invocation.adapter["adapter_gateway_sha256"],
                         hashlib.sha256((QA / "campaign_gateway.py").read_bytes()).hexdigest())
        self.assertNotIn("secret", json.dumps(invocation.adapter))
        self.assertFalse((self.output / resume.CLOUD_ADAPTER_RECEIPT).exists())

    def test_cloud_adapter_rejects_unreviewed_original_and_companion_sources(self):
        before = snapshot(self.root)
        with self.assertRaisesRegex(resume.ResumeError, "original gateway"):
            self.prepare(ollama_cloud_digests=True)
        with self.adapter_fixture(), patch.object(resume, "CLOUD_GATEWAY_SHA256", "0" * 64):
            with self.assertRaisesRegex(resume.ResumeError, "companion gateway"):
                self.prepare(ollama_cloud_digests=True)
        self.assertEqual(snapshot(self.root), before)
        self.assertIsNone(self.prepare().adapter)

    def test_cloud_adapter_cli_check_only_and_reexec_preserve_original_python(self):
        argv = ["--repo", str(self.repo), "--output", str(self.output), "--key-file", str(self.key_file),
                "--python", sys.executable, "--ollama-cloud-digests"]
        for check in (True, False):
            before = snapshot(self.root)
            with self.adapter_fixture(), patch.dict(os.environ, self.env, clear=True), \
                 patch.object(resume.os, "execve") as execute, contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(resume.main(argv + (["--check-only"] if check else [])), 0)
            self.assertEqual(snapshot(self.root), before)
            if check:
                execute.assert_not_called()
            else:
                executable, command, env = execute.call_args.args
                self.assertEqual(executable, sys.executable)
                self.assertEqual(command[:3], [sys.executable, str(Path(resume.__file__).resolve()),
                                              "--_ollama-cloud-bootstrap"])
                payload = json.loads(command[3])
                self.assertEqual(payload["argv"][0], sys.executable)
                self.assertEqual(payload["argv"][1], str(self.repo / "scripts/qa/campaign.py"))
                self.assertNotIn("secret", command[3])
                self.assertEqual(env["NIMAGENT_OLLAMA_API_KEY"], "selected-ollama-secret")

    def test_cloud_adapter_changes_only_cloud_preflight_not_paid_gateway(self):
        calls = []
        original_gateway = object()
        original = resume.SimpleNamespace(Gateway=original_gateway,
            preflight_availability=lambda *args: calls.append(("original", args)) or "original")
        fixed = resume.SimpleNamespace(Gateway=object(),
            preflight_availability=lambda *args: calls.append(("fixed", args)) or "fixed")
        resume.install_cloud_preflight(original, fixed)
        for protocol, endpoint, expected in (
                ("ollama_chat", "https://ollama.com/api", "fixed"),
                ("openai_chat", "https://api.openai.com/v1", "original"),
                ("ollama_chat", "http://localhost:11434/api", "original")):
            lane = {"protocol": protocol, "base_url": endpoint}
            self.assertEqual(original.preflight_availability(lane, "fake-key", 7, "transport"), expected)
            self.assertEqual(calls[-1], (expected, (lane, "fake-key", 7, "transport")))
        self.assertIs(original.Gateway, original_gateway)

    def test_cloud_bootstrap_retains_controller_identity_and_all_existing_evidence(self):
        with self.adapter_fixture():
            invocation = self.prepare(ollama_cloud_digests=True)
            before = snapshot(self.root)
            def controller(path, run_name):
                self.assertEqual(path, str(self.repo / "scripts/qa/campaign.py"))
                self.assertEqual(run_name, "__main__")
                self.assertEqual(sys.argv, invocation.argv[1:])
                self.assertNotIn("campaign", sys.modules)
                self.assertNotIn("campaign_live", sys.modules)
                gateway = sys.modules["campaign_gateway"]
                self.assertEqual(gateway.__file__, str(self.repo / "scripts/qa/campaign_gateway.py"))
                self.assertEqual(gateway.Gateway.__module__, "campaign_gateway")
                lane = next(row for row in self.plan["lanes"] if row["model"] == "gpt-oss:120b")
                calls = []
                def transport(method, url, headers, body, timeout):
                    calls.append((method, url, body))
                    return 200, json.dumps({"models": [{"name": lane["model"], "digest": "d98fe6ba01e6"}]}).encode()
                result = gateway.preflight_availability(lane, "synthetic-key", _transport=transport)
                self.assertEqual(result["model_digest"], "d98fe6ba01e6")
                self.assertEqual(result["digest_format"], "catalogue_id_12")
                self.assertTrue(result["available"])
                self.assertEqual(calls, [("GET", "https://ollama.com/api/tags", None)])
            payload = {"argv": invocation.argv, "adapter": invocation.adapter}
            with patch.dict(os.environ, invocation.environment, clear=True), \
                 patch.object(resume, "clean_revision", wraps=resume.clean_revision) as git_probe, \
                 patch.object(resume.runpy, "run_path", side_effect=controller) as run, \
                 contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(resume.run_adapter_controller(payload), 0)
                run.assert_called_once()
                self.assertEqual(set(git_probe.call_args.args[1]) - {"PATH", "HOME", "LANG", "LC_ALL"}, set())
            receipt = self.output / resume.CLOUD_ADAPTER_RECEIPT
            self.assertEqual(json.loads(receipt.read_text()), invocation.adapter)
            self.assertEqual(receipt.stat().st_mode & 0o777, 0o600)
            after = snapshot(self.root)
            self.assertEqual({name: value for name, value in after.items()
                              if name != str(receipt.relative_to(self.root))}, before)
            with patch.object(resume.runpy, "run_path"), contextlib.redirect_stdout(io.StringIO()):
                resume.run_adapter_controller(payload)
            self.assertEqual(snapshot(self.root), after)

    def test_cloud_bootstrap_real_python_alias_runs_original_controller_entry(self):
        bundle = self.root / "external-helper"
        bundle.mkdir()
        helper = bundle / "campaign_resume.py"
        source = Path(resume.__file__).read_text()
        fixture_hash = hashlib.sha256((self.repo / "scripts/qa/campaign_gateway.py").read_bytes()).hexdigest()
        # Pin the synthetic repository's gateway in this isolated test bundle.
        helper.write_text(source.replace(resume.LEGACY_GATEWAY_SHA256, fixture_hash)
                                .replace(resume.CLOUD_GATEWAY_SHA256, fixture_hash))
        shutil.copyfile(QA / "campaign_gateway.py", bundle / "campaign_gateway.py")
        spec = importlib.util.spec_from_file_location("fixture_cloud_resume", helper)
        module = importlib.util.module_from_spec(spec)
        sys.modules[spec.name] = module
        self.addCleanup(sys.modules.pop, spec.name, None)
        spec.loader.exec_module(module)
        alias = self.root / "saved-python"
        alias.symlink_to(sys.executable)
        self.make_evidence(python=str(alias))
        invocation = module.prepare_resume(self.repo, self.output, self.key_file,
            python=alias, environ=self.env, ollama_cloud_digests=True)
        payload = {"argv": [*invocation.argv, "--help"], "adapter": invocation.adapter}
        before = snapshot(self.root)
        result = subprocess.run([str(alias), str(helper), "--_ollama-cloud-bootstrap", json.dumps(payload)],
            env=invocation.environment, capture_output=True, text=True, timeout=10, check=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("usage: campaign.py", result.stdout)
        self.assertIn("original inference gateway retained", result.stdout)
        self.assertNotIn("secret", result.stdout + result.stderr)
        receipt = self.output / resume.CLOUD_ADAPTER_RECEIPT
        after = snapshot(self.root)
        self.assertEqual({name: value for name, value in after.items()
                          if name != str(receipt.relative_to(self.root))}, before)

    def test_cloud_bootstrap_refuses_identity_plan_and_provenance_drift_without_writes(self):
        with self.adapter_fixture():
            invocation = self.prepare(ollama_cloud_digests=True)
            for change in ("python", "plan", "provenance"):
                payload = json.loads(json.dumps({"argv": invocation.argv, "adapter": invocation.adapter}))
                if change == "python":
                    payload["argv"][0] = "/wrong/python"
                elif change == "plan":
                    payload["adapter"]["plan_sha256"] = "0" * 64
                else:
                    write_json(self.output / resume.CLOUD_ADAPTER_RECEIPT, {"unexpected": True})
                before = snapshot(self.root)
                with self.subTest(change=change), patch.object(resume.runpy, "run_path") as run:
                    with self.assertRaises(resume.ResumeError):
                        resume.run_adapter_controller(payload)
                    run.assert_not_called()
                self.assertEqual(snapshot(self.root), before)


if __name__ == "__main__":
    unittest.main()

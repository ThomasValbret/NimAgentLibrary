"""Publication and cleanup receipts against local Git fixtures; no model calls."""

import copy
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts/qa"))
import campaign_publication as publication


@unittest.skipUnless(os.name == "posix", "The campaign operator targets Linux/POSIX")
class CampaignPublicationTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="nimagent-publication-test-")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.home = self.root / "home"
        self.home.mkdir(mode=0o700)
        self.environment = mock.patch.dict(os.environ, {"HOME": str(self.home)}, clear=False)
        self.environment.start()
        self.addCleanup(self.environment.stop)
        self.repo = self.root / "source"
        self.repo.mkdir()
        self.remote = self.root / "results.git"
        self.git(self.repo, "init", "-b", "main")
        (self.repo / "source.txt").write_text("source remains unchanged\n")
        self.git(self.repo, "add", "source.txt")
        self.git(self.repo, "commit", "-m", "Fixture source")
        self.source_head = self.git(self.repo, "rev-parse", "HEAD").strip()
        self.git(self.root, "init", "--bare", "--initial-branch=main", str(self.remote))
        self.git(self.repo, "remote", "add", "origin", str(self.remote))
        self.git(self.repo, "push", "origin", "main")
        self.output = self.new_output("campaign-one")
        self.plan = {
            "protocol": "nimagent-live-campaign/1", "campaign_id": "campaign-one",
            "sdk_sha": "a" * 40, "harness_sha": "b" * 40, "version": "active-v1",
            "toolchain": {"nim": "2.4.2", "python": "3.12"},
            "catalogue_sha256": "c" * 64, "preflight_summary_sha256": "d" * 64,
            "oracle_version": "self-service-oracles/1", "budget_usd_micros": 100,
            "max_posts": 2, "lanes": [{"id": "openai-fixture", "provider": "openai",
                "protocol": "openai-compatible", "base_url": "https://example.invalid/v1",
                "model": "fixture-model", "context_tokens_bound": 100, "max_completion_tokens": 30,
                "input_usd_micros_per_million": 10, "output_usd_micros_per_million": 20,
                "budget_usd_micros": 100, "max_posts": 2}],
            "jobs": [{"id": "job-1", "lane_id": "openai-fixture", "case_id": "coding",
                      "architecture": "react", "repetition": 1, "max_posts": 2}],
        }
        configuration = {"model": "react", "cognition": False, "methods": [], "review": False,
                         "metacognition": False, "compute": False, "computeRegistered": False,
                         "finalization": False, "postures": False}
        self.receipts = [{"id": "receipt-1", "job_id": "job-1", "status": "passed", "failure_class": "none",
            "content_pass": True, "format_pass": True, "completion_pass": True, "authority_pass": True,
            "oracle_version": "self-service-oracles/1", "configured_before": [configuration],
            "configured_after": [configuration], "effective_configuration": configuration,
            "metrics": {"provider_posts": 1, "inferences": 1, "tool_calls": 2, "input_tokens": 5,
                "output_tokens": 7, "reported_total_tokens": None, "derived_total_tokens": 12,
                "usage_complete": True, "elapsed_ms": 4, "processes": 1},
            "receipt_sha256": "e" * 64, "elapsed_seconds": 0.004}]

    def git(self, repo, *args):
        env = publication.sanitized_environment()
        completed = subprocess.run(["git", "-c", "user.name=Publication fixture", "-c",
            "user.email=fixture@example.invalid", "-c", "commit.gpgsign=false", *args],
            cwd=repo, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=20)
        self.assertEqual(completed.returncode, 0, completed.stderr.decode(errors="replace"))
        return completed.stdout.decode()

    def new_output(self, campaign_id):
        output = self.root / (campaign_id + "-output")
        output.mkdir(mode=0o700)
        self.write_json(output / "owner.json", {"protocol": publication.OWNER_PROTOCOL,
            "campaign_id": campaign_id, "repository": str(self.repo), "sdk_sha": "a" * 40,
            "owned_paths": ["scratch", "compiler-cache", "worker-bin"]})
        for name in ("scratch", "compiler-cache", "worker-bin", "logs", "receipts", "unrelated"):
            (output / name).mkdir(mode=0o700)
            (output / name / "witness").write_text("retain unless registered disposable\n")
        self.write_json(output / "ledger.json", {"durable": True})
        return output

    @staticmethod
    def write_json(path, value):
        path.write_text(json.dumps(value))
        path.chmod(0o600)

    def budget(self, plan=None, status="settled"):
        plan = self.plan if plan is None else plan
        return {"summary": {"protocol": "nimagent-campaign-budget/1", "campaign_id": plan["campaign_id"],
            "plan_sha256": publication._digest(plan), "authorization_sha256": "f" * 64,
            "budget_usd_micros": 100, "max_posts": 2, "reserved_posts": 1,
            "accounted_usd_micros": 10, "remaining_usd_micros": 90, "counts": {status: 1},
            "cleanup_allowed": status == "settled", "unresolved_attempt_ids": [] if status == "settled" else ["attempt-1"],
            "lanes": [{"lane_id": "openai-fixture", "budget_usd_micros": 100, "max_posts": 2,
                "reserved_posts": 1, "accounted_usd_micros": 10, "remaining_usd_micros": 90, "auth_failed": status == "auth_failed"}]},
            "attempts": [{"attempt_id": "attempt-1", "job_id": "job-1", "lane_id": "openai-fixture",
                "ordinal": 1, "request_sha256": "1" * 64, "status": status,
                "reserved_usd_micros": 10, "charged_usd_micros": 10, "accounted_usd_micros": 10,
                "http_status": 200, "response_id": "response-fixture", "prompt_tokens": 5,
                "completion_tokens": 7, "total_tokens": 12, "usage_reported": True, "reason": "none"}]}

    def prepare(self, plan=None, receipts=None, budget=None, secrets=(), output=None):
        plan = self.plan if plan is None else plan
        return publication.prepare_public_bundle(output or self.output, plan,
            self.receipts if receipts is None else receipts, self.budget(plan) if budget is None else budget, secrets)

    def publish(self, bundle=None):
        return publication.publish_bundle(bundle or self.prepare(), self.repo, "origin", "qa/live-campaigns")

    def test_projection_is_allowlisted_at_every_public_level(self):
        secret = "fictional-nonstandard-private-value"
        plan = copy.deepcopy(self.plan)
        plan["prompt"] = secret
        plan["lanes"][0]["api_key"] = secret
        plan["jobs"][0]["source_files"] = [secret]
        plan["toolchain"]["environment"] = {"OPENAI_API_KEY": secret}
        receipts = copy.deepcopy(self.receipts)
        receipts[0]["raw_response"] = secret
        receipts[0]["metrics"]["prompt"] = secret
        receipts[0]["configured_before"][0]["private_context"] = secret
        budget = self.budget(plan)
        budget["summary"]["headers"] = {"Authorization": secret}
        budget["attempts"][0]["body"] = secret
        bundle = self.prepare(plan=plan, receipts=receipts, budget=budget, secrets=[secret])
        content = b"".join(path.read_bytes() for path in Path(bundle["bundle_dir"]).iterdir())
        self.assertNotIn(secret.encode(), content)
        self.assertNotIn(b"raw_response", content)
        self.assertNotIn(b"source_files", content)
        public = json.loads((Path(bundle["bundle_dir"]) / "receipts.json").read_bytes())["receipts"][0]
        self.assertEqual(public["configured_before"][0]["model"], "react")
        self.assertEqual(public["metrics"]["derived_total_tokens"], 12)
        self.assertTrue(public["authority_pass"])

    def test_actual_secret_scan_precedes_json_escaping_and_does_not_echo(self):
        secret = 'fixture-quoted-"-secret'
        plan = copy.deepcopy(self.plan)
        plan["toolchain"]["nim"] = "version " + secret
        with self.assertRaises(publication.PublicationError) as failure:
            self.prepare(plan=plan, secrets=[secret])
        self.assertNotIn(secret, str(failure.exception))
        self.assertFalse((self.output / "publication").exists())

    def test_generic_credential_patterns_block_even_without_actual_secret(self):
        for secret in ("sk-" + "x" * 32, "ghp_" + "x" * 30, "Bearer sample", "OPENAI_API_KEY=fake"):
            with self.subTest(kind=secret.split("-")[0]):
                plan = copy.deepcopy(self.plan)
                plan["toolchain"]["nim"] = secret
                with self.assertRaises(publication.PublicationError):
                    self.prepare(plan=plan)
        self.assertFalse((self.output / "publication").exists())

    def test_private_handle_and_public_files_are_idempotent_and_private(self):
        first = self.prepare()
        paths = list(Path(first["bundle_dir"]).iterdir())
        before = {path.name: (path.read_bytes(), path.stat().st_mtime_ns) for path in paths}
        self.assertEqual(self.prepare(), first)
        self.assertEqual(before, {path.name: (path.read_bytes(), path.stat().st_mtime_ns) for path in paths})
        for path in paths:
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)
        self.assertEqual(Path(first["bundle_dir"]).stat().st_mode & 0o777, 0o700)

    def test_publish_only_loads_scanned_bytes_without_loading_credentials(self):
        bundle = self.prepare(secrets=["fictional-project-only-key"])
        import campaign_credentials
        with mock.patch.object(campaign_credentials, "_read_private_file", side_effect=AssertionError("credential read")):
            loaded = publication.load_public_bundle(self.output)
            self.assertEqual(loaded, bundle)
            self.assertTrue(self.publish(loaded)["verified"])
        scan = self.output / "publication/scan.json"
        record = json.loads(scan.read_text())
        record["manifest_sha256"] = "0" * 64
        self.write_json(scan, record)
        with self.assertRaises(publication.PublicationError):
            publication.load_public_bundle(self.output)

    def test_provider_budgets_and_nullable_blocked_metrics_are_preserved(self):
        plan = copy.deepcopy(self.plan)
        plan["provider_budgets_usd_micros"] = {"openai": 100, "ollama": 0, "unknown": "private"}
        plan["lanes"][0].update(model_digest=None, digest_reported=False, reasoning_effort=None, service_tier=None)
        receipts = copy.deepcopy(self.receipts)
        receipts[0].update(status="blocked", failure_class="prerequisite", effective_configuration=None,
                           configured_before=[], configured_after=[])
        receipts[0]["metrics"]["input_tokens"] = None
        budget = self.budget(plan)
        budget["summary"]["providers"] = [{"provider": "openai", "budget_usd_micros": 100,
            "reserved_posts": 1, "accounted_usd_micros": 10, "remaining_usd_micros": 90,
            "auth_failed": False, "max_posts": 9999, "private_context": "omit"}]
        budget["attempts"][0].update(response_id=None, reason=None)
        bundle = self.prepare(plan=plan, receipts=receipts, budget=budget)
        public_plan = json.loads((Path(bundle["bundle_dir"]) / "plan.json").read_text())
        self.assertEqual(public_plan["provider_budgets_usd_micros"], {"openai": 100, "ollama": 0})
        self.assertIsNone(public_plan["lanes"][0]["model_digest"])
        self.assertIsNone(public_plan["lanes"][0]["reasoning_effort"])
        self.assertIsNone(public_plan["lanes"][0]["service_tier"])
        public_budget = json.loads((Path(bundle["bundle_dir"]) / "budget.json").read_text())
        self.assertNotIn("max_posts", public_budget["summary"]["providers"][0])
        self.assertNotIn("private_context", public_budget["summary"]["providers"][0])
        self.assertIsNone(public_budget["attempts"][0]["response_id"])

    def test_incomplete_receipts_can_be_published_but_cannot_authorize_cleanup(self):
        bundle = self.prepare(receipts=[])
        self.assertFalse(bundle["complete"])
        receipt = self.publish(bundle)
        with self.assertRaises(publication.PublicationError):
            publication.cleanup_owned(self.output, ["scratch"], receipt)
        self.assertTrue((self.output / "scratch/witness").is_file())

    def test_preflight_is_a_separately_hashed_plan_bound_allowlisted_receipt(self):
        gate = {"plan_sha256": publication._digest(self.plan), "offline_summary_sha256": "7" * 64,
                "oracles_passed": True, "oracle_binary_sha256": None, "paid_requests": 0,
                "historical_offline_summary_sha256": None, "historical_rescore_sha256": "9" * 64,
                "private_log": "do not publish"}
        self.write_json(self.output / "preflight.json", gate)
        bundle = self.prepare()
        self.assertIn("preflight.json", bundle["files"])
        projected = json.loads((Path(bundle["bundle_dir"]) / "preflight.json").read_text())
        self.assertEqual(projected["plan_sha256"], publication._digest(self.plan))
        self.assertNotIn("private_log", projected)
        self.assertIsNone(projected["oracle_binary_sha256"])
        self.assertIsNone(projected["historical_offline_summary_sha256"])
        self.assertEqual(projected["historical_rescore_sha256"], "9" * 64)
        self.assertEqual(publication.load_public_bundle(self.output), bundle)
        self.assertTrue(self.publish(bundle)["verified"])
        gate["plan_sha256"] = "8" * 64
        self.write_json(self.output / "preflight.json", gate)
        with self.assertRaises(publication.PublicationError):
            self.prepare()

    def test_tariff_and_worker_checks_projection_remains_strict(self):
        plan = copy.deepcopy(self.plan)
        plan.update(currency="USD", request_seconds=60, job_seconds=900, streaming=False, operator_sha="2" * 40,
                    retry_policy="none", price_policy="frozen fixture standard rates",
                    binaries={"worker_sha256": "6" * 64, "private_binary_path": "omit"})
        plan["lanes"][0].update(price_date="2026-12-12", price_source="https://example.invalid/pricing",
            context_source="https://example.invalid/context", service_tier="default", use_max_completion_tokens=True,
            reasoning_effort="low", profile="synthetic", private_profile="omit")
        plan["jobs"][0].update(round=1, eligible=True, max_steps=8, max_tool_calls=12)
        receipts = copy.deepcopy(self.receipts)
        receipts[0]["checks"] = {"research_correct_values": True, "memory_scope_isolated": False,
                                  "resume_source_read": True, "resume_receipt_read": False, "private_context": "omit"}
        receipts[0]["configured_before"][0].update(executable_procedures=True, polymorphism=False, compute_registered=True)
        bundle = self.prepare(plan=plan, receipts=receipts)
        result = json.loads((Path(bundle["bundle_dir"]) / "plan.json").read_text())
        self.assertEqual(result["lanes"][0]["price_source"], "https://example.invalid/pricing")
        self.assertNotIn("private_profile", result["lanes"][0])
        self.assertEqual(result["binaries"], {"worker_sha256": "6" * 64})
        self.assertEqual(result["operator_sha"], "2" * 40)
        self.assertTrue(result["jobs"][0]["eligible"])
        public_receipt = json.loads((Path(bundle["bundle_dir"]) / "receipts.json").read_text())["receipts"][0]
        self.assertTrue(public_receipt["configured_before"][0]["executable_procedures"])
        self.assertFalse(public_receipt["configured_before"][0]["polymorphism"])
        self.assertTrue(public_receipt["configured_before"][0]["compute_registered"])
        checks = public_receipt["checks"]
        self.assertEqual(checks, {"research_correct_values": True, "memory_scope_isolated": False,
                                 "resume_source_read": True, "resume_receipt_read": False})

    def test_cross_campaign_budget_unknown_job_and_nonfinite_data_are_refused(self):
        budget = self.budget()
        budget["summary"]["campaign_id"] = "foreign"
        with self.assertRaises(publication.PublicationError):
            self.prepare(budget=budget)
        receipts = copy.deepcopy(self.receipts)
        receipts[0]["job_id"] = "foreign-job"
        with self.assertRaises(publication.PublicationError):
            self.prepare(receipts=receipts)
        receipts[0]["job_id"] = "job-1"
        receipts[0]["elapsed_seconds"] = float("nan")
        with self.assertRaises(publication.PublicationError):
            self.prepare(receipts=receipts)

    def test_endpoint_with_credentials_is_not_published_or_echoed(self):
        plan = copy.deepcopy(self.plan)
        plan["lanes"][0]["base_url"] = "https://user:PRIVATE@example.invalid/v1"
        with self.assertRaises(publication.PublicationError) as failure:
            self.prepare(plan=plan)
        self.assertNotIn("PRIVATE", str(failure.exception))

    def test_real_local_git_publication_keeps_source_and_main_unchanged(self):
        bundle = self.prepare()
        receipt = self.publish(bundle)
        self.assertTrue(receipt["verified"])
        self.assertEqual(self.git(self.repo, "rev-parse", "HEAD").strip(), self.source_head)
        self.assertEqual(self.git(self.repo, "status", "--porcelain"), "")
        self.assertEqual(self.git(self.root, "--git-dir=" + str(self.remote), "rev-parse", "main").strip(), self.source_head)
        for name, fingerprint in bundle["files"].items():
            content = self.git(self.root, "--git-dir=" + str(self.remote), "show",
                               receipt["remote_commit"] + ":campaigns/campaign-one/" + name).encode()
            self.assertEqual(publication._hash(content), fingerprint)
        self.assertEqual(self.publish(bundle), receipt)
        self.assertEqual(self.git(self.root, "--git-dir=" + str(self.remote), "rev-list", "--count", "qa/live-campaigns").strip(), "1")

    def test_git_process_environment_excludes_model_keys_and_injection(self):
        real_popen = publication.subprocess.Popen
        observed = []
        def capture(*args, **kwargs):
            observed.append(kwargs["env"])
            return real_popen(*args, **kwargs)
        with mock.patch.dict(os.environ, {"OPENAI_API_KEY": "generic-fixture",
                "NIMAGENT_OPENAI_API_KEY": "scoped-fixture", "OLLAMA_API_KEY": "ollama-fixture",
                "LD_PRELOAD": "must-not-load", "GIT_CONFIG_COUNT": "1", "HTTPS_PROXY": "private-proxy"}), \
             mock.patch.object(publication.subprocess, "Popen", side_effect=capture):
            self.publish()
        self.assertTrue(observed)
        for env in observed:
            self.assertEqual(env["HOME"], str(self.home))
            for name in ("OPENAI_API_KEY", "NIMAGENT_OPENAI_API_KEY", "OLLAMA_API_KEY", "LD_PRELOAD", "GIT_CONFIG_COUNT", "HTTPS_PROXY"):
                self.assertNotIn(name, env)

    def test_additional_campaign_preserves_existing_campaign_and_main(self):
        first = self.publish()
        plan = copy.deepcopy(self.plan)
        plan["campaign_id"] = "campaign-two"
        output = self.new_output("campaign-two")
        second_bundle = self.prepare(plan=plan, output=output)
        second = self.publish(second_bundle)
        self.assertNotEqual(second["remote_commit"], first["remote_commit"])
        self.assertEqual(self.git(self.root, "--git-dir=" + str(self.remote), "rev-list", "--count", "qa/live-campaigns").strip(), "2")
        self.assertIn("campaign-one", self.git(self.root, "--git-dir=" + str(self.remote), "show",
                      "qa/live-campaigns:campaigns/campaign-one/manifest.json"))
        # A later publication is compatible with cleanup of the earlier verified receipt.
        self.assertTrue(publication.cleanup_owned(self.output, ["scratch"], first)["complete"])

    def test_same_remote_campaign_identity_cannot_replace_evidence(self):
        first = self.publish()
        alternate = self.root / "alternate"
        alternate.mkdir(mode=0o700)
        self.write_json(alternate / "owner.json", json.loads((self.output / "owner.json").read_text()))
        plan = copy.deepcopy(self.plan)
        plan["lanes"][0]["model"] = "different-model"
        bundle = self.prepare(plan=plan, output=alternate)
        with self.assertRaises(publication.PublicationError):
            self.publish(bundle)
        self.assertEqual(self.git(self.root, "--git-dir=" + str(self.remote), "rev-parse", "qa/live-campaigns").strip(), first["remote_commit"])

    def test_failed_push_preserves_bundle_and_resumes_without_replacing_evidence(self):
        bundle = self.prepare()
        real_git = publication._git
        def refuse_push(repo, args, **kwargs):
            if args[0] == "push":
                raise publication.PublicationError("Fixture rejected push")
            return real_git(repo, args, **kwargs)
        with mock.patch.object(publication, "_git", side_effect=refuse_push), self.assertRaises(publication.PublicationError):
            self.publish(bundle)
        self.assertTrue((self.output / "publication/pending.json").is_file())
        self.assertFalse((self.output / "publication/receipt.json").exists())
        self.assertTrue((self.output / "scratch/witness").is_file())
        receipt = self.publish(bundle)
        self.assertTrue(receipt["verified"])
        self.assertEqual(self.git(self.root, "--git-dir=" + str(self.remote), "rev-list", "--count", "qa/live-campaigns").strip(), "1")

    def test_lost_verification_after_push_is_reconciled_without_another_commit(self):
        bundle = self.prepare()
        with mock.patch.object(publication, "_verify_remote", side_effect=publication.PublicationError("Fixture disconnect")), \
             self.assertRaises(publication.PublicationError):
            self.publish(bundle)
        self.assertFalse((self.output / "publication/receipt.json").exists())
        before = self.git(self.root, "--git-dir=" + str(self.remote), "rev-parse", "qa/live-campaigns").strip()
        receipt = self.publish(bundle)
        self.assertEqual(receipt["remote_commit"], before)

    def test_real_non_fast_forward_rejection_retains_data_and_resumes(self):
        seed_plan = copy.deepcopy(self.plan)
        seed_plan["campaign_id"] = "seed-campaign"
        seed_output = self.new_output("seed-campaign")
        self.publish(self.prepare(plan=seed_plan, output=seed_output))
        bundle = self.prepare()
        real_git = publication._git
        injected = False
        def concurrent_publication(repo, args, **kwargs):
            nonlocal injected
            if args[0] == "push" and not injected:
                injected = True
                self.git(self.repo, "fetch", "origin", "qa/live-campaigns")
                parent = self.git(self.repo, "rev-parse", "FETCH_HEAD").strip()
                tree = self.git(self.repo, "rev-parse", "FETCH_HEAD^{tree}").strip()
                competing = self.git(self.repo, "commit-tree", tree, "-p", parent,
                                     "-m", "Concurrent results commit").strip()
                self.git(self.repo, "push", "origin", competing + ":refs/heads/qa/live-campaigns")
            return real_git(repo, args, **kwargs)
        with mock.patch.object(publication, "_git", side_effect=concurrent_publication), \
             self.assertRaises(publication.PublicationError):
            self.publish(bundle)
        self.assertTrue(injected)
        self.assertTrue((self.output / "scratch/witness").is_file())
        self.assertFalse((self.output / "publication/receipt.json").exists())
        receipt = self.publish(bundle)
        self.assertTrue(receipt["verified"])
        self.assertEqual(self.git(self.root, "--git-dir=" + str(self.remote), "rev-list", "--count", "qa/live-campaigns").strip(), "3")
        self.assertIn("seed-campaign", self.git(self.root, "--git-dir=" + str(self.remote), "show",
                      "qa/live-campaigns:campaigns/seed-campaign/manifest.json"))

    def test_nonresults_branches_are_refused(self):
        bundle = self.prepare()
        for branch in ("main", "master", "HEAD", "refs/heads/main", "qa/../main", "qa/fake..branch"):
            with self.subTest(branch=branch), self.assertRaises(publication.PublicationError):
                publication.publish_bundle(bundle, self.repo, "origin", branch)
        self.assertEqual(self.git(self.root, "--git-dir=" + str(self.remote), "rev-parse", "main").strip(), self.source_head)

    def test_changed_or_extra_public_files_and_symlinks_are_refused(self):
        bundle = self.prepare()
        extra = Path(bundle["bundle_dir"]) / "private.log"
        extra.write_text("must stay local")
        with self.assertRaises(publication.PublicationError):
            self.publish(bundle)
        extra.unlink()
        manifest = Path(bundle["bundle_dir"]) / "manifest.json"
        original = manifest.read_bytes()
        manifest.write_text("{}")
        with self.assertRaises(publication.PublicationError):
            self.publish(bundle)
        manifest.write_bytes(original)
        manifest.unlink()
        manifest.symlink_to(self.output / "ledger.json")
        with self.assertRaises(publication.PublicationError):
            self.publish(bundle)

    def test_cleanup_requires_receipt_and_preserves_every_durable_or_unrelated_path(self):
        receipt = self.publish()
        forged = dict(receipt, remote_commit="0" * 40)
        with self.assertRaises(publication.PublicationError):
            publication.cleanup_owned(self.output, ["scratch"], forged)
        result = publication.cleanup_owned(self.output, ["scratch", "compiler-cache", "worker-bin"], receipt)
        self.assertTrue(result["complete"])
        for name in publication.CLEANUP_ROOTS:
            self.assertFalse((self.output / name).exists())
        for name in ("logs", "receipts", "unrelated", "ledger.json", "owner.json", "publication/bundle", "publication/receipt.json"):
            self.assertTrue((self.output / name).exists(), name)
        self.assertTrue(publication.cleanup_owned(self.output, ["scratch"], receipt)["complete"])

    def test_cleanup_refuses_unowned_paths_traversal_and_symlinks_before_any_deletion(self):
        receipt = self.publish()
        for names in (["scratch", "../outside"], ["scratch", str(self.home)], ["publication"],
                      ["sdk"], ["unrelated"], ["scratch", "scratch"]):
            with self.subTest(paths=names), self.assertRaises(publication.PublicationError):
                publication.cleanup_owned(self.output, names, receipt)
            self.assertTrue((self.output / "scratch/witness").exists())
        owner = json.loads((self.output / "owner.json").read_text())
        owner["owned_paths"] = ["scratch"]
        self.write_json(self.output / "owner.json", owner)
        with self.assertRaises(publication.PublicationError):
            publication.cleanup_owned(self.output, ["compiler-cache"], receipt)
        (self.output / "scratch/foreign").symlink_to(self.home, target_is_directory=True)
        with self.assertRaises(publication.PublicationError):
            publication.cleanup_owned(self.output, ["scratch"], receipt)
        self.assertTrue((self.output / "scratch/witness").exists())

    def test_all_unresolved_attempt_states_block_cleanup(self):
        for status in ("reserved", "unknown", "auth_failed"):
            with self.subTest(status=status):
                plan = copy.deepcopy(self.plan)
                plan["campaign_id"] = "unresolved-" + status
                output = self.new_output(plan["campaign_id"])
                bundle = self.prepare(plan=plan, budget=self.budget(plan, status), output=output)
                receipt = self.publish(bundle)
                with self.assertRaises(publication.PublicationError):
                    publication.cleanup_owned(output, ["scratch"], receipt)
                self.assertTrue((output / "scratch/witness").exists())

    def test_private_handle_cannot_relabel_the_published_indeterminate_manifest(self):
        bundle = self.prepare(budget=self.budget(status="unknown"))
        receipt = self.publish(bundle)
        bundle["indeterminate"] = False
        receipt["indeterminate"] = False
        self.write_json(self.output / "publication/bundle.json", bundle)
        self.write_json(self.output / "publication/receipt.json", receipt)
        with self.assertRaises(publication.PublicationError):
            publication.cleanup_owned(self.output, ["scratch"], receipt)
        self.assertTrue((self.output / "scratch/witness").is_file())

    def test_remote_mutation_prevents_cleanup_even_after_a_previous_verified_receipt(self):
        receipt = self.publish()
        checkout = self.root / "remote-editor"
        self.git(self.root, "clone", "--branch", "qa/live-campaigns", str(self.remote), str(checkout))
        (checkout / "campaigns/campaign-one/report.json").write_text('{"changed":true}\n')
        self.git(checkout, "add", "campaigns/campaign-one/report.json")
        self.git(checkout, "commit", "-m", "Simulate changed evidence")
        self.git(checkout, "push", "origin", "qa/live-campaigns")
        with self.assertRaises(publication.PublicationError):
            publication.cleanup_owned(self.output, ["scratch"], receipt)
        self.assertTrue((self.output / "scratch/witness").exists())


if __name__ == "__main__":
    unittest.main()

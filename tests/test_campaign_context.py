"""Context protocol, paired analysis and financial continuation; zero model calls."""
import copy
import json
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts/qa"))
import campaign
from campaign_budget import Ledger
from campaign_context_report import context_report
from campaign_credentials import CredentialError, load_credentials
from campaign_lineage import budget_snapshot, claim_budget_successor
import campaign_live as live
from campaign_plan import build_jobs, freeze_inputs, lane_policies, sha256
import campaign_publication as publication


def catalogue():
    return {"protocol": "nimagent-self-service-worker/1", "experiment": "context",
            "experiment_version": "context-comparison/1", "oracle_version": "context-oracle/1",
            "architectures": ["react"], "composition_policies": ["full", "composer"],
            "cases": [{"id": name, "corpus_target_tokens": size, "question_count": 3,
                       "context_limit_tokens": 98304, "composer_document_limit": 32,
                       "case_hash": "a" * 64, "corpus_sha256": "b" * 64,
                       "updated_corpus_sha256": "c" * 64, "source_bytes": size * 4,
                       "estimated_tokens": size, "updated_source_bytes": size * 4 + 12,
                       "document_count": 84 if size == 16384 else 342,
                       "token_estimate_method": "utf8-bytes-divided-by-four", "max_posts": 12}
                      for name, size in (("context-documents-16k", 16384), ("context-documents-64k", 65536))]}


def panel():
    return lane_policies(["openai", "ollama"], [], {"openai": 4000000, "ollama": 8000000}, 2048)


def plan_fixture():
    return freeze_inputs(sdk_sha="a" * 40, harness_sha="a" * 40, version="context",
        catalogue=catalogue(), lanes=panel(), repetitions=2, budget_usd_micros=12000000,
        request_seconds=120, job_seconds=900, toolchain={}, binaries={}, publication={},
        campaign_id="context-fixture", provider_budgets={"openai": 4000000, "ollama": 8000000})


class ContextPlan(unittest.TestCase):
    def test_matched_panel_has_32_trajectories_with_counterbalanced_policy_order(self):
        plan = plan_fixture()
        self.assertEqual(len(plan["jobs"]), 32)
        self.assertEqual(plan["max_posts"], 384)
        self.assertEqual({job["architecture"] for job in plan["jobs"]}, {"react"})
        by_pair, first = {}, {}
        for job in plan["jobs"]:
            by_pair.setdefault(job["pair_id"], []).append(job)
            if job["pair_position"] == 1:
                first[(job["case_id"], job["lane_id"], job["round"])] = job["composition_policy"]
        self.assertEqual(len(by_pair), 16)
        for pair in by_pair.values():
            self.assertEqual({row["composition_policy"] for row in pair}, {"full", "composer"})
            for key in ("corpus_sha256", "updated_corpus_sha256", "max_steps", "max_posts", "scenario_seed", "context_limit_tokens"):
                self.assertEqual(pair[0][key], pair[1][key])
        for (case, lane, repetition), policy in first.items():
            if repetition == 1:
                self.assertNotEqual(policy, first[(case, lane, 2)])
        gpt5 = next(lane for lane in plan["lanes"] if lane["model"].startswith("gpt-5.4"))
        self.assertEqual(gpt5["openai_tool_reasoning_effort"], "none")
        self.assertEqual(gpt5["reasoning_effort"], "low")

    def test_changed_fingerprint_or_case_size_or_configuration_is_refused(self):
        for field, value in (("corpus_sha256", "not-a-hash"), ("question_count", 1),
                             ("corpus_target_tokens", 2048), ("composer_document_limit", 7)):
            spec = catalogue()
            spec["cases"][0][field] = value
            with self.subTest(field=field), self.assertRaises(ValueError):
                build_jobs(spec, panel(), 2)
        spec = catalogue()
        spec["architectures"] = ["react", "review"]
        with self.assertRaises(ValueError):
            build_jobs(spec, panel(), 2)

    def test_same_context_receipt_cannot_be_relabelled_as_another_policy(self):
        job = plan_fixture()["jobs"][0]
        record = {"protocol": "nimagent-self-service-worker/1", "job_id": job["id"],
                  "case_id": job["case_id"], "architecture": "react", "status": "passed",
                  "content_pass": True, "format_pass": True, "completion_pass": True, "authority_pass": True,
                  "configured_before": [{"model": "react"}], "configured_after": [{"model": "react"}],
                  "checks": {"composition_policy": job["composition_policy"], "initial_corpus_sha256": job["corpus_sha256"],
                      "updated_corpus_sha256": job["updated_corpus_sha256"], "context_limit_tokens": 98304,
                      "corpus_target_tokens": 16384, "question_count": 3, "completed_questions": 3,
                      "composer_document_limit": 32, "quality_success": True, "citations_pass": True}}
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "result.json"
            path.write_text(json.dumps(record))
            self.assertEqual(live.worker_result(path, job)["status"], "passed")
            record["checks"]["composition_policy"] = "composer" if job["composition_policy"] == "full" else "full"
            path.write_text(json.dumps(record))
            with self.assertRaises(campaign.CampaignError):
                live.worker_result(path, job)

    def test_configuration_rejection_is_not_a_model_quality_failure(self):
        record = {"status": "failed", "failure_class": "content"}
        live.classify_transport(record, [{"status": "unknown", "http_status": 400}], "configuration")
        self.assertEqual(record["status"], "blocked")
        self.assertEqual(record["failure_class"], "provider_configuration")
        self.assertTrue(record["financial_indeterminate"])


class ContextAnalysis(unittest.TestCase):
    def setUp(self):
        self.plan = publication._public_plan(plan_fixture())
        self.plan["jobs"] = self.plan["jobs"][:2]
        self.receipts, self.attempts = [], []
        for job in self.plan["jobs"]:
            tokens = 10000 if job["composition_policy"] == "full" else 3000
            checks = {"quality_success": True, "citations_pass": True,
                      "steps": [{"stage": stage, "content_pass": True, "format_pass": True,
                                 "citations_pass": True, "completion_pass": True}
                                for stage in ("initial", "reuse", "update")]}
            self.receipts.append({"job_id": job["id"], "status": "passed", "content_pass": True,
                "format_pass": True, "completion_pass": True, "authority_pass": True, "checks": checks})
            self.attempts.append({"job_id": job["id"], "status": "settled", "prompt_tokens": tokens,
                "completion_tokens": 300, "cached_prompt_tokens": None, "reasoning_tokens": None,
                "accounted_usd_micros": tokens, "estimated_usd_micros": None})

    def report(self):
        return context_report(self.plan, self.receipts, {"attempts": self.attempts})

    def test_savings_only_interpreted_after_both_trajectories_succeed(self):
        pair = self.report()["pairs"][0]
        self.assertEqual(pair["quality_relation"], "both_successful")
        self.assertEqual(pair["observed_input_saving_tokens"], 7000)
        self.assertEqual(pair["observed_input_reduction_fraction"], 0.7)
        self.receipts[1].update(status="failed", content_pass=False)
        pair = self.report()["pairs"][0]
        self.assertEqual(pair["quality_relation"], "full_only")
        self.assertIsNone(pair["observed_input_saving_tokens"])

    def test_unreported_cache_and_unresolved_usage_remain_unknown(self):
        self.assertIsNone(self.report()["trajectories"][0]["cached_prompt_tokens"])
        self.attempts[1]["status"] = "unknown"
        report = self.report()
        self.assertIsNone(report["pairs"][0]["observed_input_saving_tokens"])
        self.assertEqual(report["trajectories"][1]["accounted_usd_micros"], 3000)
        self.assertIsNone(report["trajectories"][1]["provider_input_tokens"])

    def test_early_determined_completion_failure_is_an_observed_failure(self):
        self.receipts[1].update(status="failed", completion_pass=False)
        self.receipts[1]["checks"]["steps"] = self.receipts[1]["checks"]["steps"][:1]
        pair = self.report()["pairs"][0]
        self.assertEqual(pair["quality_relation"], "full_only")
        self.assertIsNone(pair["observed_input_saving_tokens"])

    def test_no_assumption_that_composer_is_cheaper_or_more_accurate(self):
        self.attempts[1]["prompt_tokens"] = 12000
        self.assertEqual(self.report()["pairs"][0]["observed_input_saving_tokens"], -2000)
        for row in self.receipts:
            row.update(status="failed", content_pass=False)
        pair = self.report()["pairs"][0]
        self.assertEqual(pair["quality_relation"], "both_unsuccessful")
        self.assertIsNone(pair["observed_input_saving_tokens"])

    def test_nested_manifest_projection_excludes_payload_and_source_paths(self):
        record = dict(self.receipts[0], id=self.receipts[0]["job_id"], metrics={
            "calls": [{"index": 1, "stage": "initial", "status": "completed", "input_tokens": 100,
                       "cached_prompt_tokens": None, "reasoning_tokens": None, "prompt": "private-prompt"}],
            "context_manifests": [{"manifest_id": "context-1", "stage": "initial", "step": 0,
                "stable_prefix_sha256": "a" * 64, "source_tokens": 99, "prompt": "private-prompt",
                "recalled_read_fragments": 2, "refreshed_read_fragments": 1,
                "linked_reference_fragments": 3, "selectionReason": "private-reason",
                "included_fragments": [{"fragment_id_sha256": "b" * 64, "revision_sha256": "c" * 64,
                    "complete_source": False, "complete_lines": True, "path": "/private/source",
                    "text": "private-source-text", "start_line": 1, "end_line": 20}]}]})
        projected = publication._public_receipts([record], {record["job_id"]})
        text = json.dumps(projected)
        self.assertNotIn("private-", text)
        self.assertNotIn("/private/", text)
        self.assertIsNone(projected[0]["metrics"]["calls"][0]["cached_prompt_tokens"])
        manifest = projected[0]["metrics"]["context_manifests"][0]
        self.assertEqual(manifest["recalled_read_fragments"], 2)
        self.assertEqual(manifest["refreshed_read_fragments"], 1)
        self.assertEqual(manifest["linked_reference_fragments"], 3)
        self.receipts[0]["metrics"] = projected[0]["metrics"]
        stages = self.report()["trajectories"][0]["stages"]
        self.assertEqual(stages[0]["recalled_read_fragments"], 2)
        self.assertEqual(stages[0]["refreshed_read_fragments"], 1)
        self.assertEqual(stages[0]["linked_reference_fragments"], 3)
        self.assertIsNone(stages[1]["recalled_read_fragments"])

    def test_context_stability_is_separate_from_reported_cache(self):
        metrics = {"calls": [], "context_manifests": []}
        for index, (stage, prefix, schema, cache) in enumerate((
                ("initial", "a", "b", 0), ("initial", "a", "b", None),
                ("reuse", "a", "c", 30), ("update", "d", "c", 0)), 1):
            mid = f"manifest-{index}"
            metrics["calls"].append({"index": index, "stage": stage, "status": "completed",
                                     "manifest_id": mid, "cached_prompt_tokens": cache})
            metrics["context_manifests"].append({"manifest_id": mid, "stage": stage,
                "stable_prefix_sha256": prefix * 64, "tool_schema_sha256": schema * 64})
        self.receipts[0]["metrics"] = metrics
        first, second = self.report()["trajectories"]
        initial, reuse, update = first["stages"]
        self.assertEqual(initial["context_stability"]["both"], {"same": 1, "changed": 0, "unknown": 0})
        self.assertIsNone(initial["cached_prompt_tokens"])
        self.assertEqual(reuse["context_stability"]["system_prefix"]["same"], 1)
        self.assertEqual(reuse["context_stability"]["tool_schema"]["changed"], 1)
        self.assertEqual(reuse["cached_prompt_tokens"], 30)
        self.assertEqual(update["context_stability"]["system_prefix"]["changed"], 1)
        self.assertEqual(update["context_stability"]["tool_schema"]["same"], 1)
        self.assertEqual(update["cached_prompt_tokens"], 0)
        self.assertEqual(second["stages"][0]["context_stability"]["recorded_transitions"], 0)

    def test_context_stability_does_not_bridge_unverified_observations(self):
        metrics = {"calls": [], "context_manifests": []}
        for index, status, mid in ((1, "completed", "a"), (2, "failed", "b"),
                                   (3, "completed", "c"), (5, "completed", "d"),
                                   (6, "completed", "e"), (7, "completed", None),
                                   (8, "completed", "f")):
            metrics["calls"].append({"index": index, "stage": "reuse", "status": status, "manifest_id": mid})
            if mid is not None:
                metrics["context_manifests"].append({"manifest_id": mid, "stage": "reuse",
                    "stable_prefix_sha256": "a" * 64, "tool_schema_sha256": "b" * 64})
        # Ambiguous manifest identity is not evidence, even if its digests agree.
        metrics["context_manifests"].append(dict(metrics["context_manifests"][4]))
        self.receipts[0]["metrics"] = metrics
        stability = self.report()["trajectories"][0]["stages"][1]["context_stability"]
        self.assertEqual(stability["recorded_transitions"], 6)
        for key in ("system_prefix", "tool_schema", "both"):
            self.assertEqual(stability[key], {"same": 0, "changed": 0, "unknown": 6})

    def test_context_stability_keeps_unknown_hashes_independent(self):
        self.receipts[0]["metrics"] = {"calls": [
            {"index": 1, "stage": "initial", "status": "completed", "manifest_id": "a"},
            {"index": 2, "stage": "reuse", "status": "completed", "manifest_id": "b"}],
            "context_manifests": [
                {"manifest_id": "a", "stage": "initial", "stable_prefix_sha256": "a" * 64,
                 "tool_schema_sha256": "b" * 64},
                {"manifest_id": "b", "stage": "reuse", "stable_prefix_sha256": "",
                 "tool_schema_sha256": "B" * 64}]}
        stability = self.report()["trajectories"][0]["stages"][1]["context_stability"]
        self.assertEqual(stability["system_prefix"]["unknown"], 1)
        self.assertEqual(stability["tool_schema"]["same"], 1)
        self.assertEqual(stability["both"]["unknown"], 1)

    def test_legacy_inference_without_manifest_can_still_be_published(self):
        record = dict(self.receipts[0], id=self.receipts[0]["job_id"],
                      metrics={"calls": [{"index": 1, "stage": "legacy", "status": "completed", "manifest_id": ""}]})
        projected = publication._public_receipts([record], {record["job_id"]})
        self.assertIsNone(projected[0]["metrics"]["calls"][0]["manifest_id"])


class FinancialContinuation(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.source = Path(self.directory.name) / "parent"
        self.source.mkdir(mode=0o700)
        lane = dict(panel()[0], max_posts=1)
        self.plan = {"protocol": "nimagent-live-campaign/1", "campaign_id": "parent",
            "version": "current", "sdk_sha": "a" * 40, "harness_sha": "a" * 40,
            "budget_usd_micros": 4000000, "provider_budgets_usd_micros": {"openai": 4000000},
            "max_posts": 1, "lanes": [lane], "jobs": [{"id": "00001", "lane_id": lane["id"], "max_posts": 1}]}
        campaign.atomic_json(self.source / "plan.json", self.plan)
        campaign.atomic_json(self.source / "owner.json", {"campaign_id": "parent", "sdk_sha": "a" * 40})
        authorization_sha = live.authorize(self.plan, self.source, sha256(self.plan))
        self.ledger = Ledger(self.source / "budget.sqlite3", self.plan, authorization_sha)
        attempt = self.ledger.reserve("00001", 1, "d" * 64)
        self.ledger.finish(attempt["attempt_id"], http_status=400)
        self.record_summary()

    def record_summary(self):
        campaign.atomic_json(self.source / "summary.json", {"complete": True, "source_clean": True,
            "plan_sha256": sha256(self.plan), "expected": 1, "recorded": 1, "budget": self.ledger.summary()})

    def test_unknown_hold_is_inherited_and_parent_is_not_rewritten(self):
        before = {name: (self.source / name).read_bytes() for name in ("plan.json", "summary.json", "authorization.json", "budget.sqlite3")}
        snapshot = budget_snapshot(self.source, {"openai": 4000000})
        self.assertEqual(snapshot["provider_budget_carryover_usd_micros"]["openai"], self.ledger.summary()["accounted_usd_micros"])
        self.assertEqual(snapshot["unresolved_attempts"], 1)
        self.assertEqual({name: (self.source / name).read_bytes() for name in before}, before)

    def test_only_one_successor_may_spend_the_remaining_allowance(self):
        snapshot = budget_snapshot(self.source, {"openai": 4000000})
        child = dict(self.plan, campaign_id="child", budget_lineage=snapshot,
                     provider_budget_carryover_usd_micros=snapshot["provider_budget_carryover_usd_micros"])
        claim_budget_successor(self.source, child)
        claim_budget_successor(self.source, child)
        sibling = dict(child, campaign_id="another-child")
        with self.assertRaisesRegex(campaign.CampaignError, "already belongs"):
            claim_budget_successor(self.source, sibling)

    def test_auth_failure_hold_remains_an_inherited_uncertainty(self):
        import sqlite3
        with sqlite3.connect(self.source / "budget.sqlite3") as db:
            # Fixture-only outcome replacement, never an operator repair path.
            db.execute("UPDATE attempts SET status='auth_failed',http_status=401")
        self.record_summary()
        snapshot = budget_snapshot(self.source, {"openai": 4000000})
        self.assertEqual(snapshot["unresolved_attempts"], 1)
        self.assertGreater(snapshot["provider_budget_carryover_usd_micros"]["openai"], 0)

    def test_uncertainty_from_an_older_ancestor_is_not_lost(self):
        snapshot = budget_snapshot(self.source, {"openai": 4000000})
        child_dir = self.source.parent / "child"
        child_dir.mkdir(mode=0o700)
        child = dict(self.plan, campaign_id="child", budget_lineage=snapshot,
                     provider_budget_carryover_usd_micros=snapshot["provider_budget_carryover_usd_micros"])
        campaign.atomic_json(child_dir / "plan.json", child)
        campaign.atomic_json(child_dir / "owner.json", {"campaign_id": "child", "sdk_sha": child["sdk_sha"]})
        auth = live.authorize(child, child_dir, sha256(child))
        ledger = Ledger(child_dir / "budget.sqlite3", child, auth)
        campaign.atomic_json(child_dir / "summary.json", {"complete": True, "source_clean": True,
            "plan_sha256": sha256(child), "expected": 1, "recorded": 1, "budget": ledger.summary()})
        later = budget_snapshot(child_dir, {"openai": 4000000})
        self.assertEqual(later["source_attempts"], 0)
        self.assertEqual(later["unresolved_attempts"], 1)
        self.assertEqual(later["provider_budget_carryover_usd_micros"], snapshot["provider_budget_carryover_usd_micros"])

    def test_unfinished_parent_increased_budget_or_forged_total_is_refused(self):
        with self.assertRaises(campaign.CampaignError):
            budget_snapshot(self.source, {"openai": 5000000})
        for field, value in (("complete", False), ("plan_sha256", "0" * 64)):
            self.record_summary()
            summary = campaign.read_json(self.source / "summary.json")
            summary[field] = value
            campaign.atomic_json(self.source / "summary.json", summary)
            with self.subTest(field=field), self.assertRaises(campaign.CampaignError):
                budget_snapshot(self.source, {"openai": 4000000})
        self.record_summary()
        summary = campaign.read_json(self.source / "summary.json")
        summary["budget"]["providers"][0]["accounted_usd_micros"] = 0
        campaign.atomic_json(self.source / "summary.json", summary)
        with self.assertRaisesRegex(campaign.CampaignError, "actual conservative ledger"):
            budget_snapshot(self.source, {"openai": 4000000})


class SharedKeyFile(unittest.TestCase):
    def test_readable_shared_key_keeps_project_selection_and_file_unchanged(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "keys"
            path.write_text("Other\nOPENAI_API_KEY=foreign\n\nnimagent\nOPENAI_API_KEY=selected\n\nOLLAMA_API_KEY=second\n")
            path.chmod(0o644)
            before = path.read_bytes(), path.stat().st_mode
            for legacy_flag in (False, True):
                selected = load_credentials(["OPENAI_API_KEY"], environ={}, key_file=path,
                                            allow_shared_file=legacy_flag)
                self.assertEqual(dict(selected), {"OPENAI_API_KEY": "selected"})
            self.assertEqual((path.read_bytes(), path.stat().st_mode), before)
            link = path.with_name("link")
            link.symlink_to(path)
            for legacy_flag in (False, True):
                with self.assertRaises(CredentialError):
                    load_credentials(["OPENAI_API_KEY"], environ={}, key_file=link,
                                     allow_shared_file=legacy_flag)


if __name__ == "__main__":
    unittest.main()

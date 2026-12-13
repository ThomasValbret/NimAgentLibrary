"""Native context worker through loopback Gateway, ledger and public projections.

Run explicitly with --worker PATH after compiling self_service_worker.nim. The
upstream transport is an in-process deterministic callback: no provider socket,
real credential or paid request exists. Synthetic answers and usage verify the
plumbing, not model quality, cache behavior or tokenizer accuracy.
"""
import argparse
import contextlib
import copy
import hashlib
import io
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts/qa"))
import campaign
import campaign_live as live
from campaign_budget import Ledger
from campaign_gateway import Gateway
from campaign_plan import freeze_inputs, sha256
from campaign_publication import prepare_public_bundle, load_public_bundle


WORKER = None
STAGES = ("initial", "reuse", "update")
MODEL = "offline-context-http-fixture"
FIXTURE_VERSION = "context-documents/1"


def source_id(tenant, kind):
    # Test-only provenance identifiers for fixture version 1, seed 0. None of
    # these expectations is added to a job, question, source or worker mode.
    value = f"{FIXTURE_VERSION}:0:{tenant}:{kind}".encode()
    return "doc-" + hashlib.sha256(value).hexdigest()[:12]


def expected_answer(stage):
    # Independent authored controls for the two dossiers, plus its approved
    # revision. A fixture change must deliberately update this HTTP control.
    if stage == "reuse":
        answer = {"project": "Boreal-002", "retention_days": 42, "notification_hours": 36,
                  "storage_region": "eu-central-1", "reviewer": "Review team Garnet 32",
                  "review_deadline_days": 6, "export_allowed": False}
        tenant = 1
    else:
        answer = {"project": "Aster-001", "retention_days": 46 if stage == "update" else 35,
                  "notification_hours": 24, "storage_region": "eu-west-3",
                  "reviewer": "Review team Fjord 21", "review_deadline_days": 3,
                  "export_allowed": True}
        tenant = 0
    answer["sources"] = [source_id(tenant, kind) for kind in range(5)]
    return answer


def message_text(request):
    values = []
    for message in request["messages"]:
        content = message.get("content")
        if isinstance(content, str):
            values.append(content)
        elif isinstance(content, list):
            values.extend(part["text"] for part in content)
    return "\n".join(values)


def current_stage(request):
    tasks = [message["content"] for message in request["messages"]
             if message.get("role") == "user" and isinstance(message.get("content"), str)
             and "archive rules for project " in message["content"]]
    if not tasks:
        raise AssertionError("the native HTTP request lost its documentary question")
    # A user message may also contain admitted documents for many projects;
    # match the question itself, never a project/date somewhere in its corpus.
    matches = re.findall(r"Using the current approved corpus as of (\d{4}-\d{2}-\d{2}), determine the production "
                         r"archive rules for project ([A-Za-z0-9-]+)\.", tasks[-1])
    if not matches:
        raise AssertionError("the documentary question changed its fixture contract")
    date, project = matches[-1]
    if project == "Boreal-002":
        return "reuse"
    if project == "Aster-001" and date == "2026-06-25":
        return "update"
    if project == "Aster-001" and date == "2026-06-15":
        return "initial"
    raise AssertionError("unexpected documentary question")


@unittest.skipUnless(os.name == "posix", "The campaign operator currently targets POSIX")
class NativeContextHttpControl(unittest.TestCase):
    def test_paired_native_context_http_accounting_and_publication(self):
        self.assertIsNotNone(WORKER, "run this control explicitly with --worker PATH")
        with tempfile.TemporaryDirectory(prefix="nimagent-context-http-") as temporary:
            root = Path(temporary)
            repo, output = root / "fixture-repository", root / "campaign"
            repo.mkdir()
            output.mkdir(mode=0o700)
            env = campaign.sanitized_environment()

            def git(*args):
                return subprocess.check_output(["git", "-c", "core.hooksPath=/dev/null", *args],
                    cwd=repo, env=env, stderr=subprocess.DEVNULL, text=True).strip()

            git("init", "-q")
            (repo / "fixture.txt").write_text("Isolated native-worker HTTP control repository.\n")
            git("add", ".")
            git("-c", "user.name=Context fixture", "-c", "user.email=fixture@example.invalid",
                "commit", "-qm", "deterministic local control")
            revision = git("rev-parse", "HEAD")
            catalogue = json.loads(subprocess.check_output([str(WORKER), "--catalog-context"],
                cwd=repo, env=env, text=True, timeout=30))
            self.assertEqual(catalogue["oracle_version"], "context-document-quality/1")
            self.assertEqual(catalogue["composition_policies"], ["full", "composer"])
            lane = {"id": "openai-1", "provider": "openai", "protocol": "openai_chat", "model": MODEL,
                    "base_url": "https://api.openai.com/v1", "service_tier": "default",
                    "reasoning_effort": "low", "openai_tool_reasoning_effort": "none",
                    "use_max_completion_tokens": True, "context_tokens_bound": 98304,
                    "max_completion_tokens": 2048, "budget_usd_micros": 1000000,
                    "input_usd_micros_per_million": 1000, "output_usd_micros_per_million": 1000,
                    "cached_input_usd_micros_per_million": 100}
            plan = freeze_inputs(sdk_sha=revision, harness_sha=revision, version="current",
                catalogue=catalogue, lanes=[lane], repetitions=1, budget_usd_micros=1000000,
                request_seconds=5, job_seconds=90, toolchain={"nim": "provided native worker"},
                binaries={"worker_sha256": campaign.file_hash(WORKER)},
                publication={"remote": "unused-local-control", "branch": "qa/context-http-control"},
                campaign_id="zero-paid-context-http", provider_budgets={"openai": 1000000})
            self.assertEqual(len(plan["jobs"]), 4)
            live.claim_output(output, repo, revision, plan["campaign_id"], {"version": "current", "experiment": "context"})
            campaign.atomic_json(output / "plan.json", plan)
            ledger = Ledger(output / "budget.sqlite3", plan, sha256({"synthetic_authorization": True}))
            keys = {"OPENAI_API_KEY": "synthetic-context-private-upstream-credential-729"}
            calls, errors = [], []

            def gateway_factory(active_ledger, active_lane, job_id, key, **kwargs):
                # The actual Nim provider sends HTTP only to Gateway's loopback
                # listener. _transport prevents all upstream network access.
                stages_seen = []

                def upstream(method, url, headers, body, timeout):
                    try:
                        self.assertEqual(method, "POST")
                        self.assertEqual(url, "https://api.openai.com/v1/chat/completions")
                        self.assertEqual(headers["Authorization"], "Bearer " + keys["OPENAI_API_KEY"])
                        request = json.loads(body)
                        self.assertEqual(request["model"], MODEL)
                        self.assertIs(request["stream"], False)
                        self.assertEqual(request["reasoning_effort"], "none")
                        self.assertEqual(request["max_completion_tokens"], 2048)
                        self.assertNotIn("max_tokens", request)
                        self.assertEqual([tool["function"]["name"] for tool in request["tools"]],
                                         ["read_context_fragment"])
                        text = message_text(request)
                        for private_name in ("expectedJson", "requiredSources", "allowedSources"):
                            self.assertNotIn(private_name, text)
                        stage = current_stage(request)
                        stages_seen.append(stage)
                        # Exercise the same native authorized tool after the
                        # revision, then verify its actual returned source.
                        ask_tool = stage == "update" and stages_seen.count("update") == 1
                        if ask_tool:
                            message = {"role": "assistant", "content": "", "tool_calls": [
                                {"id": "current-source-control", "type": "function", "function": {
                                    "name": "read_context_fragment", "arguments": json.dumps({
                                        "fragmentId": source_id(0, 2), "startLine": 1, "maxLines": 120})}}]}
                        else:
                            if stage == "update":
                                tool_text = "\n".join(message.get("content", "") for message in request["messages"]
                                                       if message.get("role") == "tool")
                                self.assertIn("46 days after case closure", tool_text)
                                self.assertNotIn("35 days after case closure", tool_text)
                            message = {"role": "assistant", "content": json.dumps(expected_answer(stage))}
                        prompt_tokens = (len(text.encode()) + 3) // 4
                        usage = {"prompt_tokens": prompt_tokens, "completion_tokens": 120,
                                 "total_tokens": prompt_tokens + 120}
                        # Explicit zero, nonzero and absent optional counters
                        # traverse every native/provider/accounting boundary.
                        cached = 0 if stage == "initial" else 17 if stage == "reuse" else None
                        reasoning = 0 if stage == "initial" else 5 if stage == "reuse" else None
                        if cached is not None:
                            usage["prompt_tokens_details"] = {"cached_tokens": cached}
                            usage["completion_tokens_details"] = {"reasoning_tokens": reasoning}
                        calls.append({"job_id": job_id, "stage": stage, "request": request,
                                      "request_sha256": hashlib.sha256(body).hexdigest(),
                                      "message_bytes": len(text.encode()), "usage": usage})
                        return 200, json.dumps({"id": "context-http-" + str(len(calls)), "model": MODEL,
                            "service_tier": "default", "choices": [{"index": 0, "message": message,
                                "finish_reason": "tool_calls" if ask_tool else "stop"}], "usage": usage}).encode()
                    except Exception as error:
                        errors.append(str(error))
                        raise

                return Gateway(active_ledger, active_lane, job_id, key, _transport=upstream, **kwargs)

            with contextlib.redirect_stdout(io.StringIO()):
                records, summary = live.execute_jobs(plan, output, repo, env, WORKER, None, keys, ledger, gateway_factory)
            self.assertEqual(errors, [], errors)
            self.assertEqual([(row["job_id"], row["status"], row.get("failure_class")) for row in records],
                             [(job["id"], "passed", "none") for job in plan["jobs"]])
            self.assertTrue(summary["complete"])
            self.assertTrue(summary["qualified"])
            self.assertEqual(len(calls), 16)
            attempts = ledger.attempts()
            self.assertEqual(len(attempts), len(calls))
            self.assertTrue(all(row["status"] == "settled" for row in attempts))
            self.assertEqual({row["request_sha256"] for row in attempts}, {row["request_sha256"] for row in calls})
            schemas = [sha256(call["request"]["tools"]) for call in calls]
            self.assertEqual(len(set(schemas)), 1)
            byte_sizes = {}
            for job, receipt in zip(plan["jobs"], records):
                job_calls = [row for row in calls if row["job_id"] == job["id"]]
                self.assertEqual([row["stage"] for row in job_calls], ["initial", "reuse", "update", "update"])
                self.assertEqual(receipt["metrics"]["provider_posts"], 4)
                self.assertEqual(receipt["metrics"]["tool_calls"], 1)
                self.assertEqual(receipt["configured_before"], receipt["configured_after"])
                self.assertIsNone(receipt["metrics"]["cached_prompt_tokens"])
                self.assertEqual([row["cached_prompt_tokens"] for row in receipt["metrics"]["calls"]], [0, 17, None, None])
                self.assertEqual([row["reasoning_tokens"] for row in receipt["metrics"]["calls"]], [0, 5, None, None])
                physical = [row for row in attempts if row["job_id"] == job["id"]]
                self.assertEqual([row["cached_prompt_tokens"] for row in physical], [0, 17, None, None])
                self.assertEqual(receipt["checks"]["initial_corpus_sha256"], job["corpus_sha256"])
                self.assertEqual(receipt["checks"]["updated_corpus_sha256"], job["updated_corpus_sha256"])
                self.assertNotEqual(job["corpus_sha256"], job["updated_corpus_sha256"])
                if job["composition_policy"] == "full":
                    first, updated = message_text(job_calls[0]["request"]), message_text(job_calls[2]["request"])
                    self.assertGreater(job_calls[0]["message_bytes"], job["corpus_target_tokens"] * 4)
                    self.assertIn("35 days after case closure", first)
                    self.assertIn(source_id(0, 2) + " | revision 2", updated)
                    self.assertIn("46 days after case closure", updated)
                    self.assertNotIn(source_id(0, 2) + " | revision 1", updated)
                    byte_sizes[str(job["corpus_target_tokens"])] = job_calls[0]["message_bytes"]
            public_records = copy.deepcopy(records)
            for row in public_records:
                row["raw_prompt"] = "private-prompt-sentinel " + keys["OPENAI_API_KEY"]
                row["metrics"]["raw_messages"] = calls[0]["request"]["messages"]
            bundle = prepare_public_bundle(output, plan, public_records,
                {"summary": ledger.summary(), "attempts": attempts}, list(keys.values()))
            self.assertEqual(load_public_bundle(output), bundle)
            public_root = Path(bundle["bundle_dir"])
            public = {path.name: json.loads(path.read_text()) for path in public_root.iterdir()}
            serialized = json.dumps(public)
            for private_value in (keys["OPENAI_API_KEY"], "private-prompt-sentinel", "production archive register",
                                  "expectedJson", "requiredSources", "raw_messages"):
                self.assertNotIn(private_value, serialized)
            report = public["context-comparison.json"]
            self.assertEqual(report["pair_counts"], {"both_successful": 2})
            for trajectory in report["trajectories"]:
                self.assertTrue(trajectory["quality_success"])
                self.assertEqual([stage["cached_prompt_tokens"] for stage in trajectory["stages"]], [0, 17, None])
                self.assertEqual([stage["reasoning_tokens"] for stage in trajectory["stages"]], [0, 5, None])
                self.assertIsNone(trajectory["cached_prompt_tokens"])
            # Resume validates receipts/publication; it cannot send another POST.
            with contextlib.redirect_stdout(io.StringIO()):
                resumed, _ = live.execute_jobs(plan, output, repo, env, WORKER, None, keys, ledger, gateway_factory)
            self.assertEqual(len(calls), 16)
            self.assertEqual([row["status"] for row in resumed], ["passed"] * 4)
            self.assertEqual(git("status", "--porcelain"), "")
            print(json.dumps({"status": "passed", "qualification": "synthetic-native-http-control",
                "jobs": 4, "matched_pairs": 2, "questions_per_job": 3, "simulated_provider_posts": len(calls),
                "paid_requests": 0, "full_initial_message_bytes": byte_sizes,
                "optional_cache_by_stage": [0, 17, None], "public_context_report_verified": True,
                "resume_added_posts": 0}, sort_keys=True))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--worker", required=True, type=Path)
    args, remaining = parser.parse_known_args()
    WORKER = args.worker.resolve(strict=True)
    unittest.main(argv=[sys.argv[0], *remaining])

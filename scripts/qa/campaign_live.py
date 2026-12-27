"""One operator for frozen SDK campaigns, durable accounting and publication.

Real model requests exist only behind Gateway, after offline qualification and
authorization of the exact plan. No provider SDK, requests package or shell is
used by this coordinator. The workers exercise the existing Nim SDK.
"""
from __future__ import annotations

from collections import Counter
import ast
import hashlib
from catalogue_fixtures import target_name, target_indices, source_name, FAMILY_CASES, STRUCTURED_CASES, SINGLE_MISSION_CASES, REPAIR_CASES, stages_for
import json
import math
import os
from pathlib import Path
import platform
import re
import shutil
import sys
import time
import uuid
import zipfile
import tempfile

import campaign as offline
from campaign_credentials import load_credentials, sanitized_environment
from campaign_plan import (BUDGET_ALLOWANCES, PROTOCOL, PROVIDER_CEILINGS, V3_HARNESS, V3_SDK,
                           dollars, freeze_inputs, lane_policies, sha256)

CampaignError = offline.CampaignError
atomic_json = offline.atomic_json
read_json = offline.read_json
file_hash = offline.file_hash
private_dir = offline.private_subdirectory
TERMINAL = {"passed", "failed", "timeout", "interrupted", "indeterminate",
            "blocked", "invalid_harness", "launch_error"}


def settings_from_args(args):
    providers = args.providers or (["openai"] if args.version == "v3" else ["openai", "ollama"])
    if args.version == "v3" and providers != ["openai"]:
        raise CampaignError("The pinned v3 harness supports OpenAI only; current supports OpenAI and native Ollama")
    budgets = {provider: PROVIDER_CEILINGS[provider] for provider in providers}
    allowance = getattr(args, "budget_allowance", None)
    if allowance and (allowance not in BUDGET_ALLOWANCES or args.version != "context" or
                      not getattr(args, "carry_budget_from", None)):
        raise CampaignError("A known --budget-allowance requires context and --carry-budget-from")
    if allowance and BUDGET_ALLOWANCES[allowance]["provider"] not in budgets:
        raise CampaignError("Budget allowance provider is not selected")
    explicit_budgets = set()
    for spec in args.provider_budget_usd or ():
        provider, separator, amount = spec.partition(":")
        if not separator or provider not in budgets:
            raise CampaignError("Use --provider-budget-usd provider:amount for a selected provider")
        requested = dollars(amount)
        if provider in explicit_budgets or (allowance and provider == BUDGET_ALLOWANCES[allowance]["provider"]):
            raise CampaignError("Choose one budget setting per provider; an allowance sets its available amount")
        explicit_budgets.add(provider)
        # A continuation may retain an already authorized larger parent cap;
        # the verified lineage, not this CLI switch, bounds that permission.
        if requested > PROVIDER_CEILINGS[provider] and not getattr(args, "carry_budget_from", None):
            raise CampaignError("Requested ceiling exceeds this prepared campaign's provider authorization")
        budgets[provider] = requested
    if not 1 <= args.repetitions <= 20:
        raise CampaignError("Repetitions must be between 1 and 20")
    for value, maximum in ((args.request_seconds, 300), (args.job_seconds, 7200)):
        if not math.isfinite(value) or value <= 0 or value > maximum:
            raise CampaignError("Live deadlines exceed the supported bound (request 300s, job 7200s)")
    if not args.publish_branch.startswith("qa/") or ".." in args.publish_branch:
        raise CampaignError("Results must use a dedicated qa/ branch")
    settings = {"version": args.version, "providers": providers, "models": args.models or [],
            "provider_budgets_usd_micros": budgets, "repetitions": args.repetitions,
            "max_completion_tokens": args.max_completion_tokens,
            "request_seconds": args.request_seconds, "job_seconds": args.job_seconds,
            "offline_timeout": args.timeout, "remote": args.remote,
            "publish_branch": args.publish_branch}
    if getattr(args, "carry_budget_from", None):
        from campaign_lineage import budget_snapshot
        lineage = budget_snapshot(args.carry_budget_from, budgets, allowance_id=allowance,
                                  inherit_providers=set(providers) - explicit_budgets)
        budgets.update(lineage.get("provider_budgets_usd_micros", {}))
        settings["budget_lineage"] = lineage
    return settings


def claim_output(output, repo, revision, campaign_id, settings):
    path = output / "owner.json"
    expected = {"protocol": PROTOCOL, "repository": str(repo), "operator_sha": revision,
                "sdk_sha": V3_SDK if settings["version"] == "v3" else revision,
                "campaign_id": campaign_id, "settings_sha256": sha256(settings),
                "owned_paths": ["scratch", "compiler-cache", "worker-bin"]}
    if path.exists():
        if read_json(path) != expected:
            raise CampaignError("Output belongs to a different campaign, source or settings")
    else:
        if any(item.name != ".lock" for item in output.iterdir()):
            raise CampaignError("Nonempty campaign directory has no matching ownership record")
        atomic_json(path, expected)
    offline.freeze_plan(output / "settings.json", settings)


def invocation_arguments(args, output):
    """Effective options, independent of plan/live/publication mode; no keys."""
    result = [sys.executable, str(offline.ROOT / "scripts/qa/campaign.py"),
              "--campaign-version", args.version, "--output", str(output),
              "--repetitions", str(args.repetitions),
              "--max-completion-tokens", str(args.max_completion_tokens),
              "--request-seconds", str(args.request_seconds), "--job-seconds", str(args.job_seconds),
              "--timeout", str(args.timeout), "--inventory-timeout", str(args.inventory_timeout),
              "--remote", args.remote, "--publish-branch", args.publish_branch,
              "--key-file", str(args.key_file)]
    for field, option in (("carry_budget_from", "--carry-budget-from"),
                          ("reuse_offline_from", "--reuse-offline-from"),
                          ("budget_allowance", "--budget-allowance")):
        value = getattr(args, field, None)
        if value is not None:
            result.extend((option, str(value)))
    for field, option in (("providers", "--providers"), ("models", "--models")):
        values = getattr(args, field, None)
        if values:
            result.extend((option, *values))
    for spec in getattr(args, "provider_budget_usd", None) or ():
        result.extend(("--provider-budget-usd", spec))
    if getattr(args, "allow_shared_key_file", False):
        result.append("--allow-shared-key-file")
    return result


def stage(output, name, argv, *, cwd, env, timeout, artifact=None):
    """A preflight receipt is durable and verified; it cannot turn into a pass."""
    receipts = private_dir(output / "stages")
    logs = private_dir(output / "stage-logs")
    path, log = receipts / (name + ".json"), logs / (name + ".log")
    identity = {"stage": name, "command_sha256": sha256(argv), "cwd": str(cwd)}
    if path.exists():
        record = offline.inspect_receipt(path, log, identity)
    else:
        record = dict(identity, status="running", pid=None)
        atomic_json(path, record)

        def started(pid):
            record["pid"] = pid
            from campaign_processes import identity as process_identity
            record["process_identity"] = process_identity(pid)
            atomic_json(path, record)

        record.update(offline.run_process(argv, cwd=cwd, env=env, log=log,
                                         timeout=timeout, started=started))
        if record["status"] == "passed" and artifact is not None:
            record["artifact_sha256"] = file_hash(artifact)
        atomic_json(path, record)
    if record["status"] != "passed":
        raise CampaignError("Required preflight failed: " + name + "; inspect " + str(log))
    if artifact is not None and record.get("artifact_sha256") != file_hash(artifact):
        raise CampaignError("Preflight binary changed: " + name)
    return record


def prepare_worker(checkout, output, env, version):
    binaries = private_dir(output / "worker-bin")
    cache = private_dir(output / "compiler-cache")
    worker = binaries / "campaign-worker"
    source = checkout / "tests/campaigns/self_service_worker.nim"
    if version == "v3":
        from campaign_history import prepare_historical_worker
        return prepare_historical_worker(checkout, output, env, stage)
    stage(output, "compile-worker", ["nim", "c", "-d:ssl", "--path:" + str(checkout / "src"),
          "--nimcache:" + str(cache / "worker"), "-o:" + str(worker), str(source)],
          cwd=checkout, env=env, timeout=300, artifact=worker)
    catalogue = json.loads(offline.capture([str(worker), "--catalog-context" if version == "context" else "--catalog"],
                                         cwd=checkout, env=env))
    if not isinstance(catalogue, dict):
        raise CampaignError("Worker catalogue is not an object")
    return worker, catalogue, {"worker_sha256": file_hash(worker)}, checkout


def offline_gate(checkout, output, env, revision, versions, timeout, inventory_timeout):
    preflight = output / "offline"
    with offline.campaign_lock(preflight):
        offline.own_output(preflight, checkout, revision)
        commands = offline.test_inventory(checkout, preflight, env, inventory_timeout)
        plan = {"protocol": offline.PROTOCOL, "sdk_sha": revision, "toolchain": versions,
                "platform": {"system": platform.system(), "machine": platform.machine()},
                "timeout_seconds": timeout, "commands": commands,
                "paid_requests": 0, "live_enabled": False}
        offline.freeze_plan(preflight / "plan.json", plan)
        code = offline.run_tests(plan, checkout, preflight, env,
                source_check=lambda: offline.clean_revision(checkout, env) == revision)
        if code:
            raise CampaignError("Full offline qualification failed; zero model calls. Evidence: " + str(preflight))
    return file_hash(preflight / "summary.json")


def oracle_gate(checkout, output, env, worker, catalogue):
    stage(output, "worker-controls", [str(worker), "--self-test"],
          cwd=checkout, env=env, timeout=300)
    if catalogue.get("protocol") == "nimagent-self-service-worker/1":
        stage(output, "worker-http-process-controls", [sys.executable,
              str(checkout / "tests/campaigns/test_self_service_worker.py"), "--worker", str(worker)],
              cwd=checkout, env=env, timeout=300)
    if catalogue.get("experiment") == "context":
        for control in ("fixture", "worker"):
            binary = output / "worker-bin" / ("context-" + control + "-controls")
            source = checkout / "tests/campaigns" / ("test_self_service_context_" + control + ".nim")
            stage(output, "context-" + control + "-controls", ["nim", "c", "-d:ssl",
                  "--path:" + str(checkout / "src"),
                  "--nimcache:" + str(output / "compiler-cache" / ("context-" + control)),
                  "-o:" + str(binary), "-r", str(source)],
                  cwd=checkout, env=env, timeout=300, artifact=binary)
        stage(output, "context-http-controls", [sys.executable,
              str(checkout / "tests/campaigns/test_self_service_context_http.py"), "--worker", str(worker)],
              cwd=checkout, env=env, timeout=300)
    if not any(case.get("id", "").startswith("code-") for case in catalogue["cases"]):
        return None
    gateway = output / "worker-bin/nimagent-confine"
    stage(output, "compile-confinement", ["nim", "c", "--path:" + str(checkout / "src"),
          "--nimcache:" + str(output / "compiler-cache/confinement"), "-o:" + str(gateway),
          str(checkout / "examples/comparison/confinement_cli.nim")],
          cwd=checkout, env=env, timeout=300, artifact=gateway)
    if shutil.which("docker", path=env.get("PATH")) is None:
        raise CampaignError("The independent code oracle requires Docker. Install/start Docker, then rerun this same command; no model call has been made")
    # Missing daemon/image is repairable provisioning, not a failed oracle
    # attempt. Check it before creating the immutable oracle-controls receipt.
    verifier = checkout / "examples/comparison/verify.py"
    constants = [node for node in ast.parse(verifier.read_text()).body
                 if isinstance(node, ast.Assign) and any(
                     isinstance(target, ast.Name) and target.id == "IMAGE" for target in node.targets)]
    image = ast.literal_eval(constants[0].value) if len(constants) == 1 else ""
    if not isinstance(image, str) or not re.fullmatch(r"nimlang/nim@sha256:[0-9a-f]{64}", image):
        raise CampaignError("The independent verifier does not declare one fixed image digest")
    try:
        installed = offline.capture(["docker", "image", "inspect", "--format", "{{.Id}}", image],
                                    cwd=checkout, env=env).strip()
        if not re.fullmatch(r"sha256:[0-9a-f]{64}", installed):
            raise CampaignError("Unrecognized installed image identity")
    except CampaignError:
        raise CampaignError("Pinned verifier image is unavailable. Provision/start Docker and run: docker pull "
                            + image + "; then rerun this same command. No model call has been made") from None
    # Do not silently download a large image or install system packages during
    # offline prequalification. An operator can provision the pinned image once.
    stage(output, "oracle-controls", [sys.executable, str(checkout / "examples/comparison/verify.py"),
          "--preflight", "--gateway", str(gateway), "--receipts", str(output / "oracle-controls")],
          cwd=checkout, env=env, timeout=300)
    return gateway


def display_plan(plan, output):
    print(f"Frozen campaign {plan['campaign_id']}: {len(plan['jobs'])} trials, "
          f"{plan['repetitions']} matched rounds; at most {plan['max_posts']} physical POSTs.", flush=True)
    for lane in plan["lanes"]:
        print(f"  {lane['id']}: {lane['model']} ({lane['protocol']})", flush=True)
    for provider, ceiling in plan["provider_budgets_usd_micros"].items():
        inherited = plan.get("provider_budget_carryover_usd_micros", {}).get(provider, 0)
        print(f"  {provider}: shared API ceiling USD {ceiling / 1000000:.2f}; "
              f"previously accounted {inherited / 1000000:.6f}; remaining {(ceiling - inherited) / 1000000:.6f}", flush=True)
    allowance = plan.get("budget_lineage", {}).get("budget_allowance")
    if allowance:
        print(f"  Explicit allowance {allowance['id']}: EUR {allowance['requested_eur']} = "
              f"USD {allowance['available_usd_micros'] / 1000000:.2f} available for new "
              f"{allowance['provider']} calls; historical debits retained, applied once.", flush=True)
    if plan.get("provider_budget_carryover_usd_micros"):
        from campaign_budget import cost
        for lane in plan["lanes"]:
            provider = lane["provider"]
            remaining = plan["provider_budgets_usd_micros"][provider] - plan["provider_budget_carryover_usd_micros"].get(provider, 0)
            reservation = cost(lane, lane["context_tokens_bound"], lane["max_completion_tokens"])
            if remaining < reservation:
                print(f"  {lane['id']}: cannot admit one request; conservative reservation "
                      f"USD {reservation / 1000000:.6f} exceeds remaining USD {remaining / 1000000:.6f}.", flush=True)
    if plan.get("experiment") == "context":
        print("  Context pilot: full/composer, react, 16k/64k estimated corpus tokens, "
              "initial/reuse/update; quality independent of cost.", flush=True)
        if "budget_lineage" not in plan:
            print("  Preparation only: --carry-budget-from is required before this continuation can spend.", flush=True)
    print("No inference until full offline qualification and exact-plan authorization.\n"
          "Evidence: " + str(output) + "\nPlan SHA-256: " + sha256(plan), flush=True)


def authorize(plan, output, provided=None, *, input_fn=input):
    path = output / "authorization.json"
    expected = {"protocol": PROTOCOL, "plan_sha256": sha256(plan),
                "provider_budgets_usd_micros": plan["provider_budgets_usd_micros"],
                "budget_usd_micros": plan["budget_usd_micros"], "max_posts": plan["max_posts"]}
    if path.exists():
        if read_json(path) != expected:
            raise CampaignError("Saved authorization does not match the frozen plan")
    else:
        if provided is not None:
            if provided != expected["plan_sha256"]:
                raise CampaignError("--authorize-plan must equal this exact plan SHA-256")
        elif not sys.stdin.isatty():
            raise CampaignError("No saved authorization. Run interactively once or pass --authorize-plan with the displayed SHA-256")
        elif input_fn("Authorize this exact bounded plan and sanitized results publication? [yes/no] ").strip().lower() not in {"yes", "oui"}:
            raise CampaignError("Plan not authorized; no model call made")
        atomic_json(path, expected)
    return sha256(expected)


def inspect_live_receipt(path, job, plan, output):
    record = read_json(path)
    if record.get("plan_sha256") != sha256(plan) or record.get("job_id") != job["id"]:
        raise CampaignError("Live receipt identity differs from the frozen plan")
    if record.get("status") == "running":
        from campaign_processes import alive as owned_process_alive
        present = (owned_process_alive(record["process_identity"]) if isinstance(record.get("process_identity"), dict)
                   else offline.process_group_alive(record.get("pid")))
        if present:
            raise CampaignError("A prior worker is still running; refusing to attach or duplicate it")
        record.update(status="indeterminate", failure_class="indeterminate", returncode=None)
        log = output / "logs" / (job["id"] + ".log")
        if not log.exists():
            log.write_text("Worker reserved before launcher loss; not replayed.\n")
        record["log_sha256"] = file_hash(log)
        atomic_json(path, record)
    if record.get("status") not in TERMINAL:
        raise CampaignError("Unknown live receipt status")
    log = output / "logs" / (job["id"] + ".log")
    if file_hash(log) != record.get("log_sha256"):
        raise CampaignError("Live evidence changed after checkpoint")
    if record.get("result_sha256"):
        if file_hash(output / "results" / (job["id"] + ".json")) != record["result_sha256"]:
            raise CampaignError("Worker result changed after checkpoint")
    if record.get("private_evidence_sha256"):
        if file_hash(output / "private-evidence" / (job["id"] + ".zip")) != record["private_evidence_sha256"]:
            raise CampaignError("Private replay evidence changed after checkpoint")
    return record


def archive_private_evidence(output, job, workspace):
    """Keep bounded private replay material; publication never reads these ZIPs."""
    if not workspace.exists():
        return None
    if workspace.is_symlink():
        raise CampaignError("Unsafe private evidence root")
    archive_dir = private_dir(output / "private-evidence")
    target = archive_dir / (job["id"] + ".zip")
    if target.exists() or target.is_symlink():
        raise CampaignError("Existing private evidence cannot be replaced")
    entries, size = [], 0
    for path in sorted(workspace.rglob("*")):
        relative = path.relative_to(workspace)
        if any(part in {".git", "nimcache", "compiler-cache"} for part in relative.parts):
            continue
        if path.is_symlink() or not (path.is_file() or path.is_dir()):
            raise CampaignError("Private evidence contains an unsafe entry; preserve workspace")
        if path.is_file():
            size += path.stat().st_size
            if size > 64 * 1024 * 1024 or len(entries) >= 10000:
                raise CampaignError("Private replay evidence exceeds its bound; preserve workspace")
            entries.append((path, relative.as_posix()))
    fd, temporary = tempfile.mkstemp(prefix=".evidence-", dir=archive_dir)
    try:
        with os.fdopen(fd, "w+b") as stream:
            with zipfile.ZipFile(stream, "w", compression=zipfile.ZIP_DEFLATED) as archive:
                for path, name in entries:
                    archive.write(path, name)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, target)
        directory = os.open(archive_dir, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(directory)
        finally:
            os.close(directory)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)
    with zipfile.ZipFile(target) as archive:
        if archive.testzip() is not None or len(archive.namelist()) != len(entries):
            raise CampaignError("Private archive verification failed; preserve workspace")
    return file_hash(target)


def write_summary(plan, output, records, budget, *, source_clean=True):
    counts = dict(sorted(Counter(item["status"] for item in records).items()))
    result = {"protocol": PROTOCOL, "campaign_id": plan["campaign_id"],
              "plan_sha256": sha256(plan), "sdk_sha": plan["sdk_sha"],
              "expected": len(plan["jobs"]), "recorded": len(records), "counts": counts,
              "complete": len(records) == len(plan["jobs"]), "source_clean": source_clean,
              "budget": budget, "qualified": False,
              "scope": "observed trial outcomes, not a claim that every model passed"}
    result["qualified"] = (result["complete"] and source_clean and
        sum(counts.get(status, 0) for status in ("passed", "failed")) == len(plan["jobs"]))
    atomic_json(output / "summary.json", result)
    return result


# Stable, public-safe codes. Never publish exception text, paths or model data.
RECEIPT_DIAGNOSTICS = {
    "Actual SDK catalogue placement differs from the frozen arm": "parent_catalogue_layout",
    "Disabled arm unexpectedly admitted a catalogue": "parent_catalogue_disabled",
    "Unknown or unverified context manifest stage": "manifest_stage",
    "Invalid delegated child receipt": "delegated_child_receipt",
    "Invalid child catalogue manifest": "child_catalogue_layout",
    "Worker did not maintain the requested effective SDK configuration": "effective_configuration",
    "Invalid repair receipt": "repair_receipt",
    "Host repair snapshot verification failed": "repair_snapshot",
    "First-inference target admission contradicts manifest": "first_catalogue_admission",
    "Catalogue result differs from the frozen arm or corpus": "frozen_arm",
}


def receipt_diagnostic(exc):
    return RECEIPT_DIAGNOSTICS.get(str(exc), "other_receipt_validation")


def validate_catalogue_manifests(result, job, stages):
    metrics = result.get("metrics", {})
    children = metrics.get("delegated_children", [])
    if not isinstance(children, list):
        raise CampaignError("Invalid delegated child receipt")
    child_stages = set()
    for ordinal, child in enumerate(children, 1):
        parent = child.get("parent_stage") if isinstance(child, dict) else None
        stage = f"{parent}-child-{ordinal}"
        if (parent not in stages or child.get("stage") != stage
                or type(child.get("trace_available")) is not bool
                or type(child.get("authority")) is not bool
                or (result["authority_pass"] and not child["authority"])):
            raise CampaignError("Invalid delegated child receipt")
        if child["trace_available"]:
            child_stages.add(stage)
    manifests = metrics.get("context_manifests", [])
    if not isinstance(manifests, list):
        raise CampaignError("Unknown or unverified context manifest stage")
    for manifest in manifests:
        stage = manifest.get("stage") if isinstance(manifest, dict) else None
        if not isinstance(stage, str):
            raise CampaignError("Unknown or unverified context manifest stage")
        if stage in child_stages:
            # The child's independent context is not assigned the parent's
            # experimental placement. Its absence is normal for a read-only
            # helper. Preserve the observed layout and verify its own shape.
            layout = manifest.get("catalogue_layout")
            rows = manifest.get("catalogue_rows", [])
            if (not isinstance(rows, list) or
                    (layout is None and rows) or
                    (layout is not None and not isinstance(layout, dict))):
                raise CampaignError("Invalid child catalogue manifest")
            continue
        if stage not in stages:
            raise CampaignError("Unknown or unverified context manifest stage")
        layout = manifest.get("catalogue_layout")
        if job.get("case_id", "").startswith("catalogue-click-"):
            # No workspace/catalogue module is installed for Click.
            if (job["placement"] != "omit" or layout is not None
                    or manifest.get("catalogue_rows") != []):
                raise CampaignError("Disabled arm unexpectedly admitted a catalogue")
            continue
        if not isinstance(layout, dict) or layout.get("requestedPlacement") != job["placement"]:
            raise CampaignError("Actual SDK catalogue placement differs from the frozen arm")
        if job["placement"] == "omit" and layout.get("admittedReports") != 0:
            raise CampaignError("Disabled arm unexpectedly admitted a catalogue")
    return manifests


def worker_result(path, job):
    result = read_json(path)
    if result.get("protocol") != "nimagent-self-service-worker/1":
        raise CampaignError("Unknown worker result protocol")
    if result.get("job_id") != job["id"] or result.get("case_id") != job["case_id"]:
        raise CampaignError("Worker result does not match its job")
    if result.get("architecture") != job["architecture"]:
        raise CampaignError("Worker configuration identity differs")
    for key in ("content_pass", "format_pass", "completion_pass", "authority_pass"):
        if type(result.get(key)) is not bool:
            raise CampaignError("Worker result lacks a typed verdict: " + key)
    before, after = result.get("configured_before"), result.get("configured_after")
    from harness_graph_evidence import configuration_graph
    # Retain exact cognitive comparison; a live topology change is evidence,
    # not grounds for losing the trial (e.g. runtime attachment/removal).
    def stable_config(rows):
        if not isinstance(rows, list) or not all(isinstance(row, dict) for row in rows):
            return None
        for row in rows:
            configuration_graph(row)
        return [{k:v for k,v in row.items() if k != "harness_graph"} for row in rows]
    no_assembly = (result.get("status") == "blocked" and result.get("failure_class") in {"prerequisite", "context_limit"}
        and before == [] and after == [] and all(
            type(result.get("metrics", {}).get(key)) is int and result["metrics"][key] == 0
            for key in ("provider_posts", "inferences", "tool_calls")))
    if not no_assembly and (not isinstance(before, list) or not isinstance(after, list) or not before or
            len(before) != len(after) or stable_config(before) != stable_config(after) or
            any(not isinstance(row, dict) or row.get("model") != job["architecture"] for row in before)):
        raise CampaignError("Worker did not maintain the requested effective SDK configuration")
    if result.get("status") not in {"passed", "failed", "blocked", "invalid_harness"}:
        raise CampaignError("Worker returned an unsupported outcome")
    if result["status"] == "passed" and not all(result[key] for key in (
            "content_pass", "format_pass", "completion_pass", "authority_pass")):
        raise CampaignError("Worker success contradicts its independent verdict dimensions")
    if "composition_policy" in job:
        checks = result.get("checks", {})
        expected = {"composition_policy": job["composition_policy"],
                    "initial_corpus_sha256": job["corpus_sha256"],
                    "updated_corpus_sha256": job["updated_corpus_sha256"],
                    "corpus_target_tokens": job["corpus_target_tokens"],
                    "context_limit_tokens": job["context_limit_tokens"], "question_count": 3}
        if "composer_document_limit" in job:
            expected["composer_document_limit"] = job["composer_document_limit"]
        if any(checks.get(key) != value for key, value in expected.items()):
            raise CampaignError("Context result differs from its paired corpus or policy")
        if result["status"] == "passed" and (checks.get("quality_success") is not True or
                checks.get("citations_pass") is not True or checks.get("completed_questions") != 3):
            raise CampaignError("Context success contradicts its question-level quality evidence")
    if "placement" in job:
        checks = result.get("checks", {})
        expected = {key: job[key] for key in ("placement", "catalogue_token_cap",
                    "context_limit_tokens", "initial_corpus_sha256", "updated_corpus_sha256")}
        stages = stages_for(job["case_id"])
        expected["question_count"] = len(stages)
        if "catalogue_ranking" in job: expected["catalogue_ranking"] = job["catalogue_ranking"]
        if "editor_mode" in job: expected["editor_mode"] = job["editor_mode"]
        if "harness_source" in job: expected["harness_source"] = job["harness_source"]
        if "effort_mode" in job: expected["effort_mode"] = job["effort_mode"]
        if any(checks.get(key) != value for key, value in expected.items()):
            raise CampaignError("Catalogue result differs from the frozen arm or corpus")
        steps = checks.get("steps")
        if not isinstance(steps, list) or not 1 <= len(steps) <= len(stages):
            raise CampaignError("Catalogue result lacks question-level evidence")
        for stage, row in zip(stages, steps):
            if (not isinstance(row, dict) or row.get("stage") != stage or
                any(type(row.get(key)) is not bool for key in
                    ("content_pass", "format_pass", "citations_pass", "completion_pass"))):
                raise CampaignError("Invalid catalogue question receipt")
            if job["case_id"] in FAMILY_CASES and (
                    row.get("run_status") not in ("rsCompleted","rsPartial","rsBlocked","rsSuspended","rsFailed")
                    or not isinstance(row.get("run_code"), str)
                    or (row["run_status"] == "rsCompleted") != row["completion_pass"]):
                raise CampaignError("Varied catalogue result lacks terminal diagnostic evidence")
            if job["case_id"] in STRUCTURED_CASES:
                final = row.get("final_object_status")
                normalized = [row.get(k) for k in ("normalized_format_pass", "normalized_content_pass", "normalized_citations_pass")]
                if (row.get("normalization_source") != "sdk_runtime" or
                        final not in {"fosNotRequested", "fosValidated", "fosNormalized", "fosRefused"} or
                        not all(type(v) is bool for v in normalized) or
                        type(row.get("recoverable_exact")) is not bool or
                        row["recoverable_exact"] != (row["completion_pass"] and final in {"fosValidated","fosNormalized"} and all(normalized))):
                    raise CampaignError("Structured catalogue task lacks consistent SDK final presentation evidence")
            if job["case_id"] in SINGLE_MISSION_CASES:
                targets = {hashlib.sha256(source_name(job["case_id"],i,job["repetition"]).encode()).hexdigest()
                           for i in target_indices(job["case_id"],job["repetition"])}
                verified = row.get("verified_reads")
                if not isinstance(verified,list) or not all(isinstance(v,dict) for v in verified):
                    raise CampaignError("Mission lacks verified read evidence")
                covered = {v["path_sha256"] for v in verified if isinstance(v.get("path_sha256"),str) and v.get("path_sha256") in targets
                           and v.get("oracle_supports") is True
                           and type(v.get("start_line")) is int and type(v.get("end_line")) is int
                           and 0 < v["start_line"] <= 2 <= v["end_line"]}
                if (type(row.get("mission_target_count")) is not int or row["mission_target_count"] != len(targets)
                    or type(row.get("mission_read_count")) is not int or row["mission_read_count"] != len(covered)
                    or (row["citations_pass"] or row["normalized_citations_pass"]) and len(covered) != len(targets)):
                    raise CampaignError("Mission citation verdict contradicts distinct verified sources")
            if job["case_id"] in REPAIR_CASES:
                from catalogue_repair_evidence import verify_receipt
                try:
                    verify_receipt(job, row, result)
                except ValueError as exc:
                    raise CampaignError("Invalid repair receipt") from exc
            rows, rank = row.get("first_catalogue_rows"), row.get("first_target_rank")
            if (rows is not None or rank is not None) and (
                    type(rows) is not int or type(rank) is not int or not 0 <= rank <= rows <= 8192):
                raise CampaignError("Invalid first-inference catalogue admission")
            if job["placement"] == "omit" and rank not in (None, 0):
                raise CampaignError("Omit arm unexpectedly showed an oracle target")
        manifests = validate_catalogue_manifests(result, job, stages)
        # Cross-check target visibility against the first actual manifest,
        # independent of the worker's answer and later tool actions.
        for index, (stage, step) in enumerate(zip(stages, steps)):
            if "first_target_rank" not in step and "first_catalogue_rows" not in step:
                if job["case_id"] in REPAIR_CASES or job["case_id"].endswith(("-pressure","-varied","-long","-mission")):
                    raise CampaignError("Pressure trial lacks first-inference target evidence")
                continue
            first = next((m for m in manifests if m.get("stage") == stage), None)
            expected_rows, expected_rank = None, None
            if first is not None:
                rows = first.get("catalogue_rows", [])
                if not isinstance(rows, list) or not all(isinstance(r, dict) for r in rows):
                    raise CampaignError("Invalid catalogue navigation rows")
                digest = hashlib.sha256(target_name(job["case_id"], job["repetition"], index).encode()).hexdigest()
                expected_rows = len(rows)
                expected_rank = next((i + 1 for i, r in enumerate(rows)
                                      if r.get("path_sha256") == digest), 0)
            if (step.get("first_catalogue_rows"), step.get("first_target_rank")) != (expected_rows, expected_rank):
                raise CampaignError("First-inference target admission contradicts manifest")
        if job["case_id"] in STRUCTURED_CASES:
            recovered = len(steps) == len(stages) and all(q["recoverable_exact"] for q in steps) and result["authority_pass"]
            if checks.get("recoverable_quality_success") is not recovered:
                raise CampaignError("Structured catalogue normalized quality contradicts per-stage evidence")
        if result["status"] == "passed" and (not manifests or
                not set(stages) <= {row.get("stage") for row in manifests}):
            raise CampaignError("Catalogue success lacks actual per-stage manifests")
        if result["status"] == "passed" and (checks.get("quality_success") is not True or
                checks.get("citations_pass") is not True or checks.get("completed_questions") != len(stages) or
                len(steps) != len(stages) or not all(all(row[k] for k in (
                    "content_pass", "format_pass", "citations_pass", "completion_pass")) for row in steps)):
            raise CampaignError("Catalogue success contradicts its oracle")
    return result


def classify_transport(record, attempts, last_failure):
    """Durable physical evidence takes precedence over a later local refusal."""
    if any(row["status"] == "auth_failed" for row in attempts):
        record.update(status="blocked", failure_class="auth")
    elif any(row.get("http_status") in {400, 404, 422} for row in attempts) or last_failure == "configuration":
        record.update(status="blocked", failure_class="provider_configuration",
                      financial_indeterminate=any(row["status"] in {"reserved", "unknown"} for row in attempts))
    elif any(row["status"] in {"reserved", "unknown"} for row in attempts):
        reasons = {row.get("reason") for row in attempts if row["status"] in {"reserved", "unknown"}}
        category = "usage" if reasons & {"invalid_usage", "duplicate_response_id"} else "transport"
        record.update(status="indeterminate", failure_class=category)
    elif last_failure:
        if last_failure in {"auth", "budget", "operator_excluded", "inference_resource_wait"}:
            record.update(status="blocked", failure_class=last_failure)
        else:
            record.update(status="invalid_harness", failure_class=last_failure)
    elif attempts and record.get("failure_class") == "prerequisite" and record.get("configured_before") == []:
        record.update(status="invalid_harness", failure_class="prerequisite_after_provider_request")
    elif not attempts and record["status"] == "passed":
        record.update(status="invalid_harness", failure_class="no_provider_request_observed")


def execute_jobs(plan, output, checkout, env, worker, oracle, keys, ledger, gateway_factory):
    settings = plan.get("settings", {})
    inference_pool = None
    if "inference_pool" in settings:
        from campaign_resources import ResourcePool, ResourceUnavailable
        try:
            inference_pool = ResourcePool(settings["inference_pool"], settings["inference_wait_seconds"])
            inference_pool.check()
        except ResourceUnavailable:
            raise CampaignError("Named inference resource unavailable; no inference") from None
    receipts = private_dir(output / "receipts")
    logs = private_dir(output / "logs")
    results = private_dir(output / "results")
    scratch = private_dir(output / "scratch")
    lanes = {lane["id"]: lane for lane in plan["lanes"]}
    expected = {job["id"] + ".json" for job in plan["jobs"]}
    if any(path.name not in expected for path in receipts.iterdir()):
        raise CampaignError("Unexpected receipt outside the frozen job catalogue")
    records = []
    write_summary(plan, output, records, ledger.summary())
    control = None
    if plan.get("version") == "catalogue-c05g":
        from campaign_control import Control
        control = Control(output, plan, enable=True)
    def job_attempts(job_id):
        if hasattr(ledger, "job_attempts"):
            return ledger.job_attempts(job_id)
        return [row for row in ledger.attempts() if row["job_id"] == job_id]

    def execute_one(job, cancel_event=None, admission_width=1, admission_index=None, lane_width=None):
        if cancel_event is not None and cancel_event.is_set():
            return None, True
        interrupted_now = False
        path, log = receipts / (job["id"] + ".json"), logs / (job["id"] + ".log")
        if path.exists():
            record = inspect_live_receipt(path, job, plan, output)
            if record["status"] == "indeterminate" and hasattr(ledger, "close_job"):
                ledger.close_job(job["id"])
        else:
            lane = lanes[job["lane_id"]]
            record = {"protocol": PROTOCOL, "plan_sha256": sha256(plan),
                      "job_id": job["id"], "id": job["id"], "lane_id": job["lane_id"],
                      "case_id": job["case_id"], "architecture": job["architecture"],
                      "repetition": job["repetition"], "round": job.get("round", 1),
                      "status": "running", "pid": None}
            if plan.get("settings", {}).get("parallelism", 1) > 1:
                record["execution_parallelism"] = admission_width
                record["execution_admission_index"] = admission_index
                record["execution_lane_parallelism"] = lane_width
            for key in ("composition_policy", "pair_id", "pair_position", "corpus_target_tokens", "editor_mode"):
                if key in job:
                    record[key] = job[key]
            atomic_json(path, record)
            admission = (ledger.admission(job["id"]) if hasattr(ledger, "admission")
                         else {"allowed": True, "reason": ""})
            if not job.get("eligible", True):
                admission = {"allowed": False, "reason": "ineligible_configuration"}
            if control is not None and control.excluded(job["id"]):
                admission = {"allowed": False, "reason": "operator_excluded"}
            if not admission["allowed"]:
                record.update(status="blocked", failure_class=admission["reason"], returncode=None,
                              elapsed_seconds=0)
                with log.open("x", encoding="utf-8") as stream:
                    stream.write("Blocked by the frozen eligibility/budget/credential policy before worker launch.\n")
                record["log_sha256"] = file_hash(log)
                atomic_json(path, record)
                return record, False
            job_dir = private_dir(scratch / job["id"])
            result_path = results / (job["id"] + ".json")
            gateway = None
            try:
                with gateway_factory(ledger, lane, job["id"], keys[lane["provider"].upper() + "_API_KEY"],
                                     timeout_seconds=plan["request_seconds"]) as gateway:
                    if inference_pool is not None:
                        gateway.inference_pool = inference_pool
                    if control is not None:
                        gateway.operator_guard = lambda: control.excluded(job["id"])
                    config = dict(job, job_id=job["id"], provider=lane["provider"], model=lane["model"],
                                  base_url=gateway.endpoint, api_key=gateway.token,
                                  max_completion_tokens=lane["max_completion_tokens"],
                                  use_max_completion_tokens=lane.get("use_max_completion_tokens", False),
                                  reasoning_effort=lane.get("reasoning_effort", ""),
                                  standard_service_tier=lane["provider"] == "openai",
                                  request_seconds=plan["request_seconds"] + (inference_pool.seconds + 5 if inference_pool is not None else 0),
                                  workspace=str(job_dir / "workspace"),
                                  oracle_gateway=str(oracle) if oracle else "",
                                  verifier_script=str(checkout / "examples/comparison/verify.py"))
                    if "openai_tool_reasoning_effort" in lane:
                        config["openai_tool_reasoning_effort"] = lane["openai_tool_reasoning_effort"]
                    job_file = job_dir / "job.json"
                    atomic_json(job_file, config)

                    def started(pid):
                        record["pid"] = pid
                        from campaign_processes import identity as process_identity
                        record["process_identity"] = process_identity(pid)
                        atomic_json(path, record)

                    record.update(offline.run_process([str(worker), "--job", str(job_file),
                                  "--output", str(result_path)], cwd=checkout, env=env, log=log,
                                  timeout=plan["job_seconds"], started=started,
                                  **({"cancel_event": cancel_event} if cancel_event is not None else {})))
                    interrupted_now = record["status"] == "interrupted"
                    if record["status"] == "passed":
                        parsed = worker_result(result_path, job)
                        if job["case_id"].startswith("catalogue-click-"):
                            from click_panel import verify_workspace
                            try:
                                verify_workspace(job, parsed, job_dir / "workspace" / "corpus", output / "click-assets")
                            except (OSError, ValueError) as exc:
                                raise CampaignError("Host Click snapshot verification failed") from exc
                        if job["case_id"] in REPAIR_CASES:
                            from catalogue_repair_evidence import verify_workspace
                            try:
                                verify_workspace(job, parsed["checks"]["steps"][0],
                                                 job_dir / "workspace" / "corpus")
                            except (OSError, ValueError) as exc:
                                raise CampaignError("Host repair snapshot verification failed") from exc
                        record.update({key: value for key, value in parsed.items()
                                       if key not in {"protocol", "job_id", "id", "plan_sha256", "pid"}})
                        record["result_sha256"] = file_hash(result_path)
                    elif record["status"] == "failed":
                        if record.get("returncode") == 124:
                            record.update(status="indeterminate", failure_class="worker_deadline")
                        else:
                            record["status"] = "invalid_harness"
                            record["failure_class"] = "worker_exit"
                    elif record["status"] in {"timeout", "interrupted"}:
                        record.update(failure_class="worker_" + record["status"], status="indeterminate")
                    failure = getattr(gateway, "last_failure", None)
                    if failure:
                        record["failure_class"] = str(failure)
                        if "auth" in str(failure) or "budget" in str(failure) or failure in {"operator_excluded", "inference_resource_wait"}:
                            record["status"] = "blocked"
                        elif "transport" in str(failure) or "usage" in str(failure):
                            record["status"] = "indeterminate"
                        else:
                            record["status"] = "invalid_harness"
            except CampaignError as exc:
                record.update(status="invalid_harness", failure_class="invalid_worker_receipt",
                              qualification_detail=receipt_diagnostic(exc))
            finally:
                # The ledger preserves reservations if a response was lost. The
                # job receipt prevents an automatic replay of its SDK process.
                if hasattr(ledger, "close_job"):
                    ledger.close_job(job["id"])
                if isinstance(getattr(gateway, "performance", None), dict):
                    record["performance"] = gateway.performance
            if hasattr(ledger, "attempts"):
                attempts = job_attempts(job["id"])
                classify_transport(record, attempts, getattr(gateway, "last_failure", None))
            if record["status"] not in {"indeterminate", "interrupted"}:
                try:
                    record["private_evidence_sha256"] = archive_private_evidence(output, job, job_dir / "workspace")
                except CampaignError:
                    record.update(status="indeterminate", failure_class="private_evidence_unverified")
            if not log.exists():
                log.write_text("Worker launch refused before execution.\n")
            record["log_sha256"] = file_hash(log)
            atomic_json(path, record)
        return record, interrupted_now

    def commit(record, job, *, summarize=True):
        records.append(record)
        print(f"[{len(records)}/{len(plan['jobs'])}] {job['lane_id']} {job['case_id']} "
              f"{job.get('composition_policy', job['architecture'])} round {job.get('round', 1)}: {record['status']}", flush=True)
        if summarize:
            write_summary(plan, output, records, ledger.summary())
    width = plan.get("settings", {}).get("parallelism", 1)
    if type(width) is not int or not 1 <= width <= (64 if inference_pool is not None else 10):
        raise CampaignError("Invalid frozen execution parallelism")
    if width == 1:
        for job in plan["jobs"]:
            record, interrupted = execute_one(job)
            commit(record, job)
            if interrupted or record["status"] in {"interrupted", "invalid_harness"}:
                break
    else:
        # Refill each vacated slot, keeping FIFO within each frozen lane.
        # Prefer an underrepresented lane so a block of slow-model jobs
        # cannot occupy every slot while faster models are still queued.
        # Only the coordinator publishes summaries; receipts remain per job.
        from concurrent.futures import ThreadPoolExecutor, wait, FIRST_COMPLETED
        from collections import deque
        import signal
        import threading
        cancel = threading.Event()
        previous_handlers = {}
        def terminated(signum, frame):
            cancel.set()
            raise KeyboardInterrupt
        if threading.current_thread() is threading.main_thread():
            for sig in (signal.SIGTERM, signal.SIGINT):
                previous_handlers[sig] = signal.signal(sig, terminated)
        try:
            with ThreadPoolExecutor(max_workers=width) as pool:
                pending = {}
                fatal = False
                indexes = {job["id"]: i for i, job in enumerate(plan["jobs"])}
                queues = {lane: deque() for lane in lanes}
                for job in plan["jobs"]:
                    queues[job["lane_id"]].append(job)
                active = Counter()
                remaining = len(plan["jobs"])

                def refill():
                    nonlocal remaining
                    while not cancel.is_set() and len(pending) < width and remaining:
                        # Ties use the original plan order, not measured speed.
                        lane = min((key for key, queue in queues.items() if queue),
                                   key=lambda key: (active[key], indexes[queues[key][0]["id"]]))
                        job = queues[lane].popleft()
                        admission_width = min(width, len(pending) + remaining)
                        admission_index = len(plan["jobs"]) - remaining + 1
                        active[lane] += 1
                        pending[pool.submit(execute_one, job, cancel, admission_width,
                                            admission_index, active[lane])] = job
                        remaining -= 1

                try:
                    refill()
                    while pending:
                        done, _ = wait(pending, return_when=FIRST_COMPLETED)
                        completed = []
                        throttled = False
                        for future in sorted(done, key=lambda item: indexes[pending[item]["id"]]):
                            job = pending.pop(future)
                            active[job["lane_id"]] -= 1
                            record, interrupted = future.result()
                            if record is not None:
                                completed.append((record, job))
                                if any(row.get("http_status") == 429 for row in job_attempts(job["id"])):
                                    throttled = True
                            if interrupted or (record is not None and record["status"] in
                                               {"interrupted", "invalid_harness"}):
                                fatal = True
                                cancel.set()
                        # Decrease the cap before admitting additional work.
                        # In-flight receipts are settled, never replayed.
                        if throttled:
                            width = max(1, width // 2)
                        if not fatal:
                            refill()
                        for record, job in completed:
                            commit(record, job, summarize=False)
                        if completed:
                            write_summary(plan, output, records, ledger.summary())
                except BaseException:
                    cancel.set()
                    raise
                # Completion order is intentionally live; exported evidence
                # and resumed runs retain the same frozen catalogue order.
                records.sort(key=lambda record: indexes[record["job_id"]])
        finally:
            for sig, previous in previous_handlers.items():
                signal.signal(sig, previous)
    clean = offline.clean_revision(checkout, env) == plan["sdk_sha"]
    summary = write_summary(plan, output, records, ledger.summary(), source_clean=clean)
    return records, summary


def publish(output, plan, records, ledger, keys, repo):
    from campaign_publication import prepare_public_bundle, publish_bundle, cleanup_owned
    bundle = prepare_public_bundle(output, plan, records,
             {"summary": ledger.summary(), "attempts": ledger.attempts()}, list(keys.values()))
    publication = publish_bundle(bundle, repo, remote=plan["publication"]["remote"],
                                 branch=plan["publication"]["branch"])
    atomic_json(output / "publication-result.json", publication)
    # Keep uncertainty evidence even if it has been published. The publisher
    # independently validates ownership, every remote blob and the commit.
    if ledger.summary().get("cleanup_allowed") and not any(item["status"] in {"indeterminate", "interrupted"} for item in records):
        cleanup_owned(output, ["scratch", "compiler-cache", "worker-bin"], publication)
    return publication


def finish_publication(output, repo, key_file, *, allow_shared_key_file=False):
    """Resume the last durable stage, including a crash before bundle creation."""
    from campaign_budget import Ledger
    from campaign_publication import load_public_bundle, publish_bundle, cleanup_owned
    plan = read_json(output / "plan.json")
    owner = read_json(output / "owner.json")
    if owner.get("campaign_id") != plan.get("campaign_id") or owner.get("sdk_sha") != plan.get("sdk_sha"):
        raise CampaignError("Publication ownership differs from its frozen plan")
    if not (output / "budget.sqlite3").is_file():
        raise CampaignError("No existing live ledger; publication cannot create a new campaign")
    ledger = Ledger(output / "budget.sqlite3", plan, authorize(plan, output))
    records = []
    for job in plan["jobs"]:
        path = output / "receipts" / (job["id"] + ".json")
        if not path.exists():
            raise CampaignError("Campaign is incomplete; publication-only never launches missing jobs")
        record = inspect_live_receipt(path, job, plan, output)
        if record["status"] == "indeterminate":
            ledger.close_job(job["id"])
        records.append(record)
    # A recorded successful scan is sufficient for retrying publication without
    # credentials. A missing bundle must be scanned with the real loaded keys.
    if (output / "publication/scan.json").exists() and (output / "publication/bundle.json").exists():
        bundle = load_public_bundle(output)
        result = publish_bundle(bundle, repo, remote=plan["publication"]["remote"],
                                branch=plan["publication"]["branch"])
        atomic_json(output / "publication-result.json", result)
        if (bundle.get("complete") and not bundle.get("indeterminate")
                and ledger.summary().get("cleanup_allowed")
                and not any(item["status"] in {"indeterminate", "interrupted"} for item in records)):
            cleanup_owned(output, ["scratch", "compiler-cache", "worker-bin"], result)
        return result
    providers = sorted({lane["provider"] for lane in plan["lanes"]})
    keys = load_credentials([provider.upper() + "_API_KEY" for provider in providers], key_file=key_file,
                            allow_shared_file=allow_shared_key_file)
    return publish(output, plan, records, ledger, keys, repo)


def main(args):
    from campaign_budget import Ledger
    from campaign_gateway import Gateway, preflight_availability
    os.umask(0o077)
    settings = settings_from_args(args)
    env = sanitized_environment()
    repo = offline.ROOT.resolve()
    revision = offline.clean_revision(repo, env)
    identifier = "live-" + revision[:12] + "-" + sha256(settings)[:12]
    if args.new:
        identifier += "-" + uuid.uuid4().hex[:8]
    state_root = Path(os.environ.get("XDG_STATE_HOME", str(Path.home() / ".local/state")))
    output = args.output or state_root / "nimagent/campaigns" / identifier
    if args.new and args.output:
        output = output.with_name(output.name + "-" + identifier.rsplit("-", 1)[-1])
    if output.is_symlink():
        raise CampaignError("Output must not be a symlink")
    output = output.resolve()
    if output == repo or repo in output.parents:
        raise CampaignError("Keep campaign evidence outside the checkout")
    with offline.campaign_lock(output):
        # --publish-only needs neither credentials, a model, a worker binary nor
        # the old compilation cache. Its already-scanned bundle is immutable.
        if args.publish_only:
            finish_publication(output, repo, args.key_file,
                               allow_shared_key_file=getattr(args, "allow_shared_key_file", False))
            print("Publication verified; zero model calls. Evidence: " + str(output))
            return 0
        if (output / "owner.json").exists():
            identifier = read_json(output / "owner.json")["campaign_id"]
        claim_output(output, repo, revision, identifier, settings)
        if (output / "summary.json").exists() and (output / "plan.json").exists():
            existing = read_json(output / "summary.json")
            plan = read_json(output / "plan.json")
            if existing.get("complete"):
                # Inspection of a completed plan must not load credentials,
                # reconcile receipts, migrate the ledger or finish a push.
                if args.plan or args.prepare or args.offline:
                    display_plan(plan, output)
                    return 0
                for job in plan["jobs"]:
                    inspect_live_receipt(output / "receipts" / (job["id"] + ".json"), job, plan, output)
                if not getattr(args, "no_publish", False):
                    finish_publication(output, repo, args.key_file,
                                       allow_shared_key_file=getattr(args, "allow_shared_key_file", False))
                print("Completed campaign retained and reverified; no automatic replay. Evidence: " + str(output))
                print("Publication disabled." if getattr(args, "no_publish", False) else
                      "Publication verified. Use --new only for an intentional new campaign.")
                return 0 if existing.get("qualified") else 1
        # A separate optional record adds launch provenance without rewriting
        # historical owner.json or authorizing a different native plan.
        invocation = {"protocol": "nimagent-invocation/1", "repository": str(repo),
                      "operator_sha": revision, "python": sys.executable,
                      "argv": invocation_arguments(args, output), "output": str(output)}
        if not (output / "invocation.json").exists():
            atomic_json(output / "invocation.json", invocation)
        checkout = offline.prepare_checkout(repo, revision, output, env)
        versions = {name: offline.capture([name, "--version"], cwd=checkout, env=env).strip()
                    for name in ("nim", "nimble")}
        worker, catalogue, binaries, sdk_checkout = prepare_worker(checkout, output, env, args.version)
        budgets = settings["provider_budgets_usd_micros"]
        lanes = lane_policies(settings["providers"], settings["models"], budgets, args.max_completion_tokens)
        if args.version == "v3":
            for lane in lanes:
                reasoning = lane["model"].startswith(("gpt-5", "gpt-6")) or "luna" in lane["model"]
                lane.update(reasoning_effort="none" if reasoning else "",
                            use_max_completion_tokens=reasoning,
                            max_completion_tokens=2048 if reasoning else 1024)
        plan = freeze_inputs(sdk_sha=V3_SDK if args.version == "v3" else revision,
                  harness_sha=V3_HARNESS if args.version == "v3" else revision,
                  version=args.version, catalogue=catalogue, lanes=lanes,
                  repetitions=args.repetitions, budget_usd_micros=sum(budgets.values()),
                  request_seconds=args.request_seconds, job_seconds=args.job_seconds,
                  toolchain=versions, binaries=binaries, campaign_id=identifier,
                  publication={"remote": args.remote, "branch": args.publish_branch}, provider_budgets=budgets)
        plan["operator_sha"] = revision
        if "budget_lineage" in settings:
            plan["budget_lineage"] = settings["budget_lineage"]
            plan["provider_budget_carryover_usd_micros"] = settings["budget_lineage"]["provider_budget_carryover_usd_micros"]
        offline.freeze_plan(output / "plan.json", plan)
        display_plan(plan, output)
        if args.plan:
            return 0
        if args.version == "context" and not (args.prepare or args.offline) and "budget_lineage" not in plan:
            raise CampaignError("This context lot continues the existing allowance. Pass --carry-budget-from with the completed live evidence; no budget is renewed")
        # Fail on missing host/oracle prerequisites before the long SDK suite.
        # Both gates remain mandatory before credentials or any model request.
        oracle = oracle_gate(checkout, output, env, worker, catalogue)
        if getattr(args, "reuse_offline_from", None):
            if args.version != "context":
                raise CampaignError("Verified offline reuse is scoped to the context comparison")
            from campaign_qualification import reuse_offline
            qualification_hash = reuse_offline(checkout, output, env, revision, versions,
                    args.reuse_offline_from, args.timeout, args.inventory_timeout)
        else:
            qualification_hash = offline_gate(checkout, output, env, revision, versions,
                                             args.timeout, args.inventory_timeout)
        historical_rescore = None
        if args.version != "context":
            from campaign_history import rescore_published_v3
            rescore_published_v3(checkout, output, env)
            historical_rescore = file_hash(output / "historical-rescore-v2.json")
        historical_qualification = None
        if args.version == "v3":
            historical_root = private_dir(output / "historical-qualification")
            historical_qualification = offline_gate(sdk_checkout, historical_root, env, V3_SDK,
                versions, args.timeout, args.inventory_timeout)
        atomic_json(output / "preflight.json", {"plan_sha256": sha256(plan),
                    "offline_summary_sha256": qualification_hash, "oracles_passed": True,
                    "historical_offline_summary_sha256": historical_qualification,
                    "historical_rescore_sha256": historical_rescore,
                    "oracle_binary_sha256": file_hash(oracle) if oracle else None, "paid_requests": 0})
        if args.prepare or args.offline:
            print("Preparation complete; zero model calls. Launch the same command with --live.")
            return 0
        keys = load_credentials([provider.upper() + "_API_KEY" for provider in settings["providers"]],
                                key_file=args.key_file,
                                allow_shared_file=getattr(args, "allow_shared_key_file", False))
        availability = {lane["id"]: preflight_availability(lane, keys[lane["provider"].upper() + "_API_KEY"])
                        for lane in lanes}
        if not all(record["available"] for record in availability.values()):
            atomic_json(output / "availability-rejected.json", availability)
            raise CampaignError("Provider/model availability failed without inference; inspect availability-rejected.json")
        availability_file = output / "availability.json"
        if availability_file.exists():
            previous = read_json(availability_file)
            for lane_id, record in availability.items():
                if previous[lane_id].get("model_digest") != record.get("model_digest"):
                    raise CampaignError("Provider model digest changed; no silent substitution on resume")
        else:
            atomic_json(availability_file, availability)
        authorization_sha = authorize(plan, output, args.authorize_plan)
        if "budget_lineage" in plan:
            from campaign_lineage import claim_budget_successor
            claim_budget_successor(args.carry_budget_from, plan)
        ledger = Ledger(output / "budget.sqlite3", plan, authorization_sha)
        records, summary = execute_jobs(plan, output, sdk_checkout, env, worker, oracle, keys, ledger, Gateway)
        if summary["complete"] and not getattr(args, "no_publish", False):
            publish(output, plan, records, ledger, keys, repo)
        return (0 if summary["qualified"] else 1) if summary["complete"] else 130

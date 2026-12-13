#!/usr/bin/env python3
"""Explicit Omnitest transport for the existing, financially authoritative runner.

Requests and responses are private atomic JSON files. No native stdout, key
value, worker payload or arbitrary exception is returned through this protocol.
Only start/resume can run models; their lifetime lock survives launcher loss.
"""
from __future__ import annotations

import argparse
import ast
from collections import Counter
from contextlib import contextmanager
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import signal
import sqlite3
import subprocess
import sys
import time

sys.dont_write_bytecode = True

import campaign as offline
from campaign_credentials import sanitized_environment
from campaign_plan import (BUDGET_ALLOWANCES, DEFAULT_MODELS, PROTOCOL as NATIVE_PROTOCOL,
                           freeze_inputs, lane_policies, sha256)
import campaign_processes as processes

PROTOCOL = "omnitest-native-campaign/1"
OPERATIONS = {"describe", "plan", "prepare", "start", "resume", "status", "reconcile", "stop", "export", "publish"}
MUTATIONS = {"prepare", "start", "resume", "stop", "export", "publish"}
IDS = ("run_id", "source_sha", "plan_sha256", "native_campaign_id")
HEX40 = re.compile(r"[0-9a-f]{40}")
HEX64 = re.compile(r"[0-9a-f]{64}")
PARAMETERS = {"campaign_version": "context", "request_seconds": 120, "repetitions": 2}
SAFE_MESSAGES = {
    "invalid_request": "Invalid native protocol request.",
    "invalid_binding": "A required local binding is missing or invalid.",
    "invalid_evidence": "Native evidence is missing, inconsistent or unsafe.",
    "source_changed": "The original operator checkout is unavailable, dirty or at another revision.",
    "original_interpreter_missing": "The original Python interpreter cannot be proved from native receipts.",
    "identity_mismatch": "Native campaign identity differs from the frozen Omnitest run.",
    "authorization_required": "An existing exact native receipt or a matching local scope is required.",
    "authorization_mismatch": "Local authorization does not cover this exact native plan.",
    "successor_missing": "The financial parent is already claimed; configure its verified successor output.",
    "successor_ambiguous": "More than one output claims the same financial successor identity.",
    "financial_lineage_changed": "Native financial lineage no longer matches its frozen parent.",
    "native_refused": "The native runner refused this operation; inspect its private evidence locally.",
    "native_busy": "A native owner or worker is still active; no second launcher was started.",
    "ownership_revoked": "This launcher generation no longer owns permission to start.",
    "ownership_required": "Durable native lifetime ownership paths are required before launch.",
    "stop_unproven": "An active legacy process has no durable identity; automatic stop was refused.",
    "stop_incomplete": "An owned process is still active after bounded stop.",
    "publication_disabled": "Publication is disabled for this operation.",
    "no_publish_unsupported": "The original runner cannot guarantee publication is disabled.",
    "bundle_unavailable": "No verified scanned public bundle is available yet.",
    "operation_incomplete": "A prior invocation ended without a final protocol receipt; reconcile it first.",
}


class ProtocolError(Exception):
    def __init__(self, code, *, retryable=False):
        self.code = code if code in SAFE_MESSAGES else "invalid_evidence"
        self.retryable = retryable
        super().__init__(SAFE_MESSAGES[self.code])


def require(condition, code="invalid_evidence"):
    if not condition:
        raise ProtocolError(code)


def obj(path, *, optional=False):
    path = Path(path)
    if optional and not path.exists() and not path.is_symlink():
        return None
    require(not path.is_symlink() and path.is_file())
    require(path.stat().st_size <= 16 * 1024 * 1024)
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError, UnicodeError):
        raise ProtocolError("invalid_evidence") from None
    require(isinstance(value, dict))
    return value


def absolute(value, *, exists=False):
    require(isinstance(value, str) and value and not any(c in value for c in "\0\n\r"), "invalid_binding")
    path = Path(value)
    require(path.is_absolute() and not path.is_symlink(), "invalid_binding")
    if exists:
        require(path.exists(), "invalid_binding")
    # Do not silently substitute another checkout through a symlink ancestor.
    require(path == path.resolve(), "invalid_binding")
    return path


def binding(request, role, kind="path"):
    row = request.get("bindings", {}).get(role)
    require(isinstance(row, dict) and row.get("kind") == kind, "invalid_binding")
    return row


def binding_path(request, role, kind="path"):
    return absolute(binding(request, role, kind).get("path"))


def credentials_binding(request):
    row = binding(request, "credentials", "credentials")
    require(str(row.get("section", "")).lower() in {"nimagent", "nimagentlibrary"}, "invalid_binding")
    absolute(row.get("key_file"))  # never open the file during inspection
    require(type(row.get("allow_shared_key_file", False)) is bool, "invalid_binding")
    return row


def git_revision(repo):
    env = dict(sanitized_environment(), GIT_OPTIONAL_LOCKS="0")
    def git(*args):
        try:
            run = subprocess.run(["git", "-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false", *args],
                cwd=repo, env=env, stdin=subprocess.DEVNULL, capture_output=True, timeout=15, check=False)
        except (OSError, subprocess.SubprocessError):
            raise ProtocolError("source_changed") from None
        require(run.returncode == 0, "source_changed")
        return run.stdout.decode("ascii", errors="replace").strip()
    require(not git("status", "--porcelain", "--untracked-files=normal"), "source_changed")
    revision = git("rev-parse", "HEAD")
    require(HEX40.fullmatch(revision), "source_changed")
    return revision


def expected_authorization(plan):
    return {"protocol": NATIVE_PROTOCOL, "plan_sha256": sha256(plan),
            "provider_budgets_usd_micros": plan["provider_budgets_usd_micros"],
            "budget_usd_micros": plan["budget_usd_micros"], "max_posts": plan["max_posts"]}


def validate_plan(plan, settings, owner):
    require(plan.get("protocol") == NATIVE_PROTOCOL and plan.get("version") == "context")
    require(plan.get("operator_sha") == owner.get("operator_sha") == plan.get("sdk_sha") == plan.get("harness_sha"))
    require(owner.get("campaign_id") == plan.get("campaign_id") and
            owner.get("settings_sha256") == sha256(settings) and owner.get("sdk_sha") == plan.get("sdk_sha"))
    require(settings.get("version") == "context" and settings.get("repetitions") == 2 and
            settings.get("request_seconds") == 120, "authorization_mismatch")
    require(set(settings.get("providers", [])) == {"openai", "ollama"} and not settings.get("models"), "authorization_mismatch")
    lanes = lane_policies(settings["providers"], settings["models"], settings["provider_budgets_usd_micros"],
                          settings["max_completion_tokens"])
    wanted = freeze_inputs(sdk_sha=plan["sdk_sha"], harness_sha=plan["harness_sha"], version="context",
        catalogue=plan["catalogue"], lanes=lanes, repetitions=settings["repetitions"],
        budget_usd_micros=sum(settings["provider_budgets_usd_micros"].values()),
        request_seconds=settings["request_seconds"], job_seconds=settings["job_seconds"],
        toolchain=plan["toolchain"], binaries=plan["binaries"], campaign_id=plan["campaign_id"],
        publication={"remote": settings["remote"], "branch": settings["publish_branch"]},
        provider_budgets=settings["provider_budgets_usd_micros"])
    wanted["operator_sha"] = plan["operator_sha"]
    if "budget_lineage" in settings:
        wanted["budget_lineage"] = settings["budget_lineage"]
        wanted["provider_budget_carryover_usd_micros"] = settings["budget_lineage"]["provider_budget_carryover_usd_micros"]
    require(plan == wanted, "authorization_mismatch")
    require(plan.get("experiment") == "context" and len(plan["jobs"]) == 32 and plan["max_posts"] == 384,
            "authorization_mismatch")
    require({(lane["provider"], lane["model"]) for lane in plan["lanes"]} ==
            {(provider, model) for provider, models in DEFAULT_MODELS.items() for model in models}, "authorization_mismatch")


def matching_output(request):
    output = absolute(request.get("execution", {}).get("output"))
    if (output / "owner.json").exists():
        return output
    parent = binding_path(request, "financial_parent")
    claimed = obj(parent / "budget-successor.json", optional=True)
    if not claimed:
        return output
    candidates = []
    # Native default campaigns are siblings. Never crawl the home directory or
    # invent a new financial successor when a historical location is absent.
    for candidate in sorted(parent.parent.iterdir()):
        if candidate.is_symlink() or not candidate.is_dir():
            continue
        try:
            owner = obj(candidate / "owner.json", optional=True)
            if owner and owner.get("campaign_id") == claimed.get("campaign_id"):
                plan = obj(candidate / "plan.json")
                if sha256(plan) == claimed.get("plan_sha256"):
                    candidates.append(candidate)
        except ProtocolError:
            continue
    require(candidates, "successor_missing")
    require(len(candidates) == 1, "successor_ambiguous")
    return candidates[0]


def native_arguments(request, repo, output, python, settings=None):
    creds = credentials_binding(request)
    settings = settings or {"version": "context", "request_seconds": 120, "repetitions": 2,
        "max_completion_tokens": 2048, "job_seconds": 900, "offline_timeout": 180,
        "remote": "origin", "publish_branch": "qa/live-campaigns"}
    result = [python, str(repo / "scripts/qa/campaign.py"), "--campaign-version", "context", "--output", str(output),
        "--request-seconds", str(settings["request_seconds"]), "--repetitions", str(settings["repetitions"]),
        "--max-completion-tokens", str(settings["max_completion_tokens"]), "--job-seconds", str(settings["job_seconds"]),
        "--timeout", str(settings["offline_timeout"]), "--remote", settings["remote"],
        "--publish-branch", settings["publish_branch"], "--key-file", creds["key_file"],
        "--carry-budget-from", str(binding_path(request, "financial_parent")),
        "--reuse-offline-from", str(binding_path(request, "offline_evidence"))]
    allowance = binding(request, "budget_allowance", "budget_allowance").get("id")
    require(allowance in BUDGET_ALLOWANCES, "invalid_binding")
    recorded = (settings.get("budget_lineage") or {}).get("budget_allowance", {}).get("id")
    if recorded or "budget_lineage" not in settings:
        require(recorded in {None, allowance}, "authorization_mismatch")
        result.extend(("--budget-allowance", allowance))
    if creds.get("allow_shared_key_file"):
        result.append("--allow-shared-key-file")
    return result


def original_execution(request, output, owner, settings):
    repo = absolute(owner.get("repository"), exists=True)
    require(git_revision(repo) == owner.get("operator_sha"), "source_changed")
    invocation = obj(output / "invocation.json", optional=True)
    if invocation:
        require(invocation.get("protocol") == "nimagent-invocation/1" and
                invocation.get("repository") == str(repo) and invocation.get("operator_sha") == owner["operator_sha"] and
                invocation.get("output") == str(output))
        python = invocation.get("python")
        argv = invocation.get("argv")
        require(isinstance(python, str) and isinstance(argv, list) and len(argv) > 2 and
                all(isinstance(item, str) for item in argv) and argv[:2] == [python, str(repo / "scripts/qa/campaign.py")])
        require(Path(python).is_file() and os.access(python, os.X_OK), "original_interpreter_missing")
        # Reconstruct only allowed options, then compare their parser meanings;
        # never execute an arbitrary command copied from a private receipt.
        expected = native_arguments(request, repo, output, python, settings)
        def options(arguments):
            result, i = {}, 2
            while i < len(arguments):
                key = arguments[i]
                require(key.startswith("--") and key not in result)
                if key == "--allow-shared-key-file":
                    result[key] = True
                    i += 1
                else:
                    require(i + 1 < len(arguments))
                    result[key] = arguments[i + 1]
                    i += 2
            return result
        actual, wanted = options(argv), options(expected)
        # Defaults recorded by the native parser are semantically identical.
        actual.pop("--inventory-timeout", None)
        for key in ("--job-seconds", "--timeout"):
            if key in actual and key in wanted:
                require(float(actual[key]) == float(wanted[key]))
                actual[key] = wanted[key]
        require(actual == wanted, "identity_mismatch")
        return {"repository": str(repo), "python": python, "argv": argv, "output": str(output),
                "provenance": "native_invocation"}
    # Old native receipts hash the exact sys.executable used by Python stages.
    candidates = list(dict.fromkeys([request.get("execution", {}).get("python"), sys.executable]))
    stage_specs = {"worker-http-process-controls": [str(output / "sdk/tests/campaigns/test_self_service_worker.py"),
        "--worker", str(output / "worker-bin/campaign-worker")],
        "context-http-controls": [str(output / "sdk/tests/campaigns/test_self_service_context_http.py"),
        "--worker", str(output / "worker-bin/campaign-worker")]}
    stages = [(name, tail, obj(output / "stages" / (name + ".json"), optional=True))
              for name, tail in stage_specs.items()]
    stages = [(name, tail, record) for name, tail, record in stages if record]
    require(stages, "original_interpreter_missing")
    for python in candidates:
        if not isinstance(python, str) or not Path(python).is_file() or not os.access(python, os.X_OK):
            continue
        if all(record.get("command_sha256") == sha256([python, *tail]) and
               record.get("cwd") == str(output / "sdk") for _, tail, record in stages):
            return {"repository": str(repo), "python": python,
                "argv": native_arguments(request, repo, output, python, settings), "output": str(output),
                "provenance": "verified_native_stage_hashes"}
    raise ProtocolError("original_interpreter_missing")


def context(request, *, verify_source=True):
    output = matching_output(request)
    plan, settings, owner = (obj(output / filename) for filename in ("plan.json", "settings.json", "owner.json"))
    validate_plan(plan, settings, owner)
    identity = {"run_id": request.get("run_id"), "source_sha": owner["operator_sha"],
                "plan_sha256": sha256(plan), "native_campaign_id": plan["campaign_id"]}
    if request["operation"] != "plan":
        require(all(request.get(key) == value for key, value in identity.items()), "identity_mismatch")
    execution = original_execution(request, output, owner, settings) if verify_source else None
    return output, plan, settings, owner, identity, execution


@contextmanager
def existing_lock(path):
    require(path.is_file() and not path.is_symlink())
    descriptor = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
    try:
        try:
            fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise ProtocolError("native_busy", retryable=True) from None
        yield
    finally:
        os.close(descriptor)


def verify_lineage(request, plan):
    from campaign_lineage import _snapshot
    parent = binding_path(request, "financial_parent")
    require("budget_lineage" in plan, "financial_lineage_changed")
    try:
        with existing_lock(parent / ".lock"):
            current = _snapshot(parent, plan["provider_budgets_usd_micros"],
                allowance_id=plan["budget_lineage"].get("budget_allowance", {}).get("id"))
            require(current == plan["budget_lineage"], "financial_lineage_changed")
            claim = obj(parent / "budget-successor.json", optional=True)
            if claim:
                require(claim == {"protocol": "nimagent-budget-continuation/1",
                    "campaign_id": plan["campaign_id"], "plan_sha256": sha256(plan)}, "financial_lineage_changed")
    except offline.CampaignError:
        raise ProtocolError("financial_lineage_changed") from None


def authorization(request, output, plan, *, required=False):
    expected = expected_authorization(plan)
    saved = obj(output / "authorization.json", optional=True)
    if saved:
        require(saved == expected, "authorization_mismatch")
        return {"authorized": True, "kind": "existing_receipt", "plan_sha256": sha256(plan),
                "receipt_sha256": sha256(saved), "publication_enabled": request.get("publication_enabled", True)}
    local = request.get("bindings", {}).get("authorization", {})
    path = local.get("path") if local.get("kind") == "authorization" else None
    scope = obj(absolute(path), optional=True) if path else None
    if scope is None:
        require(not required, "authorization_required")
        return {"authorized": False, "kind": "missing", "plan_sha256": sha256(plan)}
    allowed = scope.get("allowed_source_shas", [scope.get("source_sha")])
    require(scope.get("schema_version") == 1 and scope.get("adapter") == "nimagent" and
        scope.get("request_id") == request.get("campaign_request_id") and scope.get("parameters") == PARAMETERS and
        request.get("parameters") == PARAMETERS and isinstance(allowed, list) and plan["operator_sha"] in allowed and
        all(isinstance(item, str) and HEX40.fullmatch(item) for item in allowed) and
        scope.get("financial_parent") == str(binding_path(request, "financial_parent")) and
        scope.get("budget_allowance") == binding(request, "budget_allowance", "budget_allowance").get("id") and
        type(scope.get("max_posts")) is int and plan["max_posts"] <= scope["max_posts"] <= 384 and
        type(scope.get("publication")) is bool and
        (not request.get("publication_enabled", True) or scope["publication"]), "authorization_mismatch")
    require(plan["budget_lineage"].get("budget_allowance", {}).get("id") == scope["budget_allowance"] or
            scope["budget_allowance"] in plan["budget_lineage"].get("applied_budget_allowances", []), "authorization_mismatch")
    return {"authorized": True, "kind": "local_scope", "plan_sha256": sha256(plan),
            "receipt_sha256": sha256(expected), "scope_sha256": sha256(scope),
            "publication_enabled": request.get("publication_enabled", True)}


def read_budget(output, plan):
    path = output / "budget.sqlite3"
    if not path.exists():
        require(not (output / "receipts").exists() or not any((output / "receipts").iterdir()))
        return {"state": "not_started", "providers": {}, "reserved_posts": 0, "unresolved_attempt_ids": []}
    require(path.is_file() and not path.is_symlink())
    saved = obj(output / "authorization.json")
    require(saved == expected_authorization(plan))
    try:
        with sqlite3.connect(path.as_uri() + "?mode=ro", uri=True, timeout=1) as db:
            db.row_factory = sqlite3.Row
            db.execute("PRAGMA query_only=ON")
            db.execute("BEGIN")
            identity = json.loads(db.execute("SELECT identity FROM metadata WHERE singleton=1").fetchone()[0])
            require(identity.get("plan_sha256") == sha256(plan) and identity.get("campaign_id") == plan["campaign_id"] and
                    identity.get("authorization_sha256") == sha256(saved))
            rows = [dict(row) for row in db.execute("SELECT job_id,lane_id,status,reserved_usd_micros,charged_usd_micros,attempt_id FROM attempts ORDER BY attempt_id")]
    except (sqlite3.Error, TypeError, IndexError, ValueError):
        raise ProtocolError("invalid_evidence") from None
    lanes = {lane["id"]: lane for lane in plan["lanes"]}
    jobs = {job["id"]: job for job in plan["jobs"]}
    spent = dict(plan.get("provider_budget_carryover_usd_micros", {}))
    unresolved = []
    for row in rows:
        require(row["lane_id"] in lanes and row["job_id"] in jobs and jobs[row["job_id"]]["lane_id"] == row["lane_id"])
        require(row["status"] in {"reserved", "settled", "unknown", "auth_failed"})
        amount = row["charged_usd_micros"] if row["charged_usd_micros"] is not None else row["reserved_usd_micros"]
        require(type(amount) is int and amount >= 0)
        provider = lanes[row["lane_id"]]["provider"]
        spent[provider] = spent.get(provider, 0) + amount
        if row["status"] in {"reserved", "unknown", "auth_failed"}:
            unresolved.append(row["attempt_id"])
    providers = {name: {"limit_usd_micros": cap, "accounted_usd_micros": spent.get(name, 0),
                  "available_usd_micros": cap - spent.get(name, 0),
                  "holds_usd_micros": sum(row["reserved_usd_micros"] for row in rows
                      if lanes[row["lane_id"]]["provider"] == name and row["status"] in {"reserved", "unknown", "auth_failed"}),
                  "carryover_usd_micros": plan.get("provider_budget_carryover_usd_micros", {}).get(name, 0)}
                 for name, cap in sorted(plan["provider_budgets_usd_micros"].items())}
    return {"state": "holds_preserved" if unresolved else "accounted", "providers": providers,
        "reserved_posts": len(rows), "unresolved_attempt_ids": unresolved,
        "inherited_unresolved_attempts": plan.get("budget_lineage", {}).get("unresolved_attempts", 0),
        "cleanup_allowed": not unresolved}


def bridge_dir(output, *, create=False):
    path = output.parent / (".omnitest-native-" + hashlib.sha256(str(output).encode()).hexdigest()[:20])
    require(not path.is_symlink())
    if create:
        path.mkdir(mode=0o700, exist_ok=True)
        require(path.stat().st_uid == os.geteuid() and not path.stat().st_mode & 0o077)
    return path


def identity_text(record):
    return f"{record['pid']}:{record['boot_id']}:{record['start_ticks']}"


def process_records(output, plan):
    rows = []
    controller = obj(bridge_dir(output) / "controller.json", optional=True)
    if controller and processes.alive(controller.get("process")):
        require(controller.get("plan_sha256") == sha256(plan))
        rows.append(dict(controller["process"], role="controller", verified=True))
    for directory in (output / "receipts", output / "stages", output / "offline/receipts"):
        if not directory.exists():
            continue
        require(directory.is_dir() and not directory.is_symlink())
        for path in sorted(directory.glob("*.json")):
            record = obj(path)
            process = record.get("process_identity")
            if processes.alive(process):
                rows.append(dict(process, role="worker", verified=True))
            elif not isinstance(process, dict) and record.get("status") == "running" and offline.process_group_alive(record.get("pid")):
                rows.append({"pid": record["pid"], "role": "legacy_worker", "verified": False})
    unique = {}
    for row in rows:
        unique[row["pid"]] = row
    if not unique and (output / ".lock").is_file():
        try:
            with existing_lock(output / ".lock"):
                pass
        except ProtocolError as failure:
            if failure.code != "native_busy":
                raise
            unique[0] = {"pid": 0, "role": "legacy_controller", "verified": False}
    return list(unique.values())


def status(request, output, plan, owner):
    summary = obj(output / "summary.json", optional=True)
    records = []
    for job in plan["jobs"]:
        record = obj(output / "receipts" / (job["id"] + ".json"), optional=True)
        if record:
            require(record.get("plan_sha256") == sha256(plan) and record.get("job_id") == job["id"])
            require(record.get("status") in {"running", "passed", "failed", "timeout", "interrupted", "indeterminate", "blocked", "invalid_harness", "launch_error"})
            if record["status"] != "running":
                require(offline.file_hash(output / "logs" / (job["id"] + ".log")) == record.get("log_sha256"))
                for field, location in (("result_sha256", "results"), ("private_evidence_sha256", "private-evidence")):
                    if record.get(field):
                        extension = ".zip" if location == "private-evidence" else ".json"
                        require(offline.file_hash(output / location / (job["id"] + extension)) == record[field])
            records.append(record)
    counts = dict(sorted(Counter(row["status"] for row in records).items()))
    complete = bool(summary and summary.get("complete"))
    if summary:
        require(summary.get("plan_sha256") == sha256(plan) and summary.get("campaign_id") == plan["campaign_id"] and
                type(summary.get("complete")) is bool and type(summary.get("qualified")) is bool and
                type(summary.get("source_clean")) is bool and summary.get("expected") == len(plan["jobs"]))
    if complete:
        require(len(records) == len(plan["jobs"]) and summary.get("recorded") == len(records) and
                "running" not in counts and summary.get("counts") == counts)
        qualified = summary["source_clean"] and sum(counts.get(name, 0) for name in ("passed", "failed")) == len(records)
        require(summary["qualified"] == qualified)
    live = process_records(output, plan)
    pause = obj(bridge_dir(output) / "pause.json", optional=True)
    prepared = obj(output / "preflight.json", optional=True)
    if prepared:
        require(prepared.get("plan_sha256") == sha256(plan) and prepared.get("paid_requests") == 0)
    state = ("running" if live else "completed" if complete else "paused" if pause else
             "interrupted" if records else "prepared" if prepared else "planned")
    publication = obj(output / "publication-result.json", optional=True)
    pub_state = "published" if publication and publication.get("verified") is True else "pending" if complete else "not_ready"
    if not request.get("publication_enabled", True):
        pub_state = "disabled"
    # Public receipt fields are allowlisted; no raw native error/log content.
    receipt = {key: publication[key] for key in ("branch", "campaign_id", "manifest_sha256", "files")
               if publication and key in publication and isinstance(publication[key], (str, bool))}
    if publication and publication.get("verified") is True:
        require(publication.get("source_plan_sha256") == sha256(plan))
        receipt.update(commit=publication.get("remote_commit"), path="campaigns/" + plan["campaign_id"] + "/",
                       files=publication.get("files", {}))
    return {"execution": {"state": state, "complete": complete,
                "resumable": not complete and not live and not pause,
                "live_processes": [{"pid": row["pid"], "identity": identity_text(row) if row["verified"] else "",
                                    "role": row["role"], "verified": row["verified"]} for row in live]},
        "harness": {"qualified": bool(complete and summary.get("qualified")),
                    "source_clean": bool(summary.get("source_clean", True)) if summary else True,
                    "invalid_harness": bool(counts.get("invalid_harness"))},
        "results": {"counts": counts, "total": len(plan["jobs"]), "recorded": len(records)},
        "budget": read_budget(output, plan), "publication": {"state": pub_state, "receipt": receipt},
        "references": {"plan": str(output / "plan.json"), "summary": str(output / "summary.json"),
                       "preflight": str(output / "preflight.json"), "bundle": str(output / "publication/bundle.json")}}


def projection(request, output, plan, owner, execution):
    view = status(request, output, plan, owner)
    auth = authorization(request, output, plan)
    state = view["execution"]["state"]
    if state == "running":
        recovery = {"action": "observe", "allowed": False, "reason_code": "native_busy"}
    elif state == "completed":
        recovery = {"action": "finalize", "allowed": True, "reason_code": "execution_complete"}
    elif state == "paused" and not request.get("resume_requested", False):
        recovery = {"action": "blocked", "allowed": False, "reason_code": "operator_paused"}
    elif view["harness"]["invalid_harness"] or view["results"]["counts"].get("interrupted"):
        recovery = {"action": "blocked", "allowed": False, "reason_code": "native_harness_refused"}
    elif not auth["authorized"]:
        recovery = {"action": "blocked", "allowed": False, "reason_code": "authorization_required"}
    else:
        recovery = {"action": "resume", "allowed": True, "reason_code": "native_reconciliation"}
    return {"execution": execution, "status": view, "recovery": recovery, "authorization": auth}


@contextmanager
def ownership(request):
    record = request.get("ownership")
    require(isinstance(record, dict), "ownership_required")
    paths = {key: absolute(record.get(key), exists=True) for key in ("lock_path", "gate_path", "permit_path")}
    receipt_path = absolute(record.get("receipt_path"))
    require(len(set(paths.values()) | {receipt_path}) == 4, "ownership_required")
    gate = os.open(paths["gate_path"], os.O_RDWR | os.O_NOFOLLOW)
    lifetime = None
    try:
        deadline = time.monotonic() + 5.0
        while True:
            try:
                fcntl.flock(gate, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                require(time.monotonic() < deadline, "native_busy")
                time.sleep(0.05)
        lifetime = os.open(paths["lock_path"], os.O_RDWR | os.O_NOFOLLOW)
        try:
            fcntl.flock(lifetime, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise ProtocolError("native_busy", retryable=True) from None
        permit = obj(paths["permit_path"])
        require(permit.get("allowed") is True and
                all(permit.get(key) == request.get(key) for key in (*IDS, "generation")), "ownership_revoked")
        yield lifetime, receipt_path, gate
    finally:
        if lifetime is not None:
            os.close(lifetime)
        os.close(gate)


def run_native(request, execution, mode, *, lifetime=None, receipt_path=None, gate=None):
    output = Path(execution["output"])
    state = bridge_dir(output, create=True)
    argv = list(execution["argv"]) + [mode]
    if mode == "--live":
        argv += ["--authorize-plan", request["plan_sha256"]]
    if not request.get("publication_enabled", True):
        source = Path(execution["repository"]) / "scripts/qa/campaign.py"
        tree = ast.parse(source.read_text())
        supported = any(isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute) and
            node.func.attr == "add_argument" and any(isinstance(arg, ast.Constant) and arg.value == "--no-publish"
                                                    for arg in node.args) for node in ast.walk(tree))
        require(supported, "no_publish_unsupported")
        argv.append("--no-publish")
    env = sanitized_environment()
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    if lifetime is not None:
        env["NIMAGENT_CAMPAIGN_LOCK_FD"] = str(lifetime)
    log = state / ("operation-" + hashlib.sha256(request["request_id"].encode()).hexdigest() + ".log")
    pipe_read, pipe_write = os.pipe()
    child = None
    try:
        with log.open("xb") as stream:
            child = subprocess.Popen([execution["python"], "-B", "-c", offline.START_GATE, str(pipe_read), *argv],
                cwd=execution["repository"], env=env, stdin=subprocess.DEVNULL, stdout=stream, stderr=subprocess.STDOUT,
                start_new_session=True, pass_fds=tuple(fd for fd in (pipe_read, lifetime) if fd is not None))
            os.close(pipe_read)
            pipe_read = None
            process = processes.identity(child.pid)
            require(process is not None, "native_refused")
            record = {key: request.get(key) for key in (*IDS, "generation")}
            record.update(pid=child.pid, identity=identity_text(process), process=process,
                          execution=execution, operation=request["operation"])
            offline.atomic_json(state / "controller.json", record)
            if receipt_path:
                offline.atomic_json(receipt_path, {key: record[key] for key in (*IDS, "generation", "pid", "identity")})
            if gate is not None:
                fcntl.flock(gate, fcntl.LOCK_UN)
            os.write(pipe_write, b"1")
            os.close(pipe_write)
            pipe_write = None
            code = child.wait()
            stream.flush()
            os.fsync(stream.fileno())
            return code
    finally:
        for fd in (pipe_read, pipe_write):
            if fd is not None:
                os.close(fd)
        # Do not kill an owned native runner if this transport is interrupted.
        # Its inherited lock and native receipts remain the recovery authority.


def export_bundle(request, output, plan):
    from campaign_publication import load_public_bundle, prepare_public_bundle
    try:
        if (output / "publication/bundle.json").exists():
            bundle = load_public_bundle(output)
        else:
            # Initial scanning reads only the native selected credentials. It
            # never sends a request and never invokes the native live runner.
            from campaign_credentials import load_credentials
            from campaign_budget import Ledger
            creds = credentials_binding(request)
            keys = load_credentials([name.upper() + "_API_KEY" for name in plan["provider_budgets_usd_micros"]],
                key_file=Path(creds["key_file"]), allow_shared_file=creds.get("allow_shared_key_file", False))
            records = [obj(output / "receipts" / (job["id"] + ".json")) for job in plan["jobs"]]
            ledger = Ledger(output / "budget.sqlite3", plan, sha256(expected_authorization(plan)))
            bundle = prepare_public_bundle(output, plan, records,
                {"summary": ledger.summary(), "attempts": ledger.attempts()}, list(keys.values()))
        require(bundle["source_plan_sha256"] == sha256(plan) and bundle["campaign_id"] == plan["campaign_id"])
        return {"bundle_dir": bundle["bundle_dir"], "manifest_sha256": bundle["manifest_sha256"],
                "files": dict(sorted(bundle["files"].items())),
                "complete": bundle["complete"], "indeterminate": bundle["indeterminate"]}
    except (offline.CampaignError, ValueError, OSError):
        raise ProtocolError("bundle_unavailable") from None


def perform(request):
    operation = request["operation"]
    if operation == "describe":
        return {}, {"adapter": "nimagent", "capabilities": dict.fromkeys(sorted(OPERATIONS), True) |
            {"no_publish": True, "idempotent_start": True, "financial_authority": "nimagent", "credential_mode": "delegated"},
            "financial_authority": "nimagent", "credential_mode": "delegated",
            "parameters": PARAMETERS, "status_schema": "nimagent-native-status/1"}
    require(request.get("parameters") == PARAMETERS, "invalid_request")
    if operation == "plan":
        output = matching_output(request)
        if not (output / "plan.json").exists():
            repo = absolute(request.get("execution", {}).get("repository"), exists=True)
            revision = git_revision(repo)
            if request.get("source_sha"):
                require(request["source_sha"] == revision, "source_changed")
            python = request.get("execution", {}).get("python") or sys.executable
            execution = {"repository": str(repo), "output": str(output), "python": python,
                         "argv": native_arguments(request, repo, output, python)}
            code = run_native(request, execution, "--plan")
            require(code == 0, "native_refused")
        output, plan, settings, owner, identity, execution = context(request)
        verify_lineage(request, plan)
        return identity, projection(request, output, plan, owner, execution)
    output, plan, settings, owner, identity, execution = context(request)
    data = projection(request, output, plan, owner, execution)
    if operation in {"status", "reconcile"}:
        if operation == "reconcile" and data["recovery"]["allowed"] and not data["status"]["execution"]["complete"]:
            verify_lineage(request, plan)
        return identity, data
    require(isinstance(request.get("idempotency_key"), str) and request["idempotency_key"], "invalid_request")
    state = bridge_dir(output, create=True)
    key = hashlib.sha256(request["idempotency_key"].encode()).hexdigest()
    receipt_path = state / ("operation-" + key + ".json")
    intent = {name: request.get(name) for name in (*IDS, "operation", "generation", "parameters", "bindings", "publication_enabled")}
    prior = obj(receipt_path, optional=True)
    if prior:
        require(prior.get("intent_sha256") == sha256(intent), "identity_mismatch")
        if prior.get("complete") and operation not in {"export", "publish"}:
            return identity, projection(request, output, plan, owner, execution) | prior.get("extra", {})
        if not prior.get("complete") and operation in {"start", "resume", "prepare"}:
            raise ProtocolError("operation_incomplete")
    if operation in {"start", "resume"}:
        require(data["authorization"]["authorized"], "authorization_required")
        require(not data["status"]["execution"]["live_processes"], "native_busy")
        if data["status"]["execution"]["complete"]:
            return identity, data
        require(data["recovery"]["allowed"], "native_refused")
        verify_lineage(request, plan)
        with ownership(request) as (lock, owned_receipt, gate):
            # Validate the authority again inside the exclusive launch gate.
            authorization(request, output, plan, required=True)
            current = obj(receipt_path, optional=True)
            if current:
                require(current.get("intent_sha256") == sha256(intent), "identity_mismatch")
                require(current.get("complete") is True, "operation_incomplete")
                return identity, projection(request, output, plan, owner, execution)
            require(not process_records(output, plan), "native_busy")
            offline.atomic_json(receipt_path, {"intent_sha256": sha256(intent), "complete": False})
            pause = state / "pause.json"
            if pause.exists():
                require(operation == "resume" and request.get("resume_requested") is True)
                pause.unlink()
            code = run_native(request, execution, "--live", lifetime=lock, receipt_path=owned_receipt, gate=gate)
        # A failed push does not invalidate already sealed execution evidence.
        complete = (obj(output / "summary.json", optional=True) or {}).get("complete") is True
        require(code in {0, 1, 130} or complete, "native_refused")
    elif operation == "prepare":
        require(not data["status"]["execution"]["live_processes"], "native_busy")
        if not data["status"]["execution"]["complete"]:
            offline.atomic_json(receipt_path, {"intent_sha256": sha256(intent), "complete": False})
            require(run_native(request, execution, "--prepare") == 0, "native_refused")
    elif operation == "stop":
        rows = process_records(output, plan)
        require(all(row["verified"] for row in rows), "stop_unproven")
        require(processes.stop_owned(rows), "stop_incomplete")
        offline.atomic_json(state / "pause.json", {**identity, "generation": request.get("generation"), "reason": "operator_stop"})
    elif operation in {"export", "publish"}:
        require(data["status"]["execution"]["complete"] and not data["status"]["execution"]["live_processes"], "bundle_unavailable")
        if operation == "publish":
            require(request.get("publication_enabled", True), "publication_disabled")
            from campaign_publication import PublicationError, load_public_bundle, publish_bundle
            exported = export_bundle(request, output, plan)
            try:
                result = publish_bundle(load_public_bundle(output), Path(execution["repository"]),
                                        remote=plan["publication"]["remote"], branch=plan["publication"]["branch"])
                offline.atomic_json(output / "publication-result.json", result)
            except PublicationError as failure:
                state_name = "conflict" if str(failure) == "Remote campaign identity already contains different evidence" else "pending"
                extra = {"export": exported, "publication": {"state": state_name, "receipt": {}}}
                offline.atomic_json(receipt_path, {"intent_sha256": sha256(intent), "complete": False, "extra": extra})
                return identity, projection(request, output, plan, owner, execution) | extra
        else:
            exported = export_bundle(request, output, plan)
        extra = {"export": exported}
        if operation == "publish":
            extra["publication"] = projection(request, output, plan, owner, execution)["status"]["publication"]
        offline.atomic_json(receipt_path, {"intent_sha256": sha256(intent), "complete": True, "extra": extra})
        return identity, projection(request, output, plan, owner, execution) | extra
    offline.atomic_json(receipt_path, {"intent_sha256": sha256(intent), "complete": True})
    return identity, projection(request, output, plan, owner, execution)


def dispatch(request):
    require(isinstance(request, dict) and request.get("protocol") == PROTOCOL and request.get("operation") in OPERATIONS,
            "invalid_request")
    require(request.get("adapter", "nimagent") == "nimagent", "invalid_request")
    require(isinstance(request.get("request_id"), str) and 0 < len(request["request_id"]) <= 200, "invalid_request")
    operation = request["operation"]
    if operation != "describe":
        require(isinstance(request.get("run_id"), str) and request["run_id"], "invalid_request")
    if operation not in {"describe", "plan"}:
        require(all(isinstance(request.get(key), str) and request[key] for key in IDS), "invalid_request")
    if "publication_enabled" in request:
        require(type(request["publication_enabled"]) is bool, "invalid_request")
    identity, data = perform(request)
    return {"protocol": PROTOCOL, "adapter": "nimagent", "operation": operation, "request_id": request["request_id"],
            **{key: request.get(key) for key in (*IDS, "idempotency_key", "campaign_request_id", "generation")},
            **identity, "ok": True, "data": data}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--request", required=True, type=Path)
    parser.add_argument("--response", required=True, type=Path)
    args = parser.parse_args(argv)
    os.umask(0o077)
    request = {}
    try:
        request = obj(args.request)
        result = dispatch(request)
    except (ProtocolError, offline.CampaignError, ValueError, OSError, KeyError, TypeError, subprocess.SubprocessError) as error:
        failure = error if isinstance(error, ProtocolError) else ProtocolError("invalid_evidence")
        result = {"protocol": PROTOCOL, "adapter": "nimagent", "operation": request.get("operation"), "request_id": request.get("request_id"),
            **{key: request.get(key) for key in (*IDS, "idempotency_key", "campaign_request_id", "generation")},
            "ok": False, "error": {"code": failure.code, "message": SAFE_MESSAGES[failure.code],
                                     "retryable": failure.retryable}, "data": {}}
    offline.atomic_json(args.response, result)
    return 0 if result["ok"] else 2


if __name__ == "__main__":
    raise SystemExit(main())

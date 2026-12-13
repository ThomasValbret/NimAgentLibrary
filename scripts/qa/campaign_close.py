"""Close an authorized context campaign without replay, inference or refunds."""
from __future__ import annotations

from pathlib import Path
import os

import campaign as offline
from campaign_budget import Ledger, validate_plan
import campaign_live as live
from campaign_plan import PROTOCOL, sha256


def _require(condition, message):
    if not condition:
        raise offline.CampaignError(message)


def _identity(output, env):
    plan = validate_plan(offline.read_json(output / "plan.json"))
    owner = offline.read_json(output / "owner.json")
    settings = offline.read_json(output / "settings.json")
    _require(plan.get("protocol") == PROTOCOL and plan.get("version") == "context"
             and settings.get("version") == "context", "Closure is scoped to frozen context campaigns")
    _require(owner.get("protocol") == PROTOCOL
             and owner.get("campaign_id") == plan["campaign_id"]
             and owner.get("sdk_sha") == plan["sdk_sha"]
             and owner.get("operator_sha") == plan["harness_sha"]
             and owner.get("settings_sha256") == sha256(settings)
             and isinstance(owner.get("repository"), str)
             and Path(owner["repository"]).is_absolute(),
             "Closure ownership differs from its frozen plan or settings")
    _require((output / "authorization.json").is_file(),
             "Closure requires an existing exact-plan authorization")
    authorization = live.authorize(plan, output)
    checkout = output / "sdk"
    _require(checkout.is_dir() and not checkout.is_symlink(), "Closure requires its existing SDK checkout")
    _require(offline.clean_revision(checkout, env) == plan["sdk_sha"],
             "Closure SDK checkout differs from the frozen revision")
    return plan, authorization


def close_incomplete(output, env):
    """Seal missing outcomes while retaining every original receipt and hold.

    Git is used only to verify the existing checkout. No credentials, worker,
    model, provisioning, qualification test or publication action is invoked.
    """
    output = Path(output).absolute()
    _require(output.is_dir() and not output.is_symlink(), "Existing campaign output required for closure")
    with offline.campaign_lock(output):
        plan, authorization = _identity(output, env)
        already_closed = None
        if (output / "summary.json").exists():
            previous = offline.read_json(output / "summary.json")
            _require(previous.get("plan_sha256") == sha256(plan),
                     "Closure summary differs from its frozen plan")
            if previous.get("complete") is True:
                _require(previous.get("closed_without_replay") is True,
                         "Campaign is already complete; keep its summary and budget lineage unchanged")
                already_closed = previous
        receipts = output / "receipts"
        logs = output / "logs"
        for directory in (receipts, logs):
            _require(not directory.is_symlink(), "Unsafe closure evidence directory")
        expected = {job["id"] + ".json" for job in plan["jobs"]}
        if receipts.exists():
            _require(all(path.name in expected for path in receipts.iterdir()),
                     "Unexpected receipt outside the frozen job catalogue")
        existing = {}
        # Refuse every live process before recovering even one stale receipt.
        for job in plan["jobs"]:
            path = receipts / (job["id"] + ".json")
            if path.exists() or path.is_symlink():
                record = offline.read_json(path)
                _require(not offline.process_group_alive(record.get("pid")),
                         "A prior worker is still running; closure refused")
                existing[job["id"]] = record
        _require((output / "budget.sqlite3").exists() or not existing,
                 "Missing financial ledger cannot be reconstructed from worker outcomes")
        # Validate all immutable terminal evidence before stale-running recovery.
        for job in plan["jobs"]:
            record = existing.get(job["id"])
            if record is not None and record.get("status") != "running":
                live.inspect_live_receipt(receipts / (job["id"] + ".json"), job, plan, output)
        if already_closed is not None:
            _require(len(existing) == len(plan["jobs"]) and
                     all(record.get("status") != "running" for record in existing.values()),
                     "Completed closure has missing or running receipts")
            # Its SHA may already bind a successor. Do not regenerate even a
            # semantically equivalent summary under a newer output schema.
            return already_closed
        ledger = Ledger(output / "budget.sqlite3", plan, authorization)
        attempts = ledger.attempts()
        attempted = {row["job_id"] for row in attempts}
        _require(attempted <= {job["id"] for job in plan["jobs"]}, "Ledger contains an unknown frozen job")
        offline.private_subdirectory(receipts)
        offline.private_subdirectory(logs)
        records = []
        for job in plan["jobs"]:
            path = receipts / (job["id"] + ".json")
            if job["id"] in existing:
                record = live.inspect_live_receipt(path, job, plan, output)
            else:
                uncertain = job["id"] in attempted
                message = ("Campaign closed without replay. A physical request has no worker receipt; "
                           "its outcome remains indeterminate and its accounted allowance is retained.\n"
                           if uncertain else
                           "Campaign closed by the operator before this job started; no worker or inference was launched.\n")
                log = logs / (job["id"] + ".log")
                artifacts = [(output / "results" / (job["id"] + ".json"), "result_sha256"),
                             (output / "private-evidence" / (job["id"] + ".zip"), "private_evidence_sha256")]
                if not uncertain:
                    _require(not any(item.exists() or item.is_symlink() for item, _ in artifacts)
                             and not (output / "scratch" / job["id"]).exists(),
                             "Unidentified worker evidence cannot be declared unstarted")
                if log.exists() or log.is_symlink():
                    _require(not log.is_symlink() and (uncertain or log.read_text() == message),
                             "Unidentified log cannot be replaced during closure")
                else:
                    with log.open("x", encoding="utf-8") as stream:
                        stream.write(message)
                        stream.flush()
                        os.fsync(stream.fileno())
                    directory = os.open(logs, os.O_RDONLY | os.O_DIRECTORY)
                    try:
                        os.fsync(directory)
                    finally:
                        os.close(directory)
                record = {"protocol": PROTOCOL, "plan_sha256": sha256(plan),
                          "job_id": job["id"], "id": job["id"], "lane_id": job["lane_id"],
                          "case_id": job["case_id"], "architecture": job["architecture"],
                          "repetition": job["repetition"], "round": job.get("round", 1),
                          "status": "indeterminate" if uncertain else "blocked",
                          "failure_class": "indeterminate" if uncertain else "operator_closed",
                          "pid": None, "returncode": None, "log_sha256": offline.file_hash(log)}
                if not uncertain:
                    record["elapsed_seconds"] = 0
                for key in ("composition_policy", "pair_id", "pair_position", "corpus_target_tokens"):
                    if key in job:
                        record[key] = job[key]
                for artifact, key in artifacts:
                    if artifact.exists() or artifact.is_symlink():
                        record[key] = offline.file_hash(artifact)
                offline.atomic_json(path, record)
            # Reserved requests become unknown; their full reservation is kept.
            ledger.close_job(job["id"])
            records.append(record)
        summary = live.write_summary(plan, output, records, ledger.summary(), source_clean=True)
        summary.update(closed_without_replay=True,
                       closure_scope="operator closure of an authorized context campaign; preserved outcomes and conservative holds; unstarted jobs blocked; no replay")
        offline.atomic_json(output / "summary.json", summary)
        return summary

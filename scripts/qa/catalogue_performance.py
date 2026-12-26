"""Read-only, credential-free performance observations, including legacy C05g plans.

No SDK import, network, campaign lock, process signals or SQLite writes. A live
snapshot is not a sealed receipt: files and ledger may advance during sampling.
"""
from __future__ import annotations

import argparse
from collections import Counter, defaultdict
from contextlib import closing
import hashlib
import json
import math
import os
from pathlib import Path
import re
import sqlite3
import statistics
import time
import zipfile

STATUSES = {"running", "passed", "failed", "blocked", "indeterminate", "invalid_harness",
            "timeout", "interrupted", "launch_error"}
TIMING_KEYS = ("provider_ms", "ledger_reserve_ms", "ledger_finish_ms", "inference_queue_ms")
LABEL = re.compile(r"[A-Za-z0-9._:/-]{1,160}\Z")
JOB = re.compile(r"[A-Za-z0-9._-]{1,240}\Z")
MAX_JOURNAL = 32 * 1024 * 1024


def digest(obj):
    return hashlib.sha256(json.dumps(obj, sort_keys=True, separators=(",", ":"), allow_nan=False).encode()).hexdigest()


def number(value):
    return float(value) if type(value) in (float, int) and math.isfinite(value) and value >= 0 else None


def label(value):
    return value if isinstance(value, str) and LABEL.fullmatch(value) else "unknown"


def stats(values):
    values = sorted(v for v in values if v is not None)
    if not values:
        return {"n": 0, "total": None, "p50": None, "p90": None, "max": None}
    return {"n": len(values), "total": round(sum(values), 3),
            "p50": round(statistics.median(values), 3),
            "p90": round(values[math.ceil(.9 * len(values))-1], 3),
            "max": round(values[-1], 3)}


def journal_durations(path, expected):
    result = defaultdict(list)
    if not isinstance(expected, str) or not path.is_file():
        return result
    with path.open("rb") as stream:
        if hashlib.file_digest(stream, "sha256").hexdigest() != expected:
            return result
    with zipfile.ZipFile(path) as archive:
        for member in archive.infolist():
            if not re.fullmatch(r"private/[A-Za-z0-9_-]+-journal\.json", member.filename):
                continue
            if member.file_size > MAX_JOURNAL:
                continue
            events = json.loads(archive.read(member))
            if not isinstance(events, list):
                continue
            child = bool(re.fullmatch(r"private/[A-Za-z0-9_-]+-child-[0-9]+-journal\.json", member.filename))
            for event in events:
                if not isinstance(event, dict):
                    continue
                duration = number(event.get("durationMs"))
                kind = event.get("kind")
                if kind == "jekInferenceCompleted":
                    result["sdk_inference_ms"].append(duration)
                    if child: result["sdk_child_inference_ms"].append(duration)
                elif kind == "jekToolCompleted":
                    attrs = event.get("attributes") or {}
                    tool = attrs.get("toolName") if isinstance(attrs, dict) else None
                    key = "sdk_delegation_wait_ms" if tool == "consultWorkspace" else "sdk_verify_command_ms" if tool == "workCommand" else "sdk_other_tool_ms"
                    result[key].append(duration)
    return result


def observe(output: Path, *, journals=False, plan=None, records=None):
    output = output.resolve()
    plan = plan if plan is not None else json.loads((output / "plan.json").read_bytes())
    verified = {row["job_id"]: row for row in records} if records is not None else None
    identity = digest(plan)
    lanes = {lane["id"]: label(lane["model"]) for lane in plan["lanes"]}
    jobs = {job["id"]: job for job in plan["jobs"]}
    if len(jobs) != len(plan["jobs"]) or any(not JOB.fullmatch(jid) for jid in jobs):
        raise ValueError("Invalid frozen job identities")
    ledger = defaultdict(list)
    ledger_status = "absent"
    db = output / "budget.sqlite3"
    if db.is_file():
        try:
            with closing(sqlite3.connect(db.as_uri() + "?mode=ro", uri=True, timeout=1)) as conn:
                conn.execute("PRAGMA query_only=ON")
                row = conn.execute("SELECT identity FROM metadata WHERE singleton=1").fetchone()
                if not row or json.loads(row[0]).get("plan_sha256") != identity:
                    raise ValueError("Ledger identity mismatch")
                for jid, status, http, cost in conn.execute(
                        "SELECT job_id,status,http_status,COALESCE(charged_usd_micros,reserved_usd_micros) FROM attempts"):
                    if jid in jobs:
                        ledger[jid].append((status, http, cost))
                ledger_status = "observed"
        except (sqlite3.Error, ValueError):
            ledger.clear()
            ledger_status = "unavailable"
    groups = {}
    unavailable = 0
    now = time.time()

    def group(key):
        return groups.setdefault(key, {"states": Counter(), "timing": defaultdict(list), "http": Counter(),
                                       "widths": Counter(), "posts": 0, "cost": 0, "exhausted_failed": 0,
                                       "unknown_posts": 0, "observed_journals": 0})

    for jid, job in jobs.items():
        targets = [group(("model", lanes[job["lane_id"]])),
                   group(("configuration", lanes[job["lane_id"]], label(job.get("architecture")),
                          label(job.get("case_id")), label(job.get("catalogue_ranking", "stable")),
                          label(job.get("placement")), label(job.get("editor_mode", "exact"))) + ((label(job["effort_mode"]),) if "effort_mode" in job else ()))]
        receipt = output / "receipts" / (jid + ".json")
        record = {}
        stamp = None
        try:
            if verified is not None:
                if jid not in verified:
                    raise FileNotFoundError
                record = verified[jid]
            else:
                with receipt.open("rb") as stream:
                    stamp = os.fstat(stream.fileno()).st_mtime
                    record = json.load(stream)
            if (record.get("plan_sha256") != identity or record.get("job_id") != jid or
                    record.get("status") not in STATUSES):
                raise ValueError("Receipt identity mismatch")
        except FileNotFoundError:
            record = {}
        except (OSError, ValueError, AttributeError):
            unavailable += 1
            record = {"status": "unavailable"}
        state = record.get("status", "not_seen")
        metrics = record.get("metrics") or {}
        timing = defaultdict(list)
        if state == "running" and stamp is not None:
            timing["running_receipt_age_ms"].append(max(0, (now-stamp)*1000))
        else:
            wall = number(record.get("elapsed_seconds"))
            timing["worker_wall_ms"].append(None if wall is None else wall*1000)
            sdk = number(metrics.get("elapsed_ms"))
            timing["sdk_run_ms"].append(sdk)
            timing["worker_outside_sdk_ms"].append(wall*1000-sdk if wall is not None and sdk is not None and wall*1000 >= sdk else None)
            timing["sdk_inferences"].append(number(metrics.get("inferences")))
            for manifest in metrics.get("context_manifests", []):
                if isinstance(manifest, dict):
                    preparation = number(manifest.get("catalogue_preparation_us"))
                    timing["catalogue_preparation_ms"].append(None if preparation is None else preparation/1000)
            perf = record.get("performance") or {}
            for key in TIMING_KEYS:
                values = perf.get(key, [])
                if isinstance(values, list):
                    timing[key].extend(number(v) for v in values)
            if journals and record.get("private_evidence_sha256"):
                try:
                    for key, values in journal_durations(output / "private-evidence" / (jid+".zip"),
                                                         record["private_evidence_sha256"]).items():
                        timing[key].extend(values)
                except (OSError, ValueError, zipfile.BadZipFile):
                    unavailable += 1
        attempts = ledger[jid]
        # Saturated failed missions are candidates for REVIEW, never a proof
        # that a configuration is useless and never an automatic stop.
        exhausted = state == "failed" and len(attempts) >= job.get("max_posts", math.inf)
        width = record.get("execution_parallelism")
        for g in targets:
            g["states"][state] += 1
            for key, values in timing.items():
                g["timing"][key].extend(values)
            g["posts"] += len(attempts)
            g["cost"] += sum(cost or 0 for _, _, cost in attempts)
            g["unknown_posts"] += sum(st in {"reserved", "unknown"} for st, _, _ in attempts)
            g["http"].update(str(http) if type(http) is int else "unknown" for _, http, _ in attempts)
            g["exhausted_failed"] += int(exhausted)
            g["observed_journals"] += int(bool(timing.get("sdk_inference_ms") or timing.get("sdk_other_tool_ms") or timing.get("sdk_verify_command_ms")))
            if type(width) is int and 1 <= width <= 64:
                g["widths"][str(width)] += 1
    def project(g):
        return {"states": dict(g["states"]), "timing": {k: stats(v) for k,v in sorted(g["timing"].items())},
                "physical_posts": g["posts"] if ledger_status == "observed" else None,
                "accounted_usd_micros": g["cost"] if ledger_status == "observed" else None,
                "unknown_posts": g["unknown_posts"] if ledger_status == "observed" else None,
                "http_statuses": dict(g["http"]), "admission_widths": dict(g["widths"]),
                "failed_at_post_ceiling": g["exhausted_failed"] if ledger_status == "observed" else None,
                "observed_journals": g["observed_journals"]}
    return {"schema": "nimagent.catalogue-performance/1", "plan_sha256": identity,
            "snapshot": "read_only_non_atomic_live_observation" if verified is None else "verified_receipts", "planned": len(jobs),
            "configured_parallelism": plan["settings"].get("parallelism", 1),
            "request_timeout_seconds": plan.get("request_seconds"),
            "ledger": ledger_status, "unavailable_evidence": unavailable,
            "by_model": [{"model": key[1], **project(g)} for key,g in sorted(groups.items()) if key[0]=="model"],
            "by_configuration": [dict(zip(("model","architecture","case","ranking","placement","editor_mode","effort_mode"),key[1:]), **project(g))
                                 for key,g in sorted(groups.items()) if key[0]=="configuration"]}


def find_plan(card, state):
    matches = sorted(state.glob(f"plans/*/{card}/output/plan.json"))
    if len(matches) != 1:
        raise ValueError("No unique campaign plan; use --output explicitly")
    return matches[0].parent


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    choose = parser.add_mutually_exclusive_group(required=True)
    choose.add_argument("--output", type=Path)
    choose.add_argument("--card", type=int)
    parser.add_argument("--state", type=Path, default=Path(os.environ.get(
        "OMNITEST_HOME", str(Path.home()/".local/state/omnitest"))))
    parser.add_argument("--journals", action="store_true", help="Also read verified completed journal ZIPs")
    parser.add_argument("--detail", action="store_true", help="Include each exact configuration")
    args = parser.parse_args()
    output = args.output or find_plan(args.card, args.state)
    report = observe(output, journals=args.journals)
    if not args.detail:
        report.pop("by_configuration")
    print(json.dumps(report, indent=2, allow_nan=False))


if __name__ == "__main__":
    main()

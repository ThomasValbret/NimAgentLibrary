#!/usr/bin/env python3
"""Regenerate public reports from an exactly identified terminal C05g ledger.

Never runs the worker, loads credentials, contacts providers, resumes a
plan, or writes to the original evidence directory. Partial terminal sets
stay explicitly incomplete.
"""
import argparse
from collections import Counter
from contextlib import closing, contextmanager
import fcntl
import json
import os
from pathlib import Path
import re
import sqlite3
import stat
import sys
import tempfile

sys.dont_write_bytecode = True

import campaign as offline
import campaign_catalogue as campaign
import campaign_live as live
import campaign_trace_evidence as proof
from campaign_budget import Ledger, PROTOCOL as LEDGER_PROTOCOL, validate_plan
from campaign_credentials import sanitized_environment
from campaign_plan import sha256
from catalogue_status import private_file, read_optional


class RecoveryError(ValueError):
    """Only fixed error codes supplied by this module, never exception text."""


def require(condition, reason):
    if not condition:
        raise RecoveryError(reason)


def private_directory(path):
    require(path.is_absolute() and path.resolve() == path, "unsafe_directory")
    info = path.stat()
    require(stat.S_ISDIR(info.st_mode) and info.st_uid == os.getuid()
            and not info.st_mode & 0o077, "nonprivate_directory")


@contextmanager
def locked_source(output):
    private_directory(output)
    lock = output / ".lock"
    private_file(lock)
    fd = os.open(lock, os.O_RDONLY | os.O_NOFOLLOW)
    try:
        # Compatible with other readers, incompatible with the live runner.
        fcntl.flock(fd, fcntl.LOCK_SH | fcntl.LOCK_NB)
        yield
    finally:
        os.close(fd)


def locate_plan(state, card, digest):
    require(type(card) is int and card > 0, "invalid_card")
    require(re.fullmatch(r"[a-f0-9]{64}", digest), "invalid_plan_digest")
    matches = []
    for path in sorted((state / "plans").glob(f"*/{card}/output")):
        try:
            private_directory(path)
            raw = read_optional(path, "plan.json")
            if raw is not None and sha256(raw) == digest:
                matches.append(path)
        except (OSError, ValueError, offline.CampaignError):
            continue
    require(len(matches) == 1, "source_plan_not_unique")
    return matches[0]


def read_attempts(output, plan, digest, summary):
    authorization = read_optional(output, "authorization.json")
    expected = {"protocol": plan["protocol"], "plan_sha256": digest,
                "provider_budgets_usd_micros": plan["provider_budgets_usd_micros"],
                "budget_usd_micros": plan["budget_usd_micros"], "max_posts": plan["max_posts"]}
    require(authorization == expected, "authorization_mismatch")
    require(read_optional(output, "ledger-started.json") == {"plan_sha256": digest},
            "ledger_marker_mismatch")
    path = output / "budget.sqlite3"
    private_file(path)
    with closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True, timeout=5)) as db:
        db.row_factory = sqlite3.Row
        db.execute("PRAGMA query_only=ON")
        db.execute("BEGIN")
        identity = db.execute("SELECT identity FROM metadata WHERE singleton=1").fetchone()
        require(identity is not None and json.loads(identity[0]) == {
            "protocol": LEDGER_PROTOCOL, "campaign_id": plan["campaign_id"],
            "plan_sha256": digest, "authorization_sha256": sha256(expected)}, "ledger_identity_mismatch")
        require(db.execute("PRAGMA quick_check").fetchone()[0] == "ok", "ledger_corrupt")
        attempts = [Ledger._public(row) for row in db.execute("SELECT * FROM attempts ORDER BY rowid")]
    jobs = {j["id"]: j for j in plan["jobs"]}
    counts, ordinals = Counter(), Counter()
    for row in attempts:
        job = jobs.get(row["job_id"])
        require(job is not None and job["lane_id"] == row["lane_id"], "ledger_job_mismatch")
        ordinals[row["job_id"]] += 1
        require(row["ordinal"] == ordinals[row["job_id"]] <= job["max_posts"],
                "ledger_ordinal_mismatch")
        require(row["status"] in {"reserved", "settled", "unknown", "auth_failed"}
                and type(row["accounted_usd_micros"]) is int and row["accounted_usd_micros"] >= 0,
                "ledger_attempt_invalid")
        counts[row["status"]] += 1
    spent = sum(row["accounted_usd_micros"] for row in attempts)
    carryover = sum(plan.get("provider_budget_carryover_usd_micros", {}).values())
    budget = summary.get("budget", {})
    require(budget.get("plan_sha256") == digest
            and budget.get("authorization_sha256") == sha256(expected)
            and budget.get("reserved_posts") == len(attempts) <= plan["max_posts"]
            and budget.get("accounted_usd_micros") == spent + carryover <= plan["budget_usd_micros"]
            and budget.get("counts") == {s: counts[s] for s in ("reserved", "settled", "unknown", "auth_failed")},
            "ledger_summary_mismatch")
    return attempts


def read_terminal_records(output, plan, summary, digest):
    require(summary.get("plan_sha256") == digest and summary.get("sdk_sha") == plan["sdk_sha"]
            and summary.get("expected") == len(plan["jobs"])
            and type(summary.get("recorded")) is int
            and 0 <= summary["recorded"] <= len(plan["jobs"])
            and summary.get("complete") is (summary["recorded"] == len(plan["jobs"])),
            "summary_identity_mismatch")
    root = output / "receipts"
    private_directory(root)
    expected = {job["id"] + ".json" for job in plan["jobs"]}
    actual = {p.name for p in root.iterdir()}
    require(actual <= expected and len(actual) == summary["recorded"], "receipt_set_mismatch")
    records = []
    for job in plan["jobs"]:
        path = root / (job["id"] + ".json")
        if path.name not in actual:
            continue
        private_file(path)
        # inspect_live_receipt may reconcile a running receipt. Never allow
        # that branch during a reporting-only recovery.
        require(offline.read_json(path).get("status") in live.TERMINAL, "nonterminal_receipt")
        for subdir, extension in (("logs", ".log"), ("results", ".json"), ("private-evidence", ".zip")):
            artifact = output / subdir / (job["id"] + extension)
            if artifact.exists() or artifact.is_symlink():
                private_file(artifact)
        records.append(live.inspect_live_receipt(path, job, plan, output))
    counts = dict(Counter(r["status"] for r in records))
    require(counts == summary.get("counts"), "receipt_summary_mismatch")
    qualified = (summary["complete"] is True and summary.get("source_clean") is True
                 and sum(counts.get(s, 0) for s in ("passed", "failed")) == len(plan["jobs"]))
    require(summary.get("qualified") is qualified, "qualification_summary_mismatch")
    return records


def recover(output, digest, staging, reporter_sha, source_run=None):
    """Export entirely new proof with original SDK/plan identity preserved."""
    require(re.fullmatch(r"[a-f0-9]{64}", digest) and re.fullmatch(r"[a-f0-9]{40}", reporter_sha),
            "invalid_identity")
    require(source_run is None or re.fullmatch(r"run-[A-Za-z0-9-]{1,100}", source_run),
            "invalid_source_run")
    private_directory(staging)
    require(staging != output and output not in staging.parents and staging not in output.parents,
            "overlapping_evidence_directories")
    # Omnitest gives a fresh per-attempt staging area, with empty levels.
    require(all(p.name in {"2", "3"} and p.is_dir() and not p.is_symlink()
                and not any(p.iterdir()) for p in staging.iterdir()), "nonempty_staging")
    with locked_source(output):
        plan = validate_plan(read_optional(output, "plan.json"))
        require(sha256(plan) == digest and plan.get("version") == campaign.VERSION,
                "plan_identity_mismatch")
        require(plan == campaign.build_plan(plan["sdk_sha"], plan["settings"],
                plan["toolchain"], plan["binaries"]["worker_sha256"]), "unsupported_plan_contract")
        summary = read_optional(output, "summary.json")
        require(summary is not None, "missing_summary")
        records = read_terminal_records(output, plan, summary, digest)
        attempts = read_attempts(output, plan, digest, summary)
        # No raw ledger rows, prompts, logs or paths are written to staging.
        report = campaign.comparison(plan, records, attempts)
        provenance = {"schema": "nimagent.catalogue-report-recovery/1", "plan_sha256": digest,
                      "sdk_sha": plan["sdk_sha"], "reporter_sha": reporter_sha,
                      "source_run": source_run, "planned": len(plan["jobs"]), "recorded": len(records),
                      "complete": summary["complete"], "qualified": summary["qualified"], "statuses": summary["counts"],
                      "physical_posts": len(attempts),
                      "accounted_usd_micros": summary["budget"]["accounted_usd_micros"],
                      "new_physical_posts": 0}
        # Only move proofs to the collection area once all projections finish.
        with tempfile.TemporaryDirectory(prefix=".recovery-", dir=staging) as tmp:
            saved = {k: os.environ.get(k) for k in ("OMNITEST_PROOF_DIR", "OMNITEST_PROOF_DEPTH")}
            try:
                os.environ.update(OMNITEST_PROOF_DIR=tmp, OMNITEST_PROOF_DEPTH="3")
                proof.publish(plan, records, output, report)
                proof.atomic_write(Path(tmp) / "2" / "catalogue-recovery.json", proof.json_bytes(provenance))
            finally:
                for key, value in saved.items():
                    if value is None:
                        os.environ.pop(key, None)
                    else:
                        os.environ[key] = value
            for level in ("2", "3"):
                dest = staging / level
                dest.mkdir(mode=0o700, exist_ok=True)
                for file in sorted((Path(tmp) / level).iterdir()):
                    os.replace(file, dest / file.name)
        return provenance


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--source-output", type=Path)
    source.add_argument("--card", type=int)
    parser.add_argument("--plan-sha256", required=True)
    parser.add_argument("--source-run")
    parser.add_argument("--export", type=Path, help="New private directory for manual export outside Omnitest")
    args = parser.parse_args(argv)
    try:
        root = Path(os.environ.get("OMNITEST_HOME", str(Path.home() / ".local/state/omnitest"))).resolve()
        output = args.source_output if args.source_output is not None else locate_plan(root, args.card, args.plan_sha256)
        if args.export is not None:
            staging = args.export
            require(staging.is_absolute() and staging.resolve() == staging
                    and output not in staging.parents and staging not in output.parents
                    and staging != output, "unsafe_export_path")
            staging.mkdir(mode=0o700)
        else:
            require(os.environ.get("OMNITEST_PROOF_DEPTH") == "3" and os.environ.get("OMNITEST_PROOF_DIR"),
                    "proof_depth_3_required")
            staging = Path(os.environ["OMNITEST_PROOF_DIR"])
        reporter_sha = offline.clean_revision(offline.ROOT, sanitized_environment())
        result = recover(output, args.plan_sha256, staging, reporter_sha, args.source_run)
    except (OSError, ValueError, TypeError, KeyError, sqlite3.Error, offline.CampaignError) as error:
        # Only our fixed codes may be published. Never propagate exception
        # strings from a database, filesystem, journal or provider payload.
        reason = (str(error) if isinstance(error, RecoveryError) else
                  "source_active" if isinstance(error, BlockingIOError) else
                  "ledger_unavailable" if isinstance(error, sqlite3.Error) else
                  "private_evidence_unverified")
        diagnostic = {"schema": "nimagent.catalogue-report-recovery-diagnostic/1",
                      "status": "refused", "reason": reason, "new_physical_posts": 0}
        print(json.dumps(diagnostic, sort_keys=True), file=sys.stderr)
        try:
            dest = proof.destination(2)
            if dest is not None:
                proof.atomic_write(dest / "catalogue-recovery-diagnostic.json", proof.json_bytes(diagnostic))
        except (OSError, ValueError):
            pass
        return 2
    print(json.dumps(result, sort_keys=True))
    return 0


if __name__ == "__main__":
    sys.exit(main())

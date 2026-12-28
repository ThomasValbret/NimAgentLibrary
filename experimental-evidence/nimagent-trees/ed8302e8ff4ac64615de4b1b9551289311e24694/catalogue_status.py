#!/usr/bin/env python3
"""Read-only, secret-free diagnostic for a prepared or blocked C05g campaign.

Run from any reviewed checkout against the existing private output; this script
does not run the saved plan, make API requests, create a ledger or change it.
"""
import argparse
from contextlib import closing
import fcntl
import json
import os
from pathlib import Path
import sqlite3
import stat
import sys

sys.dont_write_bytecode = True

import campaign as offline
from campaign_budget import PROTOCOL as LEDGER_PROTOCOL, validate_plan
from campaign_catalogue import VERSION, build_plan, credential_reason, multilingual_controls
from campaign_credentials import CredentialError, load_credentials
from campaign_plan import sha256

AVAILABILITY_REASONS = frozenset({
    "available", "credentials_rejected", "model_not_found",
    "availability_http_error", "availability_unverified", "transport_unknown",
    "invalid_model_digest", "ambiguous_model_metadata",
})
STAGES = ("compile-catalogue-worker", "catalogue-scripted-controls")
STATES = frozenset({"passed", "failed", "running", "timeout", "interrupted",
                    "indeterminate", "launch_error", "invalid_output"})


def private_file(path):
    if path.resolve() != path:
        raise ValueError("unsafe evidence path")
    info = path.lstat()
    if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise ValueError("unsafe evidence")


def read_optional(output, name):
    path = output / name
    if not path.exists() and not path.is_symlink():
        return None
    private_file(path)
    if path.stat().st_size > 8 * 1024 * 1024:
        raise ValueError("oversized evidence")
    return offline.read_json(path)


def inspect_locked(output, key_file=None):
    plan = validate_plan(read_optional(output, "plan.json"))
    if plan.get("version") != VERSION or plan != build_plan(
            plan["sdk_sha"], plan["settings"], plan["toolchain"], plan["binaries"]["worker_sha256"]):
        raise ValueError("not a C05g plan")
    digest = sha256(plan)
    report = {"plan_sha256": digest, "sdk_sha": plan["sdk_sha"],
              "stages": {}, "authorization": "absent", "ledger": "absent",
              "reserved_posts": None, "availability": {}, "credentials_now": "not_checked"}
    stages = STAGES + tuple("multilingual-"+case for case in multilingual_controls(plan["settings"]))
    stages += tuple("editor-" + mode for mode in plan["settings"].get("editor_modes", []))
    for stage in stages:
        receipt = read_optional(output, "stages/" + stage + ".json")
        status = receipt.get("status") if receipt else "absent"
        report["stages"][stage] = status if status in STATES | {"absent"} else "unverified"
    authorization = read_optional(output, "authorization.json")
    expected = {"protocol": plan["protocol"], "plan_sha256": digest,
                "provider_budgets_usd_micros": plan["provider_budgets_usd_micros"],
                "budget_usd_micros": plan["budget_usd_micros"], "max_posts": plan["max_posts"]}
    if authorization is not None:
        report["authorization"] = "matches" if authorization == expected else "mismatch"
    marker = read_optional(output, "ledger-started.json")
    db = output / "budget.sqlite3"
    if marker is not None or db.exists() or db.is_symlink():
        report["ledger"] = "missing_or_unverified"
        if marker == {"plan_sha256": digest} and authorization == expected and db.exists():
            private_file(db)
            # Never instantiate Ledger (its constructor and reads use write
            # transactions). Check the existing identity under a shared lock.
            with closing(sqlite3.connect(db.as_uri() + "?mode=ro", uri=True)) as conn:
                row = conn.execute("SELECT identity FROM metadata WHERE singleton=1").fetchone()
                if row and json.loads(row[0]) == {
                    "protocol": LEDGER_PROTOCOL, "campaign_id": plan["campaign_id"],
                    "plan_sha256": digest, "authorization_sha256": sha256(expected),
                }:
                    count = conn.execute("SELECT COUNT(*) FROM attempts").fetchone()[0]
                    report.update(ledger="verified", reserved_posts=count)
    for name in ("availability-rejected.json", "availability.json"):
        value = read_optional(output, name)
        if value is None:
            continue
        rows = []
        for lane in plan["lanes"]:
            row = value.get(lane["id"], {})
            if not isinstance(row, dict):
                row = {}
            reason = row.get("reason")
            status = row.get("http_status")
            rows.append({"model": lane["model"],
                         "available": row.get("available") is True,
                         "reason": reason if isinstance(reason, str) and reason in AVAILABILITY_REASONS else "unverified",
                         "http_status": status if type(status) is int and 100 <= status <= 599 else None})
        report["availability"][name] = rows
    if key_file is not None:
        try:
            load_credentials(["OLLAMA_API_KEY"], key_file=key_file, environ={})
            report["credentials_now"] = "configured"
        except CredentialError as error:
            report["credentials_now"] = credential_reason(error)
    # No claims about prior credential values, deleted evidence or provider caches.
    return report


def inspect(output, key_file=None):
    output = Path(output)
    if not output.is_absolute() or output.resolve() != output or output.is_symlink():
        raise ValueError("unsafe output")
    info = output.stat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise ValueError("nonprivate output")
    lock_path = output / ".lock"
    private_file(lock_path)
    fd = os.open(lock_path, os.O_RDONLY | os.O_NOFOLLOW)
    try:
        # Never disturb an active run or create a missing lock.
        fcntl.flock(fd, fcntl.LOCK_SH | fcntl.LOCK_NB)
        return inspect_locked(output, key_file)
    finally:
        os.close(fd)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--check-key-file", type=Path,
                        help="Optionally validate current credentials locally, without displaying values or accessing the cloud")
    args = parser.parse_args(argv)
    try:
        report = inspect(args.output, args.check_key_file)
    except (OSError, ValueError, TypeError, KeyError, RuntimeError, sqlite3.Error, offline.CampaignError):
        print(json.dumps({"status": "diagnostic_unavailable", "reason": "active_unsafe_or_unverified_evidence"}))
        return 2
    print(json.dumps(report, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    sys.exit(main())

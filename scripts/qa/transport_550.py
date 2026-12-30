#!/usr/bin/env python3
"""C08a.2 approved Omnitest recipe. Preparation performs synthetic inference only."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import types

sys.dont_write_bytecode = True

from campaign import atomic_json, campaign_lock, file_hash
from campaign_budget import canonical
from campaign_credentials import sanitized_environment
from campaign_gateway import preflight_availability
from campaign_plan import dollars, sha256
from transport_550_plan import (ALIASES, BUDGET, KIT_NAME, KIT_SHA, POOL, SEALED,
                                SETTINGS, attestation, build_plan, require)
from transport_550_runner import execute

ROOT = Path(__file__).resolve().parents[2]


def diagnostic(code, phase):
    for version in (2, 1):
        value = canonical({"code": code, "phase": phase}) if version == 2 else code
        print(f"OMNITEST_DIAGNOSTIC_V{version}=" + value, file=sys.stderr)


def output_path(path):
    path = Path(path)
    require(path.is_absolute() and path.resolve() == path, "noncanonical_output")
    return path


def load_kit(output):
    path = output / KIT_NAME
    require(not path.is_symlink() and path.is_file() and path.stat().st_size <= 256 * 1024,
            "missing_recipe_kit")
    source = path.read_bytes()
    require(hashlib.sha256(source).hexdigest() == KIT_SHA, "recipe_kit_hash_changed")
    kit = types.ModuleType("omnitest_recipe_kit")
    exec(compile(source, KIT_NAME, "exec"), kit.__dict__)
    return kit


def approved(output, approval):
    # Verify the plan and pin the module before executing any supplied Python.
    require(type(approval) is str and re.fullmatch(r"[a-f0-9]{64}", approval), "missing_exact_approval")
    path = output / "plan.json"
    require(path.is_file() and not path.is_symlink() and path.stat().st_size <= 8 * 1024 * 1024,
            "missing_frozen_plan")
    require(sha256(json.loads(path.read_bytes())) == approval, "plan_changed")
    kit = load_kit(output)
    plan = kit.verify_plan(output, approval, kit.git_source(ROOT), SETTINGS, BUDGET)
    require(plan["output_identity"] == sha256(str(output)), "plan_moved_to_other_output")
    require(plan == build_plan(plan["sdk_sha"], kit.inventory(output, SEALED), plan["toolchain"],
                               plan["service_profile"], output_identity=sha256(str(output))), "plan_contract_changed")
    receipt = kit.read_json(output / "qualification.json")
    require(receipt["result"] == "passed" and receipt["reserved_simulated_posts"] == plan["max_posts"]
            and receipt["worker_sha256"] == file_hash(output / "worker" / "transport-550"),
            "qualification_missing")
    return kit, plan


def probe(kit, output, source, versions):
    sys.path.insert(0, str(ROOT / "tests" / "campaigns"))
    from transport_550_fixture import KEY_SENTINEL, REASON_SENTINEL, available, profile, simulated
    with tempfile.TemporaryDirectory(prefix="proof-", dir=output) as temp:
        sandbox = Path(temp)
        (sandbox / "worker").symlink_to(output / "worker", target_is_directory=True)
        inventory = kit.inventory(output, ["worker"])
        plan = build_plan(source, inventory, versions)
        report = execute(kit, plan, sandbox, "0" * 64, KEY_SENTINEL, profile(), available(), transport=simulated)
        require(report["budget"]["reserved_posts"] == plan["max_posts"] and
                report["budget"]["accounted_usd_micros"] == plan["theoretical_max_usd_micros"],
                "synthetic_financial_mismatch")
        require(all(results == {"passed": sum(job["phase"] == phase for job in plan["jobs"])}
                    for phase, results in report["outcomes"].items()), "synthetic_oracle_failed")
        require(all(c["matched_prefix"] == c["lengths"][0] == c["lengths"][1] for c in report["comparisons"]),
                "synthetic_wire_mismatch")
        # Scan the private simulated ledger and the publication projection for
        # literal sentinels. The ledger contains only the request digest.
        for marker in (KEY_SENTINEL, REASON_SENTINEL, PROMPT_SENTINEL):
            require(marker not in canonical(report) and all(marker.encode() not in path.read_bytes()
                    for path in (sandbox / "state").iterdir() if path.is_file()), "synthetic_confidentiality_failed")
        return {"result": "passed", "source_sha": source, "model_calls": 0,
                "reserved_simulated_posts": report["budget"]["reserved_posts"],
                "simulated_accounted_usd_micros": report["budget"]["accounted_usd_micros"],
                "outcomes": report["outcomes"], "worker_sha256": report["worker_sha256"],
                "matched_fixture_blocks": len(report["comparisons"])}


PROMPT_SENTINEL = "After its result, reply only with its decimal value."


def prepare(args, output):
    kit = load_kit(output)
    source = kit.git_source(ROOT)
    profile = attestation(json.loads(args.service_profile_json)) if args.service_profile_json else None
    if profile is not None:
        require(args.service_profile_json == canonical(profile), "noncanonical_service_profile")
    if (output / "plan.json").exists():
        plan = kit.read_json(output / "plan.json")
        _, verified = approved(output, sha256(plan))
        require(verified["service_profile"] == profile, "service_profile_changed")
        return verified
    require(not (output / "worker").exists(), "partial_preparation_use_new_output")
    (output / "worker").mkdir(mode=0o700)
    env = sanitized_environment()
    versions = {"nim": subprocess.check_output(["nim", "--version"], env=env, text=True, timeout=15).splitlines()[0],
                "python": ".".join(map(str, sys.version_info[:3]))}
    with tempfile.TemporaryDirectory(prefix="compile-", dir=output) as cache:
        subprocess.run(["nim", "c", "-d:ssl", "--path:src", "--nimcache:" + cache,
                        "-o:" + str(output / "worker" / "transport-550"),
                        "tests/campaigns/transport_550_worker.nim"], cwd=ROOT, env=env,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=480, check=True)
    receipt = probe(kit, output, source, versions)
    atomic_json(output / "qualification.json", receipt)
    plan = build_plan(source, kit.inventory(output, SEALED), versions, profile,
                      output_identity=sha256(str(output)))
    require(kit.git_source(ROOT) == source, "source_changed_during_preparation")
    atomic_json(output / "plan.json", plan)
    return plan


def publish(kit, output, report):
    summary = {k: v for k, v in report.items() if k != "receipts"}
    detail = {"plan_sha256": report["plan_sha256"], "receipts": report["receipts"]}
    artifacts = {}
    for filename, value, depth in (("transport-550-summary.json", summary, 2),
                                   ("transport-550-trials.json", detail, 3)):
        atomic_json(output / filename, value)
        artifacts[filename] = {"sha256_canonical": sha256(value), "depth": depth}
        directory = os.environ.get("OMNITEST_PROOF_DIR")
        if directory and int(os.environ.get("OMNITEST_PROOF_DEPTH", "1")) >= depth:
            (Path(directory) / str(depth)).mkdir(mode=0o700, exist_ok=True)
        kit.public_json(filename, value, depth=depth)
    manifest = {"schema": "nimagent.transport-550-proof/1", "plan_sha256": report["plan_sha256"],
                "artifacts": artifacts}
    atomic_json(output / "transport-550-manifest.json", manifest)
    kit.public_json("transport-550-manifest.json", manifest, depth=2)


def live(args, output):
    kit, plan = approved(output, args.authorize_plan)
    expected = canonical(plan["service_profile"]) if plan["service_profile"] is not None else None
    require(expected is not None and args.service_profile_json == expected, "service_profile_not_attested")
    authorization = sha256(dict(plan_sha256=args.authorize_plan, budget_usd_micros=BUDGET, source=plan["source_sha"]))
    require(args.key_file is not None and args.key_file.is_absolute(), "missing_key_file")
    kit.capacity_fds(1)
    # The release/CI gate for publishing the recipe belongs to the integrator.
    # Omnitest supplies the project section, never the card.
    section = os.environ.get("OMNITEST_RECIPE_SECRET_SECTION")
    require(bool(section), "missing_omnitest_project_scope")
    with kit.resource_lease(POOL):
        key = kit.project_keys(args.key_file, section, ["OLLAMA_API_KEY"])["OLLAMA_API_KEY"]
        availability = {model: preflight_availability(plan["lanes"][i * 2], key)
                        for i, model in enumerate(ALIASES)}
    report = execute(kit, plan, output, authorization, key, plan["service_profile"], availability,
                     lease=lambda: kit.resource_lease(POOL))
    publish(kit, output, report)
    return 0 if all(set(counts) <= {"passed", "incompatible"} and counts.get("passed", 0) > 0
                    for counts in report["outcomes"].values()) else 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--prepare", action="store_true")
    mode.add_argument("--live", action="store_true")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--profile", choices=["pilot"], required=True)
    parser.add_argument("--budget-usd", required=True)
    parser.add_argument("--service-profile-json")
    parser.add_argument("--authorize-plan")
    parser.add_argument("--key-file", type=Path)
    args = parser.parse_args()
    phase = "prepare" if args.prepare else "live"
    try:
        require(dollars(args.budget_usd) == BUDGET, "budget_requires_new_contract")
        output = output_path(args.output)
        with campaign_lock(output):
            if args.prepare:
                plan = prepare(args, output)
                print("Plan SHA-256 " + sha256(plan))
                return 0
            return live(args, output)
    except Exception:
        diagnostic("transport_550_refused", phase)
        return 2


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Emit a generic Omnitest card for an already prepared, explicitly authorized C05g plan.

Only stdout: the operator decides where (and whether) to install the card.
No credentials, provider call, authorization write, or Omnitest modification.
"""
from __future__ import annotations

import argparse
from decimal import Decimal
import json
from pathlib import Path
import sys

sys.dont_write_bytecode = True

from campaign_catalogue import VERSION, build_plan
from campaign_plan import sha256
from campaign import file_hash, read_json


def make_card(output, number, authorization, key_file):
    output = Path(output)
    if not output.is_absolute() or output.resolve() != output or output.is_symlink():
        raise ValueError("Use the exact canonical prepared evidence path")
    if type(number) is not int or number < 1:
        raise ValueError("Use an unused positive card number")
    key_file = Path(key_file)
    if not key_file.is_absolute():
        raise ValueError("Key file must be an absolute path, not a key value")
    plan = read_json(output / "plan.json")
    if plan.get("version") != VERSION or sha256(plan) != authorization:
        raise ValueError("Exact C05g plan authorization hash required")
    frozen = build_plan(plan["sdk_sha"], plan["settings"], plan["toolchain"],
                        plan["binaries"]["worker_sha256"])
    if plan != frozen:
        raise ValueError("Plan no longer matches the known campaign contract")
    if file_hash(output / "worker-bin/catalogue-worker") != plan["binaries"]["worker_sha256"]:
        raise ValueError("Prepared worker changed")
    settings = plan["settings"]
    budget = format(Decimal(settings["budget_usd_micros"]) / Decimal(1_000_000), "f")
    command = ["python3", "scripts/qa/campaign_catalogue.py", "--live",
               "--output", str(output), "--budget-usd", budget,
               "--models", *settings["models"], "--repetitions", str(settings["repetitions"]),
               "--catalogue-tokens", str(settings["catalogue_token_cap"]),
               "--key-file", str(key_file), "--authorize-plan", authorization]
    if "max_completion_tokens" in settings:
        command.extend(["--output-tokens", str(settings["max_completion_tokens"])])
    if "context_limit_tokens" in settings:
        command.extend(["--context-limit", str(settings["context_limit_tokens"])])
    if "catalogue_ranking" in settings:
        command.extend(["--catalogue-ranking", settings["catalogue_ranking"]])
    if "placements" in settings:
        command.extend(["--placements", *settings["placements"]])
    if "model_placements" in settings:
        command.extend(["--model-placements", *(f"{m}={settings['model_placements'][m]}" for m in settings["models"])])
    if "corpus_profile" in settings:
        command.extend(["--corpus-profile", settings["corpus_profile"]])
    for key in ("cases", "arms", "editor_modes", "effort_modes"):
        if key in settings:
            command.extend(["--" + key.replace("_","-"), *settings[key]])
    if "editor_repetitions" in settings:
        command.extend(["--editor-repetitions", *(f"{mode}={n}" for mode,n in sorted(settings["editor_repetitions"].items()))])
    if "trajectory_max_steps" in settings:
        command.extend(["--trajectory-max-steps", str(settings["trajectory_max_steps"])])
    if "max_steps" in settings:
        command.extend(["--max-steps", str(settings["max_steps"])])
    if "parallelism" in settings:
        command.extend(["--parallelism", str(settings["parallelism"])])
    if "inference_pool" in settings:
        command.extend(["--inference-pool", settings["inference_pool"],
                        "--inference-wait-seconds", str(settings["inference_wait_seconds"])])
    if "architectures" in settings:
        command.extend(["--architectures", *settings["architectures"]])
    return {"number": number, "version": plan["sdk_sha"], "test_dir": True,
            "environment": "system", "providers": ["ollama"], "commands": [command],
            "timeout_seconds": min(604800, 3600 + len(plan["jobs"]) * plan["job_seconds"]),
            "stop_on_error": True, "redo": False}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--number", required=True, type=int)
    parser.add_argument("--authorize-plan", required=True)
    parser.add_argument("--key-file", type=Path, default=Path("/home/work/.sec/.yek"))
    args = parser.parse_args()
    print(json.dumps(make_card(args.output, args.number, args.authorize_plan, args.key_file), indent=2))


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError):
        print("Cannot emit card; inspect the prepared plan and exact authorization.", file=sys.stderr)
        sys.exit(2)

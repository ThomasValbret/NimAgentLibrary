#!/usr/bin/env python3
"""Generate the Omnitest launch card from the exact prepared 550 plan."""
import argparse
import json
from pathlib import Path
import sys

sys.dont_write_bytecode = True

from campaign_budget import canonical
from transport_550 import approved, output_path
from transport_550_plan import NUMBER, RUNNER, require


def make_card(output, number, authorization, key_file):
    output = output_path(output)
    require(type(number) is int and number == NUMBER, "unexpected_card_number")
    require(Path(key_file).is_absolute(), "key_file_must_be_path")
    _, plan = approved(output, authorization)
    command = ["python3", RUNNER, "--live", "--output", str(output),
               "--authorize-plan", authorization, "--key-file", str(key_file),
               "--budget-usd", "8", "--profile", "pilot"]
    if plan["service_profile"] is not None:
        command.extend(["--service-profile-json", canonical(plan["service_profile"])])
    return {"number": number, "version": plan["source_sha"], "test_dir": True,
            "environment": "system", "providers": ["ollama"], "commands": [command],
            "timeout_seconds": 72000, "stop_on_error": True, "redo": False}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--number", type=int, required=True)
    parser.add_argument("--authorize-plan", required=True)
    parser.add_argument("--key-file", type=Path, required=True)
    args = parser.parse_args()
    try:
        print(json.dumps(make_card(args.output, args.number, args.authorize_plan, args.key_file), indent=2))
    except Exception:
        print("550 card refused. Verify the prepared plan and its approval.", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Read two digest-verified Omnitest artifacts and compare exact matched arms."""
import argparse
import hashlib
import json
from pathlib import Path

from catalogue_credit_dataset import checked_rows
from context_policy_placement import planned_blocks, evaluate_tradeoffs, digest

SCHEMA = "nimagent.catalogue-tradeoffs/1"


def compare(rows, report):
    blocks = planned_blocks(rows,report)
    return {"schema":SCHEMA,"status":"observed","deployment":"shadow_only",
        "plan_sha256":report["plan_sha256"],"sdk_sha":report["sdk_sha"],
        "strict_exact":evaluate_tradeoffs(blocks,"strict_exact"),
        "recoverable_exact":evaluate_tradeoffs(blocks,"recoverable_exact")}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("observations",type=Path)
    parser.add_argument("comparison",type=Path)
    parser.add_argument("--observations-sha256",required=True)
    parser.add_argument("--comparison-sha256",required=True)
    args = parser.parse_args()
    try:
        if not digest(args.comparison_sha256,64) or not 1 <= args.comparison.stat().st_size <= 128*1024*1024:
            raise ValueError("Invalid comparison digest/size")
        raw = args.comparison.read_bytes()
        if hashlib.sha256(raw).hexdigest() != args.comparison_sha256:
            raise ValueError("Comparison publication digest mismatch")
        result = compare(checked_rows(args.observations,args.observations_sha256),json.loads(raw))
    except (ValueError, KeyError, OSError) as exc:
        parser.error(str(exc))
    print(json.dumps(result,sort_keys=True,separators=(",",":")))


if __name__ == "__main__":
    main()

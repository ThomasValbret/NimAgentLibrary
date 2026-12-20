#!/usr/bin/env python3
"""Build a shadow-only choice dataset from verified depth-3 evidence.

No prompts, paths, source text, model output, candidate IDs or future
observations are features. Keep the existing forecast label and profile
contract; the caller must verify evidence against its publication manifest.
"""
import argparse
import hashlib
import json
from collections import defaultdict
from pathlib import Path
from context_policy_learning import read_rows, forecast_choices

SCHEMA = "nimagent.catalogue-neural-dataset/1"
MAX_GROUPS = 4096
MAX_CANDIDATES = 65536


def profile_id(key):
    return hashlib.sha256(json.dumps(key, separators=(",", ":"), ensure_ascii=True).encode()).hexdigest()


def datasets(rows, metadata=None):
    groups = defaultdict(list)
    counts = defaultdict(int)
    for row in rows:
        fold = row.get("repetition_fold")
        if type(fold) is not int or not 0 <= fold < 5:
            raise ValueError("Invalid held-out family fold")
        for choices in forecast_choices([row]):
            key = choices[0][0][:-4]
            if any(k[:-4] != key for k, _ in choices):
                raise ValueError("Mixed forecast profiles")
            if None in key or any(not isinstance(v, str) or not v for v in key):
                continue  # no unidentifiable or cross-profile model
            if len(groups[key]) >= MAX_GROUPS or counts[key] + len(choices) > MAX_CANDIDATES:
                raise ValueError("Neural dataset exceeds per-profile bounds")
            counts[key] += len(choices)
            groups[key].append({
                "fold": fold,
                "selected": next(i for i, (_, selected) in enumerate(choices) if selected),
                "candidates": [list(k[-4:]) for k, _ in choices],
            })
    if metadata is not None:
        for key in groups:
            metadata[profile_id(key)] = dict(zip(
                ("provider", "model", "case", "architecture", "harness_sha",
                 "harness_fingerprint", "edition_or_plan", "placement"), key, strict=True))
    return {profile_id(key): {
        "schema": SCHEMA, "profile_id": profile_id(key), "groups": groups[key],
    } for key in groups}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("observations", type=Path)
    parser.add_argument("--profile", help="Export exactly this profile ID; omit to list counts")
    args = parser.parse_args()
    try:
        metadata = {}
        by_profile = datasets(read_rows(args.observations), metadata)
        if args.profile is not None:
            result = by_profile[args.profile]
        else:
            result = {k: {"profile": metadata[k], "choices": len(v["groups"]),
                          "folds": sorted({r["fold"] for r in v["groups"]})}
                      for k, v in by_profile.items()}
    except (ValueError, KeyError) as exc:
        parser.error(str(exc))
    print(json.dumps(result, separators=(",", ":"), sort_keys=True))


if __name__ == "__main__":
    main()

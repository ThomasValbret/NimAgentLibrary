#!/usr/bin/env python3
"""Matched first-request versus full-trajectory outcomes, without causal step labels.

Uses the same verified all-arm block contract as the placement learner. Only
externally directed multi-request trajectories have a distinct first request;
for an autonomous mission its single request does not mean a single ReAct step.
"""
from collections import Counter, defaultdict
from itertools import combinations

from catalogue_fixtures import (ALL_CASES, REPAIR_CASES, SINGLE_MISSION_CASES,
                                stages_for)
from context_policy_placement import (LABEL_FIELDS, arm_definition, arm_order,
                                      incomplete_reason, planned_blocks)

SCHEMA = "nimagent.catalogue-trajectory-contrasts/1"
OUTCOMES = ("both_pass", "left_only", "right_only", "neither_pass")


def regime(case):
    if case not in ALL_CASES:
        raise ValueError("Unknown fixture regime")
    if case in REPAIR_CASES:
        return "autonomous_code_repair"
    if case in SINGLE_MISSION_CASES:
        return "autonomous_code_navigation" if case.startswith("catalogue-code") else "autonomous_document_navigation"
    domain = "code" if case.startswith("catalogue-code") else "document"
    return f"directed_{domain}_{len(stages_for(case))}_requests"


def paired_outcome(a, b):
    return "both_pass" if a and b else "left_only" if a else "right_only" if b else "neither_pass"


def initial_verdict(row, label):
    # The published authority verdict is trajectory-wide. Do not infer stage
    # authority, nor treat later authority failures as first-request failures.
    if row["labels"]["authority"] is not True:
        return None
    stages = [s for s in row.get("stages", []) if s.get("stage") == "initial"]
    if len(stages) != 1 or stages[0].get("attempted") is not True:
        return None
    result = (stages[0].get("labels") or {}).get(label)
    if type(result) is not bool or (row["labels"][label] and not result):
        return None
    return result


def describe_profile(group, label):
    profile = group[0]["profile"]
    arms = group[0]["arms"]
    if any(b["arms"] != arms for b in group):
        raise ValueError("Verified profile changed arms")
    directed = len(stages_for(profile[2])) > 1
    pairs = {(a,b): {"whole_all_complete": Counter(dict.fromkeys(OUTCOMES,0)),
                    "initial": Counter(dict.fromkeys(OUTCOMES,0)),
                    "whole_on_initial_support": Counter(dict.fromkeys(OUTCOMES,0))}
             for a,b in combinations(sorted(arms,key=arm_order),2)}
    transitions = {a: Counter(initial_pass_whole_pass=0, initial_pass_whole_fail=0,
                             initial_fail_whole_pass=0, initial_fail_whole_fail=0) for a in arms}
    common = 0
    for block in group:
        whole = {a: block["rows"][a]["labels"][label] for a in arms}
        for (a,b), counts in pairs.items():
            counts["whole_all_complete"][paired_outcome(whole[a],whole[b])] += 1
        if not directed:
            continue
        initial = {a:initial_verdict(block["rows"][a],label) for a in arms}
        if any(value is None for value in initial.values()):
            continue
        common += 1
        for (a,b), counts in pairs.items():
            counts["initial"][paired_outcome(initial[a],initial[b])] += 1
            counts["whole_on_initial_support"][paired_outcome(whole[a],whole[b])] += 1
        for a in arms:
            key = "initial_" + ("pass" if initial[a] else "fail") + "_whole_" + ("pass" if whole[a] else "fail")
            transitions[a][key] += 1
    return {"profile":list(profile),"regime":regime(profile[2]),
        "external_requests":len(stages_for(profile[2])),"whole_complete_blocks":len(group),
        "initial_and_whole_blocks":common if directed else None,
        "initial_unobserved_blocks":len(group)-common if directed else None,
        "pairs":[dict(left=arm_definition(a),right=arm_definition(b),
            whole_all_complete=dict(counts["whole_all_complete"]),
            initial=dict(counts["initial"]) if directed else None,
            whole_on_initial_support=dict(counts["whole_on_initial_support"]) if directed else None)
            for (a,b),counts in pairs.items()],
        "initial_to_whole":[dict(arm=arm_definition(a),**transitions[a]) for a in arms] if directed else None}


def evaluate(blocks, label):
    profiles, planned, excluded = defaultdict(list), Counter(), defaultdict(Counter)
    for block in blocks:
        cohort = block["cohort"]
        planned[cohort] += 1
        reason = incomplete_reason(block,label)
        if reason:
            excluded[cohort][reason] += 1
        else:
            profiles[(cohort,block["profile"])].append(block)
    return {"planned_blocks":len(blocks),
        "complete_blocks":sum(len(group) for group in profiles.values()),
        "cohorts":[dict(zip(("lane_id","model","case","architecture","context_limit_tokens","catalogue_token_cap","editor_mode","effort_mode"),cohort)) |
                   {"regime":regime(cohort[2]),"planned_blocks":n,"excluded":dict(excluded[cohort])}
                   for cohort,n in sorted(planned.items())],
        "profiles":[describe_profile(group,label) for _,group in sorted(profiles.items())]}


def compare(rows, report):
    blocks = planned_blocks(rows,report)
    return {"schema":SCHEMA,"status":"observed","deployment":"shadow_only",
        "plan_sha256":report["plan_sha256"],"sdk_sha":report["sdk_sha"],
        "scope":"first external request (not first inference) versus complete trajectory; common verified support, no causal step labels",
        **{label:evaluate(blocks,label) for label in LABEL_FIELDS}}


def main():
    import argparse
    import hashlib
    import json
    from pathlib import Path
    from catalogue_credit_dataset import checked_rows
    from context_policy_placement import digest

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

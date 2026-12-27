#!/usr/bin/env python3
"""Evaluate cross-exercise catalogue selection using digest-verified matched tradeoffs.

All language variants of a semantic repair family are held out together.
Only trials where every arm is resolved and the harness is verified enter
the source tradeoff profiles. This is offline shadow evaluation, not a
per-decision causal label or a deployable neural checkpoint.
"""
import argparse
from collections import Counter, defaultdict
from fractions import Fraction
import hashlib
import json
from pathlib import Path

from catalogue_multilingual_fixtures import ALL_CASES, PREFIX, variant
from context_policy_placement import ARMS, RANKS, USAGE_FIELDS, MIN_BLOCKS, arm_order, arm_definition, digest

SCHEMA = "nimagent.catalogue-family-transfer/1"
INPUT_SCHEMA = "nimagent.catalogue-tradeoffs/1"
LABELS = ("strict_exact", "recoverable_exact")
OUTCOMES = ("both_pass", "left_only", "right_only", "neither_pass")
MIN_FAMILIES = 2


def natural(value):
    return type(value) is int and value >= 0


def parse_arm(value):
    if not isinstance(value, dict):
        raise ValueError("Malformed arm")
    arm = value.get("placement"), value.get("catalogue_ranking")
    if arm[0] not in ARMS or arm[1] not in RANKS:
        raise ValueError("Unknown arm")
    return arm


def read_usage(value, limit):
    if not isinstance(value, dict) or set(value) != set(USAGE_FIELDS):
        raise ValueError("Missing or unknown usage fields")
    for field in USAGE_FIELDS:
        item = value[field]
        if (not isinstance(item, dict) or not natural(item.get("n")) or item["n"] > limit
                or (item["n"] == 0 and item.get("sum") is not None)
                or (item["n"] > 0 and type(item.get("sum")) is not int)):
            raise ValueError("Invalid matched usage")
    return value


def parse_profile(source, plan):
    if not isinstance(source, dict):
        raise ValueError("Malformed verified profile")
    identity = source.get("profile")
    if (not isinstance(identity, list) or len(identity) != 9 or
            not all(isinstance(x, str) and x for x in identity) or
            not digest(identity[4], 40) or not digest(identity[5], 64) or
            not digest(identity[6], 64) or identity[7] != plan):
        raise ValueError("Invalid verified profile identity")
    n = source.get("complete_blocks")
    if not natural(n) or not n:
        raise ValueError("Invalid complete block count")
    pairs, successes = {}, {}
    if not isinstance(source.get("pairs"), list):
        raise ValueError("Missing matched pairs")
    for pair in source["pairs"]:
        if not isinstance(pair, dict):
            raise ValueError("Malformed matched pair")
        left, right = parse_arm(pair.get("left")), parse_arm(pair.get("right"))
        counts = pair.get("outcomes")
        if (left == right or arm_order(left) >= arm_order(right) or (left,right) in pairs
                or not natural(pair.get("observed_blocks")) or pair["observed_blocks"] != n or not isinstance(counts, dict)
                or set(counts) != set(OUTCOMES) or not all(natural(v) for v in counts.values())
                or sum(counts.values()) != n):
            raise ValueError("Invalid matched pair outcomes")
        for arm, passes in ((left, counts["both_pass"]+counts["left_only"]),
                            (right, counts["both_pass"]+counts["right_only"])):
            if successes.setdefault(arm, passes) != passes:
                raise ValueError("Contradictory per-arm marginal counts")
        read_usage(pair.get("all_attempt_delta_left_minus_right"), n)
        read_usage(pair.get("both_success_delta_left_minus_right"), counts["both_pass"])
        pairs[left,right] = pair
    arms = tuple(sorted(successes, key=arm_order))
    if (len(arms) < 2 or sum(a[0] == "omit" for a in arms) != 1
            or set(pairs) != {(a,b) for i,a in enumerate(arms) for b in arms[i+1:]}):
        raise ValueError("Incomplete all-arm pair matrix")
    return dict(identity=tuple(identity), blocks=n, arms=arms, successes=successes, pairs=pairs)


def add_usage(target, source, sign):
    for field, item in source.items():
        if item["n"]:
            target[field]["n"] += item["n"]
            target[field]["sum"] += sign*item["sum"]


def usage_empty():
    return {f: Counter(n=0, sum=0) for f in USAGE_FIELDS}


def usage_json(usage):
    return {f: {"n":s["n"], "sum":s["sum"] if s["n"] else None} for f,s in usage.items()}


def held_out_outcomes(rows, chosen, omit):
    totals = Counter(dict.fromkeys(OUTCOMES, 0))
    usage, both = usage_empty(), usage_empty()
    for r in rows:
        if chosen == omit:
            passes = r["successes"][omit]
            totals.update(both_pass=passes, neither_pass=r["blocks"]-passes)
            # Identical arm is not a measured resource contrast.
            continue
        left, right = sorted((chosen, omit), key=arm_order)
        p = r["pairs"][left,right]
        counts = dict(p["outcomes"])
        sign = 1 if chosen == left else -1
        if sign == -1:
            counts["left_only"], counts["right_only"] = counts["right_only"], counts["left_only"]
        totals.update(counts)
        add_usage(usage, p["all_attempt_delta_left_minus_right"], sign)
        add_usage(both, p["both_success_delta_left_minus_right"], sign)
    return totals, usage, both


def family_scores(families, arms):
    # Weight a semantic family once: six affine language variants are not
    # six independent task families. No held-out rows enter this function.
    return {a: sum((Fraction(sum(r["successes"][a] for r in rows),
                             sum(r["blocks"] for r in rows)) for rows in families.values()),
                    Fraction()) / len(families) for a in arms}


def evaluate(source, plan):
    if not isinstance(source, dict):
        raise ValueError("Malformed label evidence")
    profiles = source.get("profiles")
    if not isinstance(profiles, list) or not natural(source.get("complete_blocks")) or not natural(source.get("planned_blocks")):
        raise ValueError("Invalid tradeoff report counts")
    if source["complete_blocks"] > source["planned_blocks"]:
        raise ValueError("More complete blocks than planned")
    cohorts, seen = defaultdict(lambda: defaultdict(list)), set()
    counts = Counter(planned_blocks=source["planned_blocks"], complete_blocks=source["complete_blocks"],
                     excluded_non_multilingual_blocks=0, eligible_blocks=0, scored_blocks=0,
                     abstained_blocks=0, selected_successes=0, omit_successes=0,
                     selected_only=0, omit_only=0, scored_folds=0, abstained_folds=0)
    sum_blocks = 0
    for p in profiles:
        r = parse_profile(p, plan)
        identity = r["identity"]
        if identity in seen:
            raise ValueError("Duplicate verified case profile")
        seen.add(identity)
        sum_blocks += r["blocks"]
        case = identity[2]
        if case not in ALL_CASES:
            counts["excluded_non_multilingual_blocks"] += r["blocks"]
            continue
        # Keep the exact task contract separate, including the public oracle,
        # shell and child profile. A matching tool graph alone does not say
        # whether verification listed one failure or every failing routine.
        language, family = variant(case)
        suffix = case.removeprefix(PREFIX + language + "-" + family)
        task = suffix.removeprefix("-") or "directed"
        cohorts[(identity[:2]+identity[3:], r["arms"], task)][family].append(r)
        counts["eligible_blocks"] += r["blocks"]
    if sum_blocks != source["complete_blocks"]:
        raise ValueError("Profile coverage contradicts complete block total")
    result = []
    total_usage, total_both = usage_empty(), usage_empty()
    for (profile, arms, task), families in sorted(cohorts.items()):
        omit = next(a for a in arms if a[0] == "omit")
        folds = []
        for heldout, test in sorted(families.items()):
            train = {f: rows for f, rows in families.items() if f != heldout}
            n_train = sum(r["blocks"] for rows in train.values() for r in rows)
            n_test = sum(r["blocks"] for r in test)
            fold = dict(held_out_family=heldout,
                        held_out_cases=sorted(r["identity"][2] for r in test),
                        training_families={f:sum(r["blocks"] for r in rows) for f,rows in sorted(train.items())},
                        training_blocks=n_train, test_blocks=n_test)
            if len(train) < MIN_FAMILIES or n_train < MIN_BLOCKS:
                fold.update(status="abstained", reason="insufficient_other_families")
            else:
                scores = family_scores(train, arms)
                # Omit wins a tie; no evidence means no promoted choice.
                chosen = min(arms, key=lambda a:(-scores[a], a != omit, arm_order(a)))
                fold["training_scores"] = [{**arm_definition(a),
                    "family_balanced_success":float(scores[a]),
                    "successes":sum(r["successes"][a] for rows in train.values() for r in rows)} for a in arms]
                if not scores[chosen]:
                    fold.update(status="abstained", reason="no_observed_training_success")
                else:
                    outcomes, usage, both = held_out_outcomes(test, chosen, omit)
                    fold.update(status="scored", selected=arm_definition(chosen),
                                outcomes=dict(outcomes),
                                all_attempt_delta_vs_omit=usage_json(usage),
                                both_success_delta_vs_omit=usage_json(both))
                    counts.update(scored_folds=1, scored_blocks=n_test,
                        selected_successes=outcomes["both_pass"]+outcomes["left_only"],
                        omit_successes=outcomes["both_pass"]+outcomes["right_only"],
                        selected_only=outcomes["left_only"], omit_only=outcomes["right_only"])
                    add_usage(total_usage, usage_json(usage), 1)
                    add_usage(total_both, usage_json(both), 1)
            if fold["status"] == "abstained":
                counts.update(abstained_folds=1, abstained_blocks=n_test)
            folds.append(fold)
        result.append(dict(profile=list(profile), task_variant=task,
                           arms=[arm_definition(a) for a in arms], folds=folds))
    return {**dict(counts), "incomplete_blocks":source["planned_blocks"]-source["complete_blocks"],
            "all_attempt_delta_vs_omit":usage_json(total_usage),
            "both_success_delta_vs_omit":usage_json(total_both), "profiles":result}


def transfer(report, source_sha256=None):
    if (not isinstance(report, dict) or report.get("schema") != INPUT_SCHEMA
            or report.get("status") != "observed" or report.get("deployment") != "shadow_only"
            or not digest(report.get("plan_sha256"),64) or not digest(report.get("sdk_sha"),40)):
        raise ValueError("Expected observed matched-tradeoff evidence")
    if source_sha256 is not None and not digest(source_sha256,64):
        raise ValueError("Invalid input evidence digest")
    plan = report["plan_sha256"]
    return {"schema":SCHEMA, "status":"observed", "deployment":"shadow_only",
            "plan_sha256":plan, "sdk_sha":report["sdk_sha"], "tradeoffs_sha256":source_sha256,
            "split":"leave_one_semantic_repair_family_out",
            "minimum_training_families":MIN_FAMILIES, "minimum_training_blocks":MIN_BLOCKS,
            **{label:evaluate(report[label],plan) for label in LABELS}}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tradeoffs", type=Path)
    parser.add_argument("--tradeoffs-sha256", required=True)
    args = parser.parse_args()
    try:
        if not digest(args.tradeoffs_sha256,64) or not 1 <= args.tradeoffs.stat().st_size <= 128*1024*1024:
            raise ValueError("Invalid tradeoff digest/size")
        raw = args.tradeoffs.read_bytes()
        if hashlib.sha256(raw).hexdigest() != args.tradeoffs_sha256:
            raise ValueError("Tradeoff publication digest mismatch")
        result = transfer(json.loads(raw),args.tradeoffs_sha256)
    except (ValueError, KeyError, TypeError, OSError) as exc:
        parser.error(str(exc))
    print(json.dumps(result,sort_keys=True,separators=(",",":")))


if __name__ == "__main__":
    main()

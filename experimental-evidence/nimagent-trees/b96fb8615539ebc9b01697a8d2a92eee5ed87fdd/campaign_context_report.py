"""Describe paired context outcomes without turning token savings into quality.

Inputs are the publication module's allowlisted projections. A matched pair
needs two successful trajectories before its input reduction is interpreted as
an observed saving. Two repetitions do not establish statistical equivalence.
"""
from __future__ import annotations

from collections import Counter, defaultdict


def _known_sum(rows, key):
    values = [row.get(key) for row in rows]
    if not values or any(type(value) is not int or value < 0 for value in values):
        return None
    return sum(values)


def _context_stability(calls, manifests):
    """Compare adjacent completed SDK calls, not physical cache hits.

    A manifest is attributable only by its unique (stage, ID) pair.
    Never bridge missing/failed calls or infer a match from absent hashes.
    """
    lookup = defaultdict(list)
    for manifest in manifests:
        mid = manifest.get("manifest_id")
        if isinstance(mid, str) and mid:
            lookup[(manifest.get("stage"), mid)].append(manifest)

    def digest(call, key):
        mid = call.get("manifest_id")
        if call.get("status") != "completed" or not isinstance(mid, str) or not mid:
            return None
        rows = lookup.get((call.get("stage"), mid), [])
        if len(rows) != 1 or rows[0].get("budget_failure_code"):
            return None
        value = rows[0].get(key)
        if not isinstance(value, str) or len(value) != 64:
            return None
        value = value.lower()
        return value if all(c in "0123456789abcdef" for c in value) else None

    def comparison(left, right, key):
        a, b = digest(left, key), digest(right, key)
        return "unknown" if a is None or b is None else ("same" if a == b else "changed")

    def empty():
        return {"recorded_transitions": 0,
                **{name: {"same": 0, "changed": 0, "unknown": 0}
                   for name in ("system_prefix", "tool_schema", "both")}}

    stages = defaultdict(empty)
    for left, right in zip(calls, calls[1:]):
        row = stages[right.get("stage")]
        row["recorded_transitions"] += 1
        a, b = left.get("index"), right.get("index")
        contiguous = type(a) is int and type(b) is int and a > 0 and b == a + 1
        prefix = comparison(left, right, "stable_prefix_sha256") if contiguous else "unknown"
        schema = comparison(left, right, "tool_schema_sha256") if contiguous else "unknown"
        joint = ("unknown" if "unknown" in (prefix, schema) else
                 "same" if prefix == schema == "same" else "changed")
        for name, result in (("system_prefix", prefix), ("tool_schema", schema), ("both", joint)):
            row[name][result] += 1
    return stages


def context_report(plan, receipts, budget):
    by_id = {row["job_id"]: row for row in receipts}
    attempts = defaultdict(list)
    for row in budget.get("attempts", []):
        attempts[row["job_id"]].append(row)
    trajectories, pairs = [], defaultdict(dict)
    for job in plan["jobs"]:
        record = by_id.get(job["id"], {})
        checks = record.get("checks", {})
        physical = attempts[job["id"]]
        metrics = record.get("metrics", {})
        observed = (record.get("status") in {"passed", "failed"} and
                    all(type(record.get(key)) is bool for key in ("content_pass", "format_pass", "completion_pass", "authority_pass")))
        success = (observed and record.get("status") == "passed" and len(checks.get("steps", [])) == 3 and
                   all(record.get(key) is True for key in ("content_pass", "format_pass", "completion_pass", "authority_pass")) and
                   checks.get("citations_pass") is True and checks.get("quality_success") is True)
        settled = bool(physical) and all(row.get("status") == "settled" for row in physical)
        row = {key: job[key] for key in ("id", "pair_id", "pair_position", "case_id", "lane_id",
                                        "repetition", "composition_policy", "corpus_target_tokens")}
        row.update(status=record.get("status", "unrecorded"), quality_observed=observed,
                   quality_success=success,
                   quality={key: record.get(key) for key in ("content_pass", "format_pass", "completion_pass", "authority_pass")},
                   physical_posts=len(physical), usage_settled=settled,
                   provider_input_tokens=_known_sum(physical, "prompt_tokens") if settled else None,
                   provider_output_tokens=_known_sum(physical, "completion_tokens") if settled else None,
                   cached_prompt_tokens=_known_sum(physical, "cached_prompt_tokens") if settled else None,
                   reasoning_tokens=_known_sum(physical, "reasoning_tokens") if settled else None,
                   accounted_usd_micros=sum(item["accounted_usd_micros"] for item in physical),
                   estimated_usd_micros=_known_sum(physical, "estimated_usd_micros") if settled else None,
                   stages=[],
                   stage_usage_complete=(not metrics.get("auxiliary_usage_unattributed", False) and
                       len(metrics.get("calls", [])) == len(physical) and bool(physical)))
        row["quality"]["citations_pass"] = checks.get("citations_pass")
        stability = _context_stability(metrics.get("calls", []), metrics.get("context_manifests", []))
        for stage in ("initial", "reuse", "update"):
            calls = [call for call in metrics.get("calls", []) if call.get("stage") == stage]
            manifests = [manifest for manifest in metrics.get("context_manifests", []) if manifest.get("stage") == stage]
            verdict = next((step for step in checks.get("steps", []) if step.get("stage") == stage), {})
            row["stages"].append({"stage": stage, "quality": verdict,
                "scope": "SDK inference journal; all physical attempts are accounted at trajectory level",
                "usage_attribution_complete": row["stage_usage_complete"],
                "recorded_calls": len(calls), "context_stability": stability[stage],
                "input_tokens": _known_sum(calls, "input_tokens"),
                "output_tokens": _known_sum(calls, "output_tokens"),
                "cached_prompt_tokens": _known_sum(calls, "cached_prompt_tokens"),
                "reasoning_tokens": _known_sum(calls, "reasoning_tokens"),
                "manifest_ids": [manifest["manifest_id"] for manifest in manifests],
                "source_tokens_estimated": _known_sum(manifests, "source_tokens"),
                "recalled_read_fragments": _known_sum(manifests, "recalled_read_fragments"),
                "refreshed_read_fragments": _known_sum(manifests, "refreshed_read_fragments"),
                "linked_reference_fragments": _known_sum(manifests, "linked_reference_fragments"),
                "fixed_overhead_tokens_estimated": _known_sum(manifests, "fixed_overhead_tokens"),
                "tool_schema_tokens_estimated": _known_sum(manifests, "tool_schema_tokens")})
        trajectories.append(row)
        pairs[job["pair_id"]][job["composition_policy"]] = row
    comparisons = []
    for pair_id, policies in sorted(pairs.items()):
        full, composer = policies.get("full"), policies.get("composer")
        relation = "incomparable"
        if full and composer and full["quality_observed"] and composer["quality_observed"]:
            relation = ("both_successful" if full["quality_success"] and composer["quality_success"] else
                        "full_only" if full["quality_success"] else
                        "composer_only" if composer["quality_success"] else "both_unsuccessful")
        comparison = {"pair_id": pair_id, "quality_relation": relation,
                      "full_job_id": full["id"] if full else None,
                      "composer_job_id": composer["id"] if composer else None,
                      "observed_input_saving_tokens": None, "observed_input_reduction_fraction": None,
                      "estimated_cost_saving_usd_micros": None}
        if relation == "both_successful" and full["usage_settled"] and composer["usage_settled"]:
            left, right = full["provider_input_tokens"], composer["provider_input_tokens"]
            if left is not None and right is not None:
                comparison["observed_input_saving_tokens"] = left - right
                comparison["observed_input_reduction_fraction"] = (left - right) / left if left else None
            left_cost, right_cost = full["estimated_usd_micros"], composer["estimated_usd_micros"]
            if left_cost is not None and right_cost is not None:
                comparison["estimated_cost_saving_usd_micros"] = left_cost - right_cost
        comparisons.append(comparison)
    return {"protocol": "nimagent-context-comparison-report/1", "campaign_id": plan["campaign_id"],
            "experiment_axis": "selection-load", "trajectories": trajectories, "pairs": comparisons,
            "pair_counts": dict(sorted(Counter(row["quality_relation"] for row in comparisons).items())),
            "interpretation": {
                "quality": "facts, schema, citations, completion and authority; no cost threshold",
                "input_saving": "full minus composer over every physical inference, only for two successful trajectories",
                "context_sizes": "nominal source estimates, distinct from provider-reported input tokens",
                "cache": "reported counters only; a matching prefix does not prove a cache hit; absent is null",
                "context_stability": "adjacent recorded SDK calls within a trajectory; attributed to the later stage; missing, ambiguous or non-completed observations are unknown; not wire-prefix length or cache hits",
                "cost": "accounted amounts retain unknown holds; cache-based estimates are not provider invoices",
                "inference": "matched pilot observations, not statistical equivalence or a general model ranking",
                "scope": "increasing competing documents at fixed required facts; dense evidence is a separate future axis"}}

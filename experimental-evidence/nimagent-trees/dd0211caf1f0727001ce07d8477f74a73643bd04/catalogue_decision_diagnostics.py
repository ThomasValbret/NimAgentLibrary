"""Observational per-inference catalogue exposure and continuation diagnostics.

Only symbolic, already-sanitized trace-observation/2 rows are consumed.
The earlier requested batch is not the SDK cycle stage. A later choice is
an observed outcome, not a causal label for catalogue presence or relevance.
"""
from collections import Counter, defaultdict

from catalogue_fixtures import STAGES, LONG_STAGES
from campaign_plan import sha256

CYCLE_STAGES = {"unobserved", "explore", "after_search", "after_read",
                "after_edit", "after_command", "recovery"}
TOOL_FAMILIES = {
    "scopeDiscover": "search", "searchDiscovery": "search",
    "searchRelevantPassages": "search", "workSearch": "search",
    "scopeReadFile": "read", "read_context_fragment": "read", "workRead": "read",
    "workEditExact": "edit", "workEditHashline": "edit", "workEditPatch": "edit",
    "workEdit": "edit", "workCommand": "command", "workShell": "command", "consultWorkspace": "delegate",
    "cognitiveCompute": "compute", "artifactRead": "artifact",
}
TOOLS = set(TOOL_FAMILIES)
LAYOUT_STATUSES = {"admitted", "disabled", "omitted", "not_admitted",
                   "stage_suppressed", "budget_exceeded", "empty", "unavailable",
                   "not_sent", "indispensable_overflow"}
INFERENCE_TERMINALS = {"jekInferenceCompleted", "jekInferenceFailed"}
TOOL_TERMINALS = {"jekToolCompleted", "jekToolDenied", "jekToolFailed"}
PLACEMENTS = {"omit","before_history","before_latest_user","before_decision","decision_tail"}
PROFILE_FIELDS = ("provider", "model", "model_digest", "case", "architecture",
                  "harness_fingerprint", "placement")
DESCRIPTOR_FIELDS = ("catalogue_ranking", "context_limit_tokens", "catalogue_token_cap",
                     "max_steps", "max_tool_calls")
FEATURE_GROUP_FIELDS = ("question_stage", "cycle_stage", "layout_status",
                        "effective_placement", "previous_batch", "previous_outcome",
                        "prior_search_decisions")
GROUP_FIELDS = PROFILE_FIELDS + DESCRIPTOR_FIELDS + FEATURE_GROUP_FIELDS
MEASURES = ("catalogue_tokens", "catalogue_rows", "estimated_prompt_tokens",
            "source_tokens", "tool_schema_tokens", "preparation_us")
SCHEMA = "nimagent.catalogue-decision-diagnostics/1"


def positive(value):
    return type(value) is int and value > 0


def nonnegative(value):
    return value if type(value) is int and value >= 0 else None


def allowed(value, choices, fallback="unobserved"):
    return value if isinstance(value, str) and value in choices else fallback


def indexed(rows, field):
    result = defaultdict(list)
    for row in rows:
        if isinstance(row, dict) and positive(row.get(field)):
            result[row[field]].append(row)
    return result


def exposure(manifest):
    rows = manifest.get("catalogue_rows")
    tokens = nonnegative(manifest.get("catalogue_tokens"))
    layout = allowed(manifest.get("layout_status"), LAYOUT_STATUSES)
    placement = allowed(manifest.get("placement"), PLACEMENTS | {"none"})
    measures = {key:nonnegative(manifest.get(key)) for key in MEASURES[2:]}
    stage = "unobserved"
    if not isinstance(rows, list) or not all(isinstance(r, dict) for r in rows):
        return dict(layout_status="unobserved", cycle_stage=stage, effective_placement="unobserved",
                    catalogue_tokens=None, catalogue_rows=None, **measures)
    if layout == "admitted":
        if tokens is None or tokens == 0 or placement not in PLACEMENTS - {"omit"}:
            layout = "unobserved"
        else:
            stages = {allowed((r.get("forecast_features") or {}).get("cycle_stage"), CYCLE_STAGES)
                      for r in rows if isinstance(r.get("forecast_features"), dict)}
            # Missing or conflicting metadata cannot imply a stage.
            if rows and all(isinstance(r.get("forecast_features"), dict) for r in rows) and len(stages) == 1:
                stage = next(iter(stages))
    elif layout == "stage_suppressed":
        raw = manifest.get("suppressed_stages")
        count = manifest.get("suppressed_report_count")
        if (rows or tokens != 0 or manifest.get("placement") != "none" or
                not isinstance(raw, list) or not raw or
                not positive(count) or count > 8192 or len(raw) != len(set(x for x in raw if isinstance(x,str))) or
                len(raw) > count or any(not isinstance(s,str) or s not in CYCLE_STAGES - {"unobserved","recovery"} for s in raw)):
            layout = "unobserved"
        elif len(raw) == 1:
            stage = raw[0]
    elif layout != "unobserved" and (rows or tokens is None or tokens != 0):
        # A non-admitted layout cannot be treated as an observed zero exposure
        # if the receipt and its metadata conflict.
        layout = "unobserved"
    return dict(layout_status=layout, cycle_stage=stage,
                effective_placement=placement if layout != "unobserved" else "unobserved",
                catalogue_tokens=tokens if layout != "unobserved" else None,
                catalogue_rows=len(rows) if layout != "unobserved" else None, **measures)


def tool_result(event):
    if event["kind"] == "jekToolDenied":
        return "denied"
    if event["kind"] == "jekToolFailed":
        return "dispatch_failed"
    logical = event.get("tool_result_observation")
    if logical == "failed":
        return "logical_failed"
    if logical == "succeeded":
        return "logical_succeeded"
    return "dispatch_only"


def continuation(window, start, receipts, coverage):
    """Match one exact inference, its requests and their terminal receipts.

    Requests/terminal events beyond the next inference boundary are not guessed
    back into the previous decision (e.g. nested or interrupted executions).
    """
    action = start.get("action")
    terminal = [e for e in window if e.get("action") == action and e.get("kind") in INFERENCE_TERMINALS]
    status = "unobserved"
    if len(terminal) == 1 and terminal[0].get("manifest") in (None, start.get("manifest")):
        status = "completed" if terminal[0]["kind"] == "jekInferenceCompleted" else "failed"
    requests = [e for e in window if e.get("parent") == action and e.get("kind") == "jekToolRequested"]
    foreign_requests = sum(e.get("parent") != action and e.get("kind") == "jekToolRequested" for e in window)
    outcomes = Counter()
    outcomes["inference_" + status] = 1
    if status != "completed":
        coverage["inference_terminal_unresolved" if status == "unobserved" else "inference_failed"] += 1
        return outcomes, "unobserved", "unobserved"
    if (foreign_requests or any(not positive(e.get("action")) or e["action"] == action or
            not isinstance(e.get("tool"), str) or e["tool"] not in TOOLS | {"other_tool"} or
            e["i"] <= terminal[0]["i"] for e in requests) or
            len({e["action"] for e in requests}) != len(requests)):
        coverage["ambiguous_request_batches"] += 1
        outcomes["first_tool_unobserved"] = 1
        return outcomes, "unobserved", "unobserved"
    if not requests:
        # This is not a claim that the model answered correctly or requested
        # no tools in its raw response: only no linked dispatch was observed.
        outcomes["first_tool_none_observed"] = 1
        return outcomes, "none_observed", "none_observed"
    families = set()
    outcomes["first_tool_" + allowed(requests[0].get("tool"), TOOLS, "other_tool")] = 1
    outcomes["requested_tools"] = len(requests)
    results = []
    terminals = indexed((e for e in window if e.get("kind") in TOOL_TERMINALS), "action")
    for request in requests:
        tool = allowed(request.get("tool"), TOOLS, "other_tool")
        families.add(TOOL_FAMILIES.get(tool, "other"))
        outcomes["request_" + tool] += 1
        matches = terminals.get(request["action"], [])
        result = "terminal_unobserved"
        if (len(matches) == 1 and matches[0].get("parent") == action and
                matches[0].get("tool") == request.get("tool") and matches[0]["i"] > request["i"]):
            result = tool_result(matches[0])
        outcomes["tool_" + result] += 1
        results.append(result)
        # Exact-action independent repair receipts, not an inferred edit or
        # verification from a tool name. Logical failure cannot prove an edit.
        matches = receipts.get(request["action"], [])
        if len(matches) == 1:
            receipt = matches[0]
            if TOOL_FAMILIES.get(tool) == "edit" and receipt.get("kind") == "edit" and result in {"logical_succeeded","dispatch_only"}:
                outcomes["verified_edit_receipts"] += 1
            if (tool == "workCommand" and receipt.get("kind") == "verify" and
                    result in {"logical_succeeded","logical_failed","dispatch_only"} and type(receipt.get("passed")) is bool):
                # If both typed sources are present they must not contradict.
                if (result == "logical_succeeded" and not receipt["passed"]) or (result == "logical_failed" and receipt["passed"]):
                    coverage["contradictory_repair_receipts"] += 1
                else:
                    outcomes["verification_passed" if receipt["passed"] else "verification_failed"] += 1
    batch = next(iter(families)) if len(families) == 1 else "mixed"
    if any(x in {"denied","dispatch_failed","logical_failed"} for x in results):
        return outcomes, batch, "failed"
    if "terminal_unobserved" in results:
        return outcomes, batch, "unobserved"
    if sum(e.get("kind") in TOOL_TERMINALS for e in window) != len(requests):
        coverage["ambiguous_tool_terminals"] += 1
        return outcomes, batch, "unobserved"
    if all(x == "logical_succeeded" for x in results):
        return outcomes, batch, "succeeded"
    return outcomes, batch, "dispatch_only"


def decision_observations(row, coverage):
    """Yield pre-decision features separately from observed continuation counts.

    Reusable for offline learners; only the aggregate is durably published.
    No run-level strict pass is duplicated as a step label.
    """
    coverage["trial_rows"] += 1
    descriptor = row.get("harness_descriptor")
    if (row.get("schema") != "nimagent.trace-observation/2" or not isinstance(descriptor,dict) or
            row.get("harness_fingerprint") != sha256(descriptor) or
            descriptor.get("architecture") != row.get("architecture")):
        coverage["unprofiled_trials"] += 1
        return
    raw_manifests = row.get("context_manifests", [])
    manifests = indexed(raw_manifests, "manifest")
    coverage["manifest_records"] += len(raw_manifests)
    joined = set()
    for stage in row.get("stages", []):
        if not isinstance(stage, dict) or stage.get("attempted") is not True:
            continue
        coverage["attempted_question_stages"] += 1
        events = stage.get("events")
        if not isinstance(events, list) or not events:
            coverage["missing_stage_traces"] += 1
            continue
        if any(not isinstance(e, dict) or type(e.get("i")) is not int or e["i"] != i for i,e in enumerate(events)):
            coverage["invalid_stage_order"] += 1
            continue
        starts = [e for e in events if e.get("kind") == "jekInferenceStarted"]
        coverage["inference_starts"] += len(starts)
        aliases = indexed(starts, "action")
        receipts = indexed(stage.get("repair_actions", []), "action")
        previous_batch = ("stage_entry" if starts and any(e.get("kind") == "jekRunStarted"
                          for e in events[:starts[0]["i"]]) else "unobserved")
        previous_outcome = "unobserved"
        # Count whole decisions before this inference, even in the omit
        # control. Three denotes 3+. Never condition on the next tool.
        prior_search_decisions = 0
        for i, start in enumerate(starts):
            features = dict(previous_batch=previous_batch, previous_outcome=previous_outcome,
                prior_search_decisions=prior_search_decisions,
                question_stage=allowed(stage.get("stage"), set(STAGES) | set(LONG_STAGES)))
            action = start.get("action")
            if not positive(action) or len(aliases[action]) != 1:
                coverage["ambiguous_inferences"] += 1
                previous_batch = previous_outcome = "unobserved"
                prior_search_decisions = 0
                continue
            end = starts[i+1]["i"] if i+1 < len(starts) else len(events)
            outcomes, previous_batch, previous_outcome = continuation(
                events[start["i"]+1:end], start, receipts, coverage)
            prior_search_decisions = (min(3, prior_search_decisions + 1)
                if (previous_batch, previous_outcome) == ("search", "succeeded") else 0)
            mid = start.get("manifest")
            candidates = manifests.get(mid, []) if positive(mid) else []
            if len(candidates) != 1 or candidates[0].get("stage") != stage.get("stage"):
                coverage["unlinked_manifests"] += 1
                continue
            coverage["joined_inferences"] += 1
            joined.add(mid)
            features.update(exposure(candidates[0]))
            if features["layout_status"] == "unobserved":
                coverage["unobserved_exposures"] += 1
            yield features, outcomes
    coverage["unique_linked_manifests"] += len(joined)
    coverage["unjoined_manifest_records"] += len(raw_manifests) - len(joined)


def count_row(row, groups, coverage):
    descriptor = row.get("harness_descriptor")
    descriptor = descriptor if isinstance(descriptor,dict) else {}
    identity = tuple(row.get(k) for k in PROFILE_FIELDS) + (descriptor.get("catalogue_ranking"),) + tuple(
        nonnegative(descriptor.get(k)) for k in DESCRIPTOR_FIELDS[1:])
    for features, outcomes in decision_observations(row, coverage):
        key = identity + tuple(features[k] for k in FEATURE_GROUP_FIELDS)
        counts = groups.setdefault(key, Counter())
        counts["inferences"] += 1
        counts.update(outcomes)
        for field in MEASURES:
            if features[field] is not None:
                counts[field + "_observations"] += 1
                counts[field + "_sum"] += features[field]


def report(plan_sha, sdk_sha, groups, coverage):
    return {"schema": SCHEMA, "plan_sha256": plan_sha, "sdk_sha": sdk_sha,
            "evaluation": "observed_continuations_only", "deployment": "shadow_only",
            "coverage": dict(coverage),
            "by_configuration": [{**dict(zip(GROUP_FIELDS, key)), **dict(counts)}
                for key, counts in sorted(groups.items(), key=lambda item: str(item[0]))]}


def replay(path, expected):
    """Reaggregate a single historically published, digest-verified plan."""
    from catalogue_credit_dataset import checked_rows, MAX_TRIALS
    from context_policy_placement import digest
    groups, coverage = {}, Counter()
    plan_sha = sdk_sha = None
    for row in checked_rows(path, expected):
        if not digest(row.get("plan_sha256"),64) or not digest(row.get("sdk_sha"),40):
            raise ValueError("Invalid trace plan/source identity")
        if plan_sha is None:
            plan_sha, sdk_sha = row["plan_sha256"], row["sdk_sha"]
        if (row["plan_sha256"],row["sdk_sha"]) != (plan_sha,sdk_sha):
            raise ValueError("Mixed plan/source identities")
        if coverage["trial_rows"] >= MAX_TRIALS:
            raise ValueError("Too many trace rows")
        count_row(row,groups,coverage)
    if plan_sha is None:
        raise ValueError("No verified trace rows")
    return report(plan_sha,sdk_sha,groups,coverage)


def main():
    import argparse
    import json
    from pathlib import Path
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("observations", type=Path)
    parser.add_argument("--observations-sha256",required=True)
    args = parser.parse_args()
    try:
        result = replay(args.observations,args.observations_sha256)
    except (ValueError, KeyError, TypeError, OSError) as exc:
        parser.error(str(exc))
    print(json.dumps(result,sort_keys=True,separators=(",",":")))


if __name__ == "__main__":
    main()

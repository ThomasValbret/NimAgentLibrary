#!/usr/bin/env python3
"""Delayed, *observational* outcome dataset from verified depth-3 traces.

Only completed single-objective missions with real, joined read receipts.
The outcome describes an observed chosen source, never an unchosen candidate
or the counterfactual effect of changing the context. No source identifiers,
text, or future observations enter the model features.
"""
import argparse
from collections import Counter, defaultdict
import hashlib
import json
from pathlib import Path
import re

from catalogue_fixtures import SINGLE_MISSION_CASES, REPAIR_CASES, repetition_family, target_indices
from catalogue_neural_dataset import profile_id
from context_policy_learning import read_rows, profile, enriched_forecast_features

SCHEMA = "nimagent.catalogue-credit-dataset/1"
LONG_SCHEMA = "nimagent.catalogue-credit-dataset/2"
CASES = SINGLE_MISSION_CASES + REPAIR_CASES
MODES = {"stable", "lexical", "reactive", "progressive", "cycle", "objective", "objective_adaptive","relational","coverage","handoff","action_silent","search_gated","recovery_only","search_handoff"}
MAX_TRIALS = 4096
MAX_SAMPLES = 65536
MAX_TRACE_BYTES = 128 * 1024 * 1024


def positive_int(x):
    return type(x) is int and x > 0


def source_features(manifest, read, mode):
    """Deduplicate *source editions*, not declarations. Reject ambiguous
    path/reference joins and any missing prefix feature on the chosen row."""
    if manifest.get("layout_status") != "admitted":
        return None
    raw_rows = manifest.get("catalogue_rows", [])
    if read.get("handle") is not None and not any(
            r.get("handle") == read["handle"] and r.get("ref") == read.get("ref")
            and r.get("revision") == read["revision"] for r in raw_rows):
        return None
    seen = set()
    rows = []
    for r in raw_rows:
        key = r.get("ref"), r.get("revision")
        if not all(positive_int(v) for v in key) or key in seen:
            continue
        seen.add(key)
        rows.append(r)
    if len(rows) < 2:
        return None
    candidates = []
    for ordinal, r in enumerate(rows):
        if r.get("revision") != read["revision"]:
            continue
        if read.get("ref") is not None:
            match = r.get("ref") == read["ref"]
        else:
            match = positive_int(read.get("path")) and r.get("path") == read["path"]
        if match:
            candidates.append((ordinal, r))
    if len(candidates) != 1:
        return None
    ordinal, r = candidates[0]
    f = r.get("forecast_features")
    if (not isinstance(f, dict) or f.get("mode") != mode or f.get("kind") != r.get("kind")
            or f.get("kind") not in {"code", "document"}
            or f.get("phase") not in {"initial", "after_search", "after_read", "after_read_search"}
            or type(f.get("overlap")) is not int or not 0 <= f["overlap"] <= 4
            or type(f.get("baseline_rank")) is not int or not 1 <= f["baseline_rank"] <= 8192
            or type(f.get("fully_read")) is not bool):
        return None
    extra = enriched_forecast_features(f, manifest)
    if extra is None:
        return None
    # Mode is an exact profile key, not a feature. Features 17 and 18
    # encode confirmed coverage and displayed source position respectively.
    return [f["kind"], f["phase"], f["overlap"], min(12, f["baseline_rank"]-1),
            *extra, int(f["fully_read"]), min(12, ordinal)]


def joined_actions(events, max_steps=32):
    if (not isinstance(events, list) or not events or len(events) > 65536
            or any(not isinstance(e, dict) or type(e.get("i")) is not int or e["i"] != i
                   for i, e in enumerate(events))):
        return None
    inf, requests, completions = {}, {}, {}
    terminals = []
    for e in events:
        kind, action = e.get("kind"), e.get("action")
        if kind in {"jekInferenceStarted","jekToolRequested","jekToolCompleted"}:
            if not positive_int(action):
                return None
            target = inf if kind == "jekInferenceStarted" else requests if kind == "jekToolRequested" else completions
            if action in target:
                return None
            target[action] = e
        if kind in {"jekRunCompleted","jekRunFailed","jekTaskSuspended"}:
            terminals.append(e)
    if len(terminals) != 1 or terminals[0]["kind"] != "jekRunCompleted" or not 1 <= len(inf) <= max_steps:
        return None
    terminal = terminals[0]
    if any(e["i"] >= terminal["i"] for e in inf.values()):
        return None
    positions = {e["action"]: i+1 for i,e in enumerate(inf.values())}
    return inf, requests, completions, positions, terminal


def receipt_join(action, tool, joined):
    inf, requests, completions, positions, terminal = joined
    request, completed = requests.get(action), completions.get(action)
    if (not request or not completed or request.get("tool") != tool or completed.get("tool") != tool
            or completed.get("parent") != request.get("parent")):
        return None
    parent = inf.get(request.get("parent"))
    if not parent or not parent["i"] < request["i"] < completed["i"] < terminal["i"]:
        return None
    # Parent must be the current inference, not a stale or fabricated link.
    if any(parent["i"] < e["i"] <= request["i"] for e in inf.values()):
        return None
    return parent, completed, positions[parent["action"]]


def repair_reads(stage, joined, mission_success, target_count=2):
    """The latest read since the previous edit of a path can be attributed
    to its final edit, only if the final snapshot was independently verified.
    It is an evidence chain, not proof the read caused the edit."""
    actions = stage.get("repair_actions")
    if not isinstance(actions, list):
        return None
    last_ordinal, seen = -1, set()
    reads, last_edits, last_reads, credit_reads, final_checks = [], {}, {}, {}, []
    for a in actions:
        if not isinstance(a, dict) or a.get("kind") not in {"read","edit","verify"}:
            return None
        kind = a["kind"]
        action = a.get("action")
        event = receipt_join(action, {"read":"workRead","edit":"workEdit","verify":"workCommand"}[kind], joined)
        if event is None or action in seen:
            return None
        _, completed, position = event
        if (type(a.get("ordinal")) is not int or a["ordinal"] != completed["i"] or a["ordinal"] <= last_ordinal
                or type(a.get("inference")) is not int or a["inference"] != position):
            return None
        seen.add(action)
        last_ordinal = a["ordinal"]
        if kind in {"read","edit"}:
            if not positive_int(a.get("path")) or not positive_int(a.get("revision")):
                return None
            path = a["path"]
            if kind == "read":
                first, last = a.get("start_line"), a.get("end_line")
                if not positive_int(first) or not positive_int(last) or first > last:
                    return None
                reads.append(a)
                last_reads[path] = a
            else:
                last_edits[path] = a["ordinal"]
                before = last_reads.pop(path,None)
                # Retain only the most recent read before the final applied
                # edit, covering the actual arithmetic line of the routine.
                credit_reads[path] = (before["action"] if before and before["revision"] != a["revision"]
                                      and before["start_line"] <= 2 <= before["end_line"] else None)
        elif type(a.get("passed")) is not bool:
            return None
        elif a["passed"] and a.get("final_snapshot_match") is True:
            final_checks.append(a["ordinal"])
    labels = stage.get("labels", {})
    if any(type(labels.get(k)) is not bool for k in ("repair_hidden_pass","repair_agent_verified_final")):
        return None
    proven = (mission_success and labels["repair_hidden_pass"] and labels["repair_agent_verified_final"]
              and labels.get("repair_target_count", 2) == target_count
              and labels.get("repair_verified_edit_count") == target_count and len(last_edits) == target_count
              and bool(final_checks) and max(final_checks) > max(last_edits.values()))
    credited = set(credit_reads.values()) if proven else set()
    return [(dict(a, tool="workRead"), a["action"] in credited) for a in reads]


def mission_reads(stage, joined, mission_success):
    reads = stage.get("verified_reads")
    if not isinstance(reads,list):
        return None
    observed, ids = [], set()
    for r in reads:
        if (not isinstance(r,dict) or r.get("tool") not in {"scopeReadFile","read_context_fragment"}
                or not positive_int(r.get("ref")) or not positive_int(r.get("revision"))
                or not positive_int(r.get("start_line")) or not positive_int(r.get("end_line"))
                or r["start_line"] > r["end_line"] or type(r.get("oracle_supports")) is not bool
                or r.get("action") in ids or receipt_join(r.get("action"),r["tool"],joined) is None):
            return None
        ids.add(r["action"])
        observed.append((r,mission_success and r["oracle_supports"]))
    return observed


def datasets(rows, metadata=None, excludes=None):
    if excludes is None:
        excludes = Counter()
    groups, counts, schemas = defaultdict(list), Counter(), {}
    seen = set()
    for row in rows:
        case = row.get("case")
        if case not in CASES:
            excludes["not_single_mission"] += 1
            continue
        trial = row.get("trial_id")
        if not isinstance(trial,str) or not trial or trial in seen:
            raise ValueError("Duplicate or missing trial identity")
        seen.add(trial)
        repetition = row.get("repetition")
        if not positive_int(repetition):
            raise ValueError("Invalid trial family")
        family = repetition_family(case,repetition)
        fold = row.get("repetition_fold")
        if row.get("repetition_family") != family or type(fold) is not int or fold != family%5:
            raise ValueError("Mixed held-out family")
        labels, stages = row.get("labels",{}), row.get("stages",[])
        # Recovered presentation may differ from the strict verdict: this
        # measures mission success independently of avoidable formatting.
        success = labels.get("recoverable_exact")
        if (row.get("status") not in {"passed","failed"} or labels.get("authority") is not True
                or row.get("failure_class") in {"budget","transport","worker_exit","worker_deadline",
                                              "prerequisite","context_limit","private_evidence_unverified",
                                              "invalid_worker_receipt","authority"}
                or type(success) is not bool or len(stages) != 1
                or stages[0].get("labels",{}).get("run_status") != "rsCompleted"
                or stages[0].get("labels",{}).get("completed") is not True):
            excludes["unobserved_terminal"] += 1
            continue
        stage = stages[0]
        descriptor = row.get("harness_descriptor") or {}
        steps = descriptor.get("max_steps", 32) if isinstance(descriptor, dict) else None
        if type(steps) is not int or steps not in (4,8,16,24,32,64):
            excludes["invalid_step_ceiling"] += 1
            continue
        joined = joined_actions(stage.get("events",[]), steps)
        mode = descriptor.get("catalogue_ranking")
        key = (*profile(row),row.get("sdk_sha"),row.get("placement"),mode)
        if joined is None or mode not in MODES or any(not isinstance(v,str) or not v for v in key):
            excludes["unidentifiable_profile_or_trace"] += 1
            continue
        if row.get("placement") == "omit":
            excludes["catalogue_omitted"] += 1
            continue
        reads = repair_reads(stage,joined,success,len(target_indices(case,row["repetition"]))) if case in REPAIR_CASES else mission_reads(stage,joined,success)
        if reads is None:
            excludes["unverified_read_chain"] += 1
            continue
        manifests = row.get("context_manifests",[])
        index = {m.get("manifest"):m for m in manifests if positive_int(m.get("manifest"))}
        if len(index) != len(manifests):
            excludes["ambiguous_manifest"] += 1
            continue
        samples = []
        for r, credit in reads:
            parent, completed, position = receipt_join(r["action"],r["tool"],joined)
            manifest = index.get(parent.get("manifest"))
            if not manifest or manifest.get("stage") != stage.get("stage"):
                continue
            features = source_features(manifest,r,mode)
            if features is None:
                continue
            terminal = joined[4]
            t0,t1 = parent.get("elapsed_ms"),terminal.get("elapsed_ms")
            residual_ms = t1-t0 if type(t0) is int and type(t1) is int and 0 <= t0 <= t1 else None
            samples.append({"features":features,"direct_credit":bool(credit),
                            "remaining_inferences":len(joined[0])-position,
                            "remaining_ms":residual_ms})
        if len(samples) > 128:
            raise ValueError("Too many observed reads in one trial")
        if not samples:
            excludes["no_visible_attributed_read"] += 1
            continue
        if len(groups[key]) >= MAX_TRIALS or counts[key]+len(samples)>MAX_SAMPLES:
            raise ValueError("Credit dataset exceeds per-profile bound")
        # Version by the frozen envelope, never by a future outcome or observed length.
        schema = LONG_SCHEMA if steps == 64 else SCHEMA
        if schemas.setdefault(key, schema) != schema:
            raise ValueError("Mixed credit horizons in one profile")
        counts[key]+=len(samples)
        groups[key].append({"fold":fold,"mission_success":success,"samples":samples})
    if metadata is not None:
        for key in groups:
            metadata[profile_id(key)] = dict(zip(("provider","model","case","architecture",
                "harness_sha","harness_fingerprint","edition_or_plan","sdk_sha","placement","ranking"),key,strict=True))
    return {profile_id(key):{"schema":schemas[key],"profile_id":profile_id(key),"trials":trials}
            for key,trials in groups.items()}


def checked_rows(path, expected):
    if not re.fullmatch(r"[a-f0-9]{64}",expected) or not 1 <= path.stat().st_size <= MAX_TRACE_BYTES:
        raise ValueError("Invalid trace hash or size")
    # Hash the exact bytes before interpreting anything. The expected digest
    # is supplied from trusted Omnitest evidence, not generated by this tool.
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda:stream.read(1<<20),b""):
            h.update(chunk)
    if h.hexdigest() != expected:
        raise ValueError("Trace publication digest mismatch")
    yield from read_rows(path)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("observations",type=Path)
    parser.add_argument("--sha256",required=True,help="Exact published evidence file SHA-256")
    parser.add_argument("--profile",help="Export this exact profile only")
    args = parser.parse_args()
    try:
        meta, excludes = {}, Counter()
        data = datasets(checked_rows(args.observations,args.sha256),meta,excludes)
        if args.profile:
            result = data[args.profile]
        else:
            schema = LONG_SCHEMA if any(v["schema"] == LONG_SCHEMA for v in data.values()) else SCHEMA
            result = {"schema":schema,"profiles":{k:{"profile":meta[k],"schema":v["schema"],"trials":len(v["trials"]),
                "samples":sum(len(t["samples"]) for t in v["trials"]),
                "folds":sorted({t["fold"] for t in v["trials"]})} for k,v in data.items()},
                "excluded":dict(excludes)}
    except (ValueError, KeyError, OSError) as exc:
        parser.error(str(exc))
    print(json.dumps(result,separators=(",",":"),sort_keys=True))


if __name__ == "__main__":
    main()

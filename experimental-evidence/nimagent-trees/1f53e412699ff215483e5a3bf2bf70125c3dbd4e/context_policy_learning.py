#!/usr/bin/env python3
"""Offline, architecture-conditioned shadow learning; no provider calls.
Whole repetition folds stay together. Outcome labels are never input features.
Legacy v1 data is accepted only with explicit verified harness identity.
"""
import argparse
from collections import Counter, defaultdict
import gzip
import json
import re
from pathlib import Path

ARMS = ("omit", "before_history", "before_latest_user", "before_decision", "decision_tail")
READ = {"scopeReadFile", "read_context_fragment"}
SEARCH = {"scopeDiscover", "searchDiscovery", "searchRelevantPassages"}

def read_rows(path, legacy_harness=None, legacy_architecture=None):
    seen = set()
    with gzip.open(path, "rt") if str(path).endswith(".gz") else open(path) as stream:
        for line in stream:
            row = json.loads(line)
            if row["schema"] == "nimagent.trace-observation/1":
                if not legacy_harness or not re.fullmatch(r"[a-f0-9]{40}", legacy_harness) or not legacy_architecture:
                    raise ValueError("Explicit legacy harness revision and architecture required")
                row.update(harness_sha=legacy_harness, architecture=legacy_architecture,
                           harness_fingerprint="legacy-unobserved", provider="ollama")
            elif row["schema"] != "nimagent.trace-observation/2":
                raise ValueError("Unknown observation schema")
            if row["trial_id"] in seen:
                raise ValueError("Duplicate trial")
            seen.add(row["trial_id"])
            yield row

def profile(row):
    # A provider alias may change its underlying model. Unknown identity stays
    # local to one frozen plan rather than silently merging across campaigns.
    return (*tuple(row.get(k) for k in ("provider","model","case","architecture",
                                     "harness_sha","harness_fingerprint")),
            row.get("model_digest") or row.get("plan_sha256"))

def fit(rows, label):
    counts = defaultdict(Counter)
    for row in rows:
        if row.get("harness_fingerprint") is None or type(row["labels"].get(label)) is not bool:
            continue
        if not any(s.get("attempted") for s in row["stages"]):
            continue
        counts[profile(row)][row["placement"], bool(row["labels"][label])] += 1
    return counts

def recommend(counts, key):
    observations = counts.get(key, {})
    # Beta(1,1) smoothing; require 5 actual observations of every competing arm.
    arms = []
    for arm in ARMS:
        successes, failures = observations.get((arm,True),0), observations.get((arm,False),0)
        n = successes + failures
        if n >= 5:
            arms.append((arm,(successes+1)/(n+2),n,successes))
    if len(arms) != len(ARMS):
        return []
    return sorted(arms,key=lambda x:(-x[1], ARMS.index(x[0])))

def transitions(rows):
    for row in rows:
        for stage in row["stages"]:
            events = stage.get("events",[])
            prior_read = prior_search = prior_denial = 0
            inference = 0
            for i,event in enumerate(events):
                kind = event["kind"]
                if kind == "jekToolCompleted":
                    prior_read += event.get("tool") in READ
                    prior_search += event.get("tool") in SEARCH
                if kind == "jekToolDenied":
                    prior_denial += 1
                if kind != "jekInferenceStarted":
                    continue
                inference += 1
                # Only prefix events available at the moment of inference start.
                key = (*profile(row),row["placement"],stage["stage"],
                       min(inference,3),bool(prior_read),bool(prior_search),bool(prior_denial))
                label = None
                for following in events[i+1:]:
                    if following["kind"] == "jekInferenceStarted":
                        break
                    if following["kind"] == "jekToolRequested":
                        tool = following.get("tool")
                        label = "read" if tool in READ else "search" if tool in SEARCH else "other_tool"
                        break
                    if following["kind"] in {"jekRunCompleted","jekRunFailed"}:
                        label = "terminal"
                        break
                if label:
                    yield key,label

def fit_transitions(rows):
    counts = defaultdict(Counter)
    for key,label in transitions(rows):
        counts[key][label] += 1
    return counts

def evaluate(rows,label):
    totals = Counter()
    for fold in sorted({r["repetition_fold"] for r in rows}):
        train = [r for r in rows if r["repetition_fold"] != fold]
        test = [r for r in rows if r["repetition_fold"] == fold]
        policy = fit(train,label)
        blocks = defaultdict(dict)
        for row in test:
            if (row.get("harness_fingerprint") is not None and type(row["labels"].get(label)) is bool
                    and any(s.get("attempted") for s in row["stages"])):
                block = (row["plan_sha256"],profile(row),row["repetition"])
                blocks[block][row["placement"]] = row
        for (_,key,_),arms in blocks.items():
            ranked = recommend(policy,key)
            if not ranked or any(arm not in arms for arm in ARMS):
                continue
            totals["paired_blocks"] += 1
            totals["ranked_successes"] += arms[ranked[0][0]]["labels"][label] is True
            totals["omit_successes"] += arms["omit"]["labels"][label] is True
            totals["all_arm_successes"] += sum(a["labels"][label] is True for a in arms.values())
        transitions_train = fit_transitions(train)
        global_prior = Counter(label for _,label in transitions(train))
        default_action = min(global_prior,key=lambda x:(-global_prior[x],x)) if global_prior else None
        for key,actual in transitions(test):
            totals["next_action_total"] += 1
            predictions = transitions_train.get(key, {})
            if sum(predictions.values()) < 5:
                continue
            predicted = min(predictions,key=lambda x:(-predictions[x],x))
            totals["next_action_predicted"] += 1
            totals["next_action_correct"] += predicted == actual
            totals["next_action_majority_correct"] += default_action == actual
    return dict(totals)

def reference_choices(rows):
    """One actually verified current read is a positive choice, not a proof of
    irrelevance of the other candidates. Features precede the read action.
    Aliases are trial-local and never features; no cross-project ID memorization.
    """
    for row in rows:
        manifests = {m["manifest"]:m for m in row["context_manifests"]}
        if row.get("harness_fingerprint") is None:
            continue
        for stage in row["stages"]:
            events = stage.get("events",[])
            inferences = {e["action"]:e for e in events if e["kind"]=="jekInferenceStarted"}
            requests = {e["action"]:e for e in events if e["kind"]=="jekToolRequested"}
            for read in stage.get("verified_reads",[]):
                request = requests.get(read.get("action"),{})
                inference = inferences.get(request.get("parent"),{})
                manifest = manifests.get(inference.get("manifest"),{})
                refs = manifest.get("references",[])
                if not any((r["ref"],r["revision"])==(read["ref"],read["revision"]) for r in refs):
                    continue
                choices = []
                for index,r in enumerate(refs):
                    key = (*profile(row),row["placement"],stage["stage"],
                           min(manifest.get("step") or 0,3),min(index,4),r.get("signal","other"))
                    selected = (r["ref"],r["revision"]) == (read["ref"],read["revision"])
                    choices.append((key,selected))
                if len(choices)>1:
                    yield choices

def fit_references(rows):
    counts = defaultdict(Counter)
    for choices in reference_choices(rows):
        for key,selected in choices:
            counts[key][selected] += 1
    return counts

def evaluate_references(rows):
    report = Counter()
    for fold in sorted({r["repetition_fold"] for r in rows}):
        counts = fit_references([r for r in rows if r["repetition_fold"] != fold])
        for choices in reference_choices(r for r in rows if r["repetition_fold"] == fold):
            report["observed_choices"] += 1
            if any(sum(counts.get(key,{}).values()) < 5 for key,_ in choices):
                continue
            def score(choice):
                c = counts[choice[0]]
                return (c[True]+1)/(sum(c.values())+2)
            predicted = max(choices,key=score)
            report["predicted_choices"] += 1
            report["top1_correct"] += predicted[1]
            report["baseline_first_correct"] += choices[0][1]
    return dict(report)

def train(rows):
    counts = fit(rows,"recoverable_exact")
    configs = [{"profile":list(key),"recommendations":[
        {"placement":a,"estimated_success":p,"n":n,"successes":s} for a,p,n,s in recommend(counts,key)]}
        for key in sorted(counts, key=str)]
    refs = sum(len(m.get("references",[])) for row in rows for m in row["context_manifests"])
    reference_counts = fit_references(rows)
    next_counts = fit_transitions(rows)
    return {"schema":"nimagent.context-shadow-policy/1","trials":len(rows),
            "architectures":sorted({r["architecture"] for r in rows}),
            "evaluation":{label:evaluate(rows,label) for label in ("strict_exact","recoverable_exact")},
            "reference_observations":refs,
            "reference_training":"trained_shadow" if reference_counts else "not_identifiable",
            "reference_evaluation":evaluate_references(rows),
            "reference_policy":[{"features":list(key),"observations":sum(c.values()),
                                 "probability_bp":round(10000*(c[True]+1)/(sum(c.values())+2))}
                                for key,c in sorted(reference_counts.items(),key=lambda x:str(x[0])) if sum(c.values())>=5],
            "next_action_policy":[{"features":list(key),"observations":sum(c.values()),"counts":dict(c)}
                                  for key,c in sorted(next_counts.items(),key=lambda x:str(x[0])) if sum(c.values())>=5],
            "policy":configs,"deployment":"shadow_only"}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("observations",type=Path)
    parser.add_argument("--legacy-harness-sha")
    parser.add_argument("--legacy-architecture")
    args = parser.parse_args()
    print(json.dumps(train(list(read_rows(args.observations,args.legacy_harness_sha,args.legacy_architecture))),
                     indent=2,sort_keys=True))

if __name__ == "__main__":
    main()

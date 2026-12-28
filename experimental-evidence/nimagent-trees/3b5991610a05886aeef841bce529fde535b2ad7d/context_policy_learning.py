#!/usr/bin/env python3
"""Offline, architecture-conditioned shadow learning; no provider calls.
Whole repetition folds stay together. Outcome labels are never input features.
Legacy v1 data is accepted only with explicit verified harness identity.
"""
import argparse
from collections import Counter, defaultdict
import gzip
import hashlib
import json
import re
from pathlib import Path
from catalogue_fixtures import repetition_family, FAMILY_CASES
from context_policy_placement import ARMS, planned_blocks, evaluate_placement
from campaign_plan import sha256
from harness_graph_evidence import verified_primary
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
            verified_primary(row, sha256)
            if row.get("case") in FAMILY_CASES:
                repetition = row.get("repetition")
                if type(repetition) is not int or repetition < 1:
                    raise ValueError("Invalid varied repetition")
                family = repetition_family(row["case"], repetition)
                if row.get("repetition_family") != family or row.get("repetition_fold") != family % 5:
                    raise ValueError("Invalid varied held-out family")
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

def evaluate_next_action(rows):
    totals = Counter()
    for fold in sorted({r["repetition_fold"] for r in rows}):
        train = [r for r in rows if r["repetition_fold"] != fold]
        test = [r for r in rows if r["repetition_fold"] == fold]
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

def enriched_forecast_features(f, manifest):
    """Eight *additional* prefix features; reject missing/invalid evidence.
    Prompt occupancy and catalogue share are dimensionless SDK estimates,
    not provider token usage. No outcome, later event, or source identity.
    """
    query, mission, terms, hit = (f.get(k) for k in
        ("query_terms", "mission_overlap", "mission_terms", "search_rank"))
    recent = f.get("recently_read")
    step, prompt, limit, catalogue = (manifest.get(k) for k in
        ("step", "estimated_prompt_tokens", "context_limit_tokens", "catalogue_tokens"))
    if not (all(type(v) is int for v in (query, mission, terms, hit, step, prompt, limit, catalogue))
            and type(recent) is bool and 1 <= query <= 64
            and f["overlap"] <= query and 0 <= mission <= min(4, terms)
            and 0 <= terms <= 64 and 0 <= hit <= 8
            and 0 <= step <= 1000000 and 1 <= catalogue <= prompt <= limit <= 1000000000
            and (hit == 0 or f["phase"] in {"after_search", "after_read_search"})
            and (not recent or f["phase"] in {"after_read", "after_read_search"})):
        return None
    return (query, mission, terms, hit, int(recent), min(step, 16),
            10 * prompt // limit, 10 * catalogue // prompt)


def catalogue_choices(rows, source_level=False, forecast=False, enriched=False, diagnostic=""):
    """Single identifiable navigation choice among rows actually shown.
    Multi-symbol reads, stale editions, unlinked actions and unshown handles
    are not single-choice labels. Alternatives are not relevance negatives.
    """
    for row in rows:
        if row.get("harness_fingerprint") is None or row.get("labels",{}).get("authority") is not True:
            continue
        manifests = {m["manifest"]:m for m in row["context_manifests"]}
        for stage in row["stages"]:
            events = stage.get("events",[])
            inferences = {e["action"]:e for e in events if e["kind"]=="jekInferenceStarted"}
            requests = {e["action"]:e for e in events if e["kind"]=="jekToolRequested"}
            completed = {e["action"] for e in events if e["kind"]=="jekToolCompleted"}
            for read in stage.get("verified_reads",[]):
                action = read.get("action")
                request = requests.get(action,{})
                if action is None or action not in completed or request.get("tool") != read.get("tool"):
                    continue
                inference = inferences.get(request.get("parent"),{})
                manifest = manifests.get(inference.get("manifest"),{})
                candidates = manifest.get("catalogue_rows",[])
                first,last = read.get("start_line"),read.get("end_line")
                if not (type(first) is int and type(last) is int and 0 < first <= last and read.get("revision") and read.get("ref")):
                    continue
                choices = []
                seen = set()
                eligible = True
                for r in candidates:
                    start,end = r.get("start_line"),r.get("end_line")
                    identity = (r.get("ref"),r.get("revision")) if source_level else (r.get("ref"),r.get("revision"),start,end,r.get("kind"))
                    if not r.get("ref") or not r.get("revision") or not r.get("handle") or not (
                            type(start) is int and type(end) is int and 0 < start <= end):
                        if diagnostic:
                            eligible = False
                            break
                        continue
                    if identity in seen:
                        continue
                    seen.add(identity)
                    same = r["revision"] == read["revision"] and (
                        r["ref"] == read["ref"] or (read.get("tool")=="scopeReadFile" and
                        read.get("path") is not None and r.get("path")==read["path"]))
                    if read.get("handle") is not None:
                        same = same and r["handle"] == read["handle"]
                    selected = same and (source_level or max(first,start) <= min(last,end))
                    if diagnostic == "declaration":
                        # Conditional question: GIVEN the exact chosen file edition,
                        # which displayed declaration did the verified read select?
                        # The file selection is not itself predicted by this metric.
                        if (r.get("kind") != "code" or r.get("ref") != read["ref"] or
                                r.get("revision") != read["revision"] or
                                (read.get("handle") is not None and r.get("handle") != read["handle"])):
                            continue
                    key = (*profile(row),"catalogue_source" if source_level else "catalogue_row",row["placement"],stage["stage"],
                           min(manifest.get("step") or 0,3),min(len(choices),12),r.get("kind"),
                           0 if source_level else min(end-start+1,16))
                    if forecast:
                        f = r.get("forecast_features")
                        # Never silently remove an unknown candidate, or use labels
                        # created after a prior policy changed the displayed order.
                        if (not isinstance(f,dict) or f.get("mode") != "stable" or
                                f.get("kind") != r.get("kind") or f.get("kind") not in {"code","document"} or
                                f.get("phase") not in {"initial","after_search","after_read","after_read_search"} or
                                type(f.get("overlap")) is not int or not 0<=f["overlap"]<=4 or
                                type(f.get("baseline_rank")) is not int or not 1<=f["baseline_rank"]<=8192):
                            eligible = False
                            break
                        key = (*profile(row),row["placement"],f["kind"],f["phase"],
                               f["overlap"],min(12,f["baseline_rank"]-1))
                        if enriched:
                            extra = enriched_forecast_features(f, manifest)
                            if extra is None:
                                eligible = False
                                break
                            key = (*key, *extra)
                    if diagnostic:
                        f = r.get("forecast_features")
                        # Stable displayed sets only; never use a learned or
                        # reordered set as an unbiased baseline, or impute fields.
                        if (not isinstance(f,dict) or f.get("mode") != "stable" or
                                f.get("kind") != r.get("kind") or f.get("phase") not in
                                {"initial","after_search","after_read","after_read_search"}):
                            eligible = False
                            break
                        query, mission_terms = f.get("query_terms"), f.get("mission_terms")
                        if not (type(query) is int and 1 <= query <= 64 and
                                type(mission_terms) is int and 0 <= mission_terms <= 64):
                            eligible = False
                            break
                        def valid(v, ceiling):
                            return type(v) is int and 0 <= v <= ceiling
                        if diagnostic == "inventory":
                            prefix, mission, hit, inv, inv_mission = (f.get(k) for k in
                                ("overlap","mission_overlap","search_rank","inventory_overlap","inventory_mission_overlap"))
                            fully = f.get("fully_read")
                            if not (valid(prefix,min(4,query)) and valid(mission,min(4,mission_terms)) and
                                    valid(inv,min(4,query)) and valid(inv_mission,min(4,mission_terms)) and
                                    valid(hit,8) and type(fully) is bool):
                                eligible = False
                                break
                            base = mission if mission_terms else prefix
                            extended = max(base,inv_mission if mission_terms else inv)
                            adjustment = (21-hit if hit else 0)-4*int(fully)
                            key = (4*base+adjustment,4*extended+adjustment)
                        elif diagnostic == "declaration":
                            d = r.get("declaration_features")
                            if not isinstance(d,dict):
                                eligible = False
                                break
                            rank,overlap,mission = (d.get(k) for k in ("baseline_rank","overlap","mission_overlap"))
                            covered = r.get("range_read")
                            if not (type(rank) is int and 1 <= rank <= 8192 and
                                    valid(overlap,min(4,query)) and valid(mission,min(4,mission_terms)) and
                                    type(covered) is bool):
                                eligible = False
                                break
                            relevance = mission if mission_terms else overlap
                            key = (rank,4*relevance-2*int(covered))
                    choices.append((key,selected))
                if eligible and len(choices)>1 and sum(selected for _,selected in choices)==1:
                    yield choices

def catalogue_source_choices(rows):
    # A file read can be attributable to a shown file even if it reads outside
    # a displayed declaration range. Never mislabel that as a symbol choice.
    return catalogue_choices(rows,source_level=True)

def forecast_choices(rows, enriched=False):
    return catalogue_choices(rows,source_level=True,forecast=True,enriched=enriched)

def evaluate_inventory_choices(rows):
    """Paired observational ranking on the same shown and verified source set."""
    report = Counter(observed_choices=0,prefix_top1_correct=0,
                     inventory_top1_correct=0,stable_top1_correct=0,disagreements=0)
    for choices in catalogue_choices(rows,source_level=True,diagnostic="inventory"):
        first = max(range(len(choices)),key=lambda i: choices[i][0][0])
        second = max(range(len(choices)),key=lambda i: choices[i][0][1])
        report["observed_choices"] += 1
        report["prefix_top1_correct"] += choices[first][1]
        report["inventory_top1_correct"] += choices[second][1]
        report["stable_top1_correct"] += choices[0][1]
        report["disagreements"] += first != second
    return dict(report)

def evaluate_declaration_choices(rows):
    """Conditional, same-edition symbol choices; no ambiguous multi-row labels."""
    report = Counter(observed_choices=0,stable_top1_correct=0,relevance_top1_correct=0)
    for choices in catalogue_choices(rows,diagnostic="declaration"):
        report["observed_choices"] += 1
        report["stable_top1_correct"] += min(choices,key=lambda c:c[0][0])[1]
        report["relevance_top1_correct"] += max(choices,key=lambda c:c[0][1])[1]
    return dict(report)

def forecast_gate(report):
    n=report.get("predicted_choices",0)
    return (n>=10 and n*5>=report.get("observed_choices",0)*4 and
            report.get("folds_with_predictions",0)>=3 and
            report.get("learned_top1_correct",0)>report.get("lexical_top1_correct",0) and
            report.get("learned_top1_correct",0)>report.get("stable_top1_correct",0))

def forecast_profiles(rows):
    """Export exact profile-scoped, bounded source ranking rules (shadow only).
    Labels describe observed selection among shown candidates, not usefulness.
    """
    groups = defaultdict(list)
    for key,counts in fit_references(rows,forecast_choices).items():
        if sum(counts.values()) < 5: continue
        profile_key,kind,phase,overlap,bucket=key[:-4],*key[-4:]
        groups[profile_key].append({"kind":kind,"phase":phase,"overlap":overlap,
            "rank_bucket":bucket,"observations":sum(counts.values()),
            "probability_bp":round(10000*(counts[True]+1)/(sum(counts.values())+2))})
    qualifications=evaluate_forecast(rows, by_profile=True)
    rows_out=[]
    for p,rules in sorted(groups.items(),key=lambda x:str(x[0])):
        identity=hashlib.sha256(json.dumps(p,separators=(",",":"),ensure_ascii=True).encode()).hexdigest()
        qualification=qualifications.get(p,{})
        rows_out.append({"schema":"nimagent.catalogue-forecast/1","profile_id":identity,
            "qualification":qualification,"eligible_for_review":forecast_gate(qualification),
            "profile":list(p),"model":p[1],"rules":sorted(rules,key=lambda r:(r["kind"],r["phase"],r["overlap"],r["rank_bucket"]))})
    return rows_out

def evaluate_forecast(rows, by_profile=False):
    """Whole-repetition held-out comparisons on identical choice sets.
    Learned ranking abstains unless ALL candidates have at least five training
    observations. Lexical baseline uses only the same prefix features.
    """
    reports=defaultdict(Counter)
    folds=defaultdict(set)
    for fold in sorted({r["repetition_fold"] for r in rows}):
        counts=fit_references([r for r in rows if r["repetition_fold"] != fold],forecast_choices)
        for choices in forecast_choices(r for r in rows if r["repetition_fold"]==fold):
            key=choices[0][0][:-4] if by_profile else ()
            report=reports[key]
            report["observed_choices"]+=1
            if any(sum(counts.get(k,{}).values())<5 for k,_ in choices):
                report["abstained"]+=1
                continue
            def score(choice):
                c=counts[choice[0]]
                return round(10000*(c[True]+1)/(sum(c.values())+2))
            folds[key].add(fold)
            report["predicted_choices"]+=1
            report["learned_top1_correct"]+=max(choices,key=score)[1]
            report["lexical_top1_correct"]+=max(choices,key=lambda c:c[0][-2])[1]
            report["stable_top1_correct"]+=choices[0][1]
    for key,report in reports.items():
        report["folds_with_predictions"]=len(folds[key])
    return {k:dict(v) for k,v in reports.items()} if by_profile else dict(reports[()])

def machine_transitions(rows):
    counts = defaultdict(Counter)
    for row in rows:
        if row.get("harness_fingerprint") is None: continue
        for stage in row["stages"]:
            machine = stage.get("machine")
            if not machine or not machine.get("complete"): continue
            for transition in machine["transitions"]:
                # Pre-event state is a feature; destination/event are outcomes.
                key = (*profile(row),row["placement"],stage["stage"],
                       machine["definition_sha256"],transition["from"])
                counts[key][transition["transition"]] += 1
    return counts

def fit_references(rows, choices_fn=reference_choices):
    counts = defaultdict(Counter)
    for choices in choices_fn(rows):
        for key,selected in choices:
            counts[key][selected] += 1
    return counts

def evaluate_references(rows, choices_fn=reference_choices):
    report = Counter()
    for fold in sorted({r["repetition_fold"] for r in rows}):
        counts = fit_references([r for r in rows if r["repetition_fold"] != fold], choices_fn)
        for choices in choices_fn(r for r in rows if r["repetition_fold"] == fold):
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

def train(rows, comparison=None):
    labels = ("strict_exact", "recoverable_exact")
    blocks = planned_blocks(rows, comparison) if comparison is not None else None
    placement = {label: evaluate_placement(blocks, label) for label in labels} if blocks is not None else {}
    configs = placement.get("recoverable_exact", {}).get("profiles", [])
    next_action = evaluate_next_action(rows)
    refs = sum(len(m.get("references",[])) for row in rows for m in row["context_manifests"])
    reference_counts = fit_references(rows)
    catalogue_counts = fit_references(rows,catalogue_choices)
    catalogue_sources = fit_references(rows,catalogue_source_choices)
    machine_counts = machine_transitions(rows)
    next_counts = fit_transitions(rows)
    return {"schema":"nimagent.context-shadow-policy/2","trials":len(rows),
            "architectures":sorted({r["architecture"] for r in rows}),
            "placement_training":"paired_report" if blocks is not None else "comparison_required",
            "placement_plan_sha256":comparison["plan_sha256"] if blocks is not None else None,
            "evaluation":{label:{**next_action, **placement.get(label, {})} for label in labels},
            "reference_observations":refs,
            "reference_training":"trained_shadow" if reference_counts else "not_identifiable",
            "reference_evaluation":evaluate_references(rows),
            "reference_policy":[{"features":list(key),"observations":sum(c.values()),
                                 "probability_bp":round(10000*(c[True]+1)/(sum(c.values())+2))}
                                for key,c in sorted(reference_counts.items(),key=lambda x:str(x[0])) if sum(c.values())>=5],
            "catalogue_row_training":"trained_shadow" if catalogue_counts else "not_identifiable",
            "catalogue_row_evaluation":evaluate_references(rows,catalogue_choices),
            "catalogue_row_policy":[{"features":list(key),"observations":sum(c.values()),
                "probability_bp":round(10000*(c[True]+1)/(sum(c.values())+2))}
                for key,c in sorted(catalogue_counts.items(),key=lambda x:str(x[0])) if sum(c.values())>=5],
            "catalogue_source_evaluation":evaluate_references(rows,catalogue_source_choices),
            "catalogue_source_policy":[{"features":list(key),"observations":sum(c.values()),
                "probability_bp":round(10000*(c[True]+1)/(sum(c.values())+2))}
                for key,c in sorted(catalogue_sources.items(),key=lambda x:str(x[0])) if sum(c.values())>=5],
            "catalogue_forecast_evaluation":evaluate_forecast(rows),
            "catalogue_inventory_evaluation":evaluate_inventory_choices(rows),
            "catalogue_declaration_evaluation":evaluate_declaration_choices(rows),
            "catalogue_forecast_profiles":forecast_profiles(rows),
            "machine_observation_policy":[{"features":list(key),"counts":dict(c)}
                for key,c in sorted(machine_counts.items(),key=lambda x:str(x[0])) if sum(c.values())>=5],
            "next_action_policy":[{"features":list(key),"observations":sum(c.values()),"counts":dict(c)}
                                  for key,c in sorted(next_counts.items(),key=lambda x:str(x[0])) if sum(c.values())>=5],
            "policy":configs,"deployment":"shadow_only"}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("observations",type=Path)
    parser.add_argument("--comparison",type=Path,help="Depth-2 comparison from the same verified evidence manifest; required for paired placement/ranking evaluation")
    parser.add_argument("--legacy-harness-sha")
    parser.add_argument("--legacy-architecture")
    parser.add_argument("--forecast-profile",help="Emit one explicitly selected exact profile, not a deployed policy")
    args = parser.parse_args()
    rows=list(read_rows(args.observations,args.legacy_harness_sha,args.legacy_architecture))
    if args.forecast_profile:
        matched=[p for p in forecast_profiles(rows) if p["profile_id"]==args.forecast_profile]
        if len(matched)!=1 or not matched[0]["eligible_for_review"]:
            parser.error("Unknown or unqualified exact forecast profile")
        result=matched[0]
    else:
        comparison = json.loads(args.comparison.read_text()) if args.comparison else None
        try:
            result=train(rows, comparison)
        except ValueError as exc:
            parser.error(str(exc))
    print(json.dumps(result,indent=2,sort_keys=True))

if __name__ == "__main__":
    main()

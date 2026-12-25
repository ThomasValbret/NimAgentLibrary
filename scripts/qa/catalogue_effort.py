"""Matched offline comparison of the two declared effort policies."""
from collections import Counter, defaultdict

IDENTITY = ("model", "case_id", "architecture", "editor_mode", "placement", "catalogue_ranking")
MODES = ("standard", "budget_aware")
RESOLVED = {"passed", "failed"}


def compare_effort(cells):
    """Only matched scheduled cells; unknown outcomes and usage stay unknown."""
    pairs = defaultdict(dict)
    for cell in cells:
        mode = cell.get("effort_mode")
        if mode not in MODES:
            raise ValueError("Invalid effort mode")
        key = tuple(cell[k] for k in IDENTITY) + (cell["repetition"],)
        if mode in pairs[key]:
            raise ValueError("Duplicate effort cell")
        pairs[key][mode] = cell

    def summarize(items):
        n = Counter(planned_pairs=len(items), resolved_pairs=0, usage_pairs=0)
        outcomes = {label: Counter() for label in ("strict", "hidden", "verified")}
        usage = {k: [] for k in ("physical_posts", "accounted_usd_micros", "elapsed_ms")}
        for pair in items:
            if set(pair) != set(MODES):
                raise ValueError("Incomplete scheduled effort pair")
            a,b = (pair[m] for m in MODES)
            resolved = all(x["status"] in RESOLVED for x in (a,b))
            n["resolved_pairs"] += resolved
            def values(cell):
                q = cell.get("question_diagnostics",{}).get("initial",{})
                return cell.get("quality_pass"),q.get("repair_hidden_pass"),q.get("repair_agent_verified_final")
            for label,x,y in zip(outcomes,values(a),values(b)):
                label_out = ("unobserved" if not resolved or type(x) is not bool or type(y) is not bool
                             else "both_pass" if x and y else "standard_only" if x
                             else "effort_only" if y else "neither_pass")
                outcomes[label][label_out] += 1
            if resolved and all(x.get("usage_complete") is True for x in (a,b)):
                n["usage_pairs"] += 1
                for k, samples in usage.items():
                    if all(type(x.get(k)) is int and x[k] >= 0 for x in (a,b)):
                        samples.append(b[k]-a[k])
        return {**n, "outcomes": {k:dict(v) for k,v in outcomes.items()},
                "effort_minus_standard": {k:{"n":len(v),"sum":sum(v) if v else None} for k,v in usage.items()}}

    groups,models = defaultdict(list),defaultdict(list)
    for key,pair in pairs.items():
        groups[key[:-1]].append(pair)
        models[key[0]].append(pair)
    return {"schema":"nimagent.catalogue-effort-comparison/1","deployment":"shadow_only",
            "total":summarize(list(pairs.values())),
            "by_model":[{"model":k,**summarize(v)} for k,v in sorted(models.items())],
            "by_configuration":[{**dict(zip(IDENTITY,k)),**summarize(v)} for k,v in sorted(groups.items())]}

"""Matched offline comparison of declared effort policies; preserve the legacy pair schema."""
from collections import Counter, defaultdict

IDENTITY = ("model", "case_id", "architecture", "editor_mode", "placement", "catalogue_ranking")
LEGACY_MODES = ("standard", "budget_aware")
MODES = ("standard", "budget_hints", "read_guidance", "reserve_report", "guarded_report", "budget_aware")
FOCUSED_MODES = ("standard", "budget_hints")
COMPONENTS = {
    "standard": (),
    "budget_hints": ("ecBudgetHints",),
    "read_guidance": ("ecBudgetHints","ecReadHints"),
    "reserve_report": ("ecBudgetHints","ecReadHints","ecReserveReport"),
    "guarded_report": ("ecBudgetHints","ecReadHints","ecReserveReport","ecAuthorityStop"),
    "budget_aware": ("ecBudgetHints","ecReadHints","ecReserveReport","ecAuthorityStop","ecStagnationReport"),
}
RESOLVED = {"passed", "failed"}


def compare_effort(cells, modes=None):
    """Only matched scheduled cells; unknown outcomes and usage stay unknown."""
    modes = tuple(modes) if modes is not None else tuple(m for m in MODES if any(c.get("effort_mode")==m for c in cells))
    if len(modes) != len(set(modes)) or set(modes) not in (set(LEGACY_MODES),set(MODES),set(FOCUSED_MODES)):
        raise ValueError("Invalid effort panel")
    legacy = set(modes) == set(LEGACY_MODES)
    pairs = defaultdict(dict)
    for cell in cells:
        mode = cell.get("effort_mode")
        if mode not in modes:
            raise ValueError("Invalid effort mode")
        key = tuple(cell[k] for k in IDENTITY) + (cell["repetition"],)
        if mode in pairs[key]:
            raise ValueError("Duplicate effort cell")
        pairs[key][mode] = cell

    if any(set(pair)!=set(modes) for pair in pairs.values()):
        raise ValueError("Incomplete scheduled effort panel")

    def summarize(items, reference, candidate):
        n = Counter(planned_pairs=len(items), resolved_pairs=0, usage_pairs=0)
        outcomes = {label: Counter() for label in ("strict", "hidden", "verified")}
        usage = {k: [] for k in ("physical_posts", "accounted_usd_micros", "elapsed_ms")}
        for pair in items:
            a,b = pair[reference],pair[candidate]
            resolved = all(x["status"] in RESOLVED for x in (a,b))
            n["resolved_pairs"] += resolved
            def values(cell):
                q = cell.get("question_diagnostics",{}).get("initial",{})
                return cell.get("quality_pass"),q.get("repair_hidden_pass"),q.get("repair_agent_verified_final")
            for label,x,y in zip(outcomes,values(a),values(b)):
                label_out = ("unobserved" if not resolved or type(x) is not bool or type(y) is not bool
                             else "both_pass" if x and y else ("standard_only" if legacy else "reference_only") if x
                             else ("effort_only" if legacy else "candidate_only") if y else "neither_pass")
                outcomes[label][label_out] += 1
            if resolved and all(x.get("usage_complete") is True for x in (a,b)):
                n["usage_pairs"] += 1
                for k, samples in usage.items():
                    if all(type(x.get(k)) is int and x[k] >= 0 for x in (a,b)):
                        samples.append(b[k]-a[k])
        return {**n, "outcomes": {k:dict(v) for k,v in outcomes.items()},
                ("effort_minus_standard" if legacy else "candidate_minus_reference"):
                    {k:{"n":len(v),"sum":sum(v) if v else None} for k,v in usage.items()}}

    groups,models = defaultdict(list),defaultdict(list)
    for key,pair in pairs.items():
        groups[key[:-1]].append(pair)
        models[key[0]].append(pair)
    def contrast(reference,candidate):
        return {"total":summarize(list(pairs.values()),reference,candidate),
                "by_model":[{"model":k,**summarize(v,reference,candidate)} for k,v in sorted(models.items())],
                "by_configuration":[{**dict(zip(IDENTITY,k)),**summarize(v,reference,candidate)}
                    for k,v in sorted(groups.items())]}
    if legacy:
        return {"schema":"nimagent.catalogue-effort-comparison/1","deployment":"shadow_only",
                **contrast(*LEGACY_MODES)}
    # Adjacent comparisons isolate each cumulative component; retain baseline
    # comparisons for the complete effect, without treating modes as repeats.
    ordered = [mode for mode in MODES if mode in modes]
    contrasts = [(ordered[0], candidate) for candidate in ordered[1:]]
    contrasts.extend(zip(ordered[1:-1],ordered[2:]))
    return {"schema":"nimagent.catalogue-effort-comparison/2","deployment":"shadow_only",
            "modes":ordered,"components":{mode: COMPONENTS[mode] for mode in ordered},"planned_blocks":len(pairs),
            "contrasts":[{"reference_mode":a,"candidate_mode":b,**contrast(a,b)} for a,b in contrasts]}

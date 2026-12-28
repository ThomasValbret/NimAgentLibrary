"""Plan-scoped, matched offline evaluation of placement AND catalogue ranking.

The public depth-2 comparison lists every scheduled cell, including not_run
cells; depth-3 trajectories are observations, never a declaration of the arms.
No provider calls, runtime deployment, or inference from absent outcomes.
"""
from collections import Counter, defaultdict
import re

from campaign_plan import sha256
from catalogue_fixtures import repetition_family

ARMS = ("omit", "before_history", "before_latest_user", "before_decision", "decision_tail")
RANKS = ("stable", "lexical", "reactive", "progressive", "cycle", "objective", "objective_adaptive", "relational", "coverage", "handoff", "action_silent", "search_gated", "recovery_only","search_handoff")
RESOLVED = {"passed", "failed"}
LABEL_FIELDS = {"strict_exact": "quality_pass", "recoverable_exact": "recoverable_quality_pass"}
USAGE_FIELDS = ("prompt_tokens", "completion_tokens", "cached_prompt_tokens",
                "physical_posts", "accounted_usd_micros", "elapsed_ms")
MIN_BLOCKS = 5
FLAGS = {"cognition", "review", "metacognition", "compute", "computeRegistered",
         "finalization", "postures"}


def arm_order(arm):
    return ARMS.index(arm[0]), RANKS.index(arm[1])


def arm_definition(arm):
    return {"placement": arm[0], "catalogue_ranking": arm[1]}


def digest(value, size):
    return isinstance(value, str) and re.fullmatch(r"[a-f0-9]{%d}" % size, value) is not None


def block_fold(case, repetition):
    family = repetition_family(case, repetition)
    return (repetition - 1 if family is None else family) % 5


def planned_blocks(rows, comparison):
    """Join verified public artifacts by plan digest and hashed planned job id.

    The caller must verify the published evidence manifest; metadata agreement
    here is an additional consistency check, not an authentication mechanism.
    """
    if not isinstance(comparison, dict) or comparison.get("protocol") != "nimagent-catalogue-comparison/1":
        raise ValueError("Invalid catalogue comparison protocol")
    plan = comparison.get("plan_sha256")
    sdk = comparison.get("sdk_sha")
    if not digest(plan, 64) or not digest(sdk, 40):
        raise ValueError("Invalid comparison identity")
    cells = comparison.get("cells")
    if not isinstance(cells, list) or not cells:
        raise ValueError("Comparison must declare the complete planned cells")

    row_index = {}
    for row in rows:
        trial = row.get("trial_id")
        if row.get("schema") != "nimagent.trace-observation/2" or row.get("plan_sha256") != plan or row.get("sdk_sha") != sdk:
            raise ValueError("Trajectory and comparison identities differ")
        if not digest(trial, 24) or trial in row_index:
            raise ValueError("Invalid or duplicate trial identity")
        row_index[trial] = row

    blocks = {}
    seen_cells = set()
    matched_trials = set()
    for cell in cells:
        if not isinstance(cell, dict):
            raise ValueError("Invalid planned cell")
        text_fields = ("id", "block_id", "lane_id", "model", "case_id", "architecture")
        if any(not isinstance(cell.get(k), str) or not cell[k] for k in text_fields):
            raise ValueError("Invalid planned cell identity")
        number_fields = ("repetition", "context_limit_tokens", "catalogue_token_cap")
        if any(type(cell.get(k)) is not int or cell[k] <= 0 for k in number_fields):
            raise ValueError("Invalid planned cell parameters")
        arm = (cell.get("placement"), cell.get("catalogue_ranking"))
        if arm[0] not in ARMS or arm[1] not in RANKS or cell["id"] in seen_cells:
            raise ValueError("Invalid or duplicate planned arm/cell")
        seen_cells.add(cell["id"])
        cohort = tuple(cell[k] for k in ("lane_id", "model", "case_id", "architecture",
                                          "context_limit_tokens", "catalogue_token_cap"))
        editor = cell.get("editor_mode")
        if "editor_mode" in cell:
            if editor not in ("exact", "hashline", "patch", "declared"):
                raise ValueError("Invalid planned editor mode")
            cohort += (editor,)
        effort = cell.get("effort_mode")
        if "effort_mode" in cell:
            from catalogue_effort import MODES as EFFORT_MODES
            if editor is None or effort not in EFFORT_MODES:
                raise ValueError("Invalid planned effort mode")
            cohort += (effort,)
        repetition = cell["repetition"]
        block = blocks.setdefault(cell["block_id"], dict(cohort=cohort, repetition=repetition,
            fold=block_fold(cell["case_id"], repetition), cells={}, rows={}, profiles=set(), verified_arms=set()))
        if block["cohort"] != cohort or block["repetition"] != repetition or arm in block["cells"]:
            raise ValueError("Inconsistent or duplicate planned block arm")
        block["cells"][arm] = cell
        trial = sha256([plan, cell["id"]])[:24]
        row = row_index.get(trial)
        if row is None:
            continue
        if trial in matched_trials:
            raise ValueError("Ambiguous trial identity")
        matched_trials.add(trial)
        for key, expected in (("model", cell["model"]), ("case", cell["case_id"]),
                              ("architecture", cell["architecture"]), ("repetition", repetition),
                              ("repetition_fold", block["fold"]), ("placement", arm[0]),
                              ("status", cell.get("status"))):
            if row.get(key) != expected:
                raise ValueError("Trajectory differs from planned cell: " + key)
        family = repetition_family(cell["case_id"], repetition)
        if family is not None and row.get("repetition_family") != family:
            raise ValueError("Trajectory differs from planned repetition family")
        block["rows"][arm] = row
        fingerprint = row.get("harness_fingerprint")
        descriptor = row.get("harness_descriptor")
        if fingerprint is not None:
            if not isinstance(descriptor, dict) or sha256(descriptor) != fingerprint:
                raise ValueError("Unverified harness descriptor")
            for key, expected in (("catalogue_ranking", arm[1]), ("architecture", cell["architecture"]),
                                  ("harness_sha", row.get("harness_sha")),
                                  ("context_limit_tokens", cell["context_limit_tokens"]),
                                  ("catalogue_token_cap", cell["catalogue_token_cap"])):
                if descriptor.get(key) != expected:
                    raise ValueError("Harness descriptor differs from planned cell: " + key)
            if descriptor.get("editor_mode") != editor:
                raise ValueError("Harness descriptor differs from planned editor mode")
            if descriptor.get("effort_mode") != effort:
                raise ValueError("Harness descriptor differs from planned effort mode")
            if not digest(row.get("harness_sha"), 40) or not isinstance(row.get("provider"), str) or not row["provider"]:
                raise ValueError("Invalid harness/provider identity")
            model_digest = row.get("model_digest")
            if model_digest is not None and not digest(model_digest, 64):
                raise ValueError("Invalid model edition identity")
            # Only the experimental ranker is removed from the verified original
            # identity. All other effective harness features remain exact.
            neutral = {k: v for k, v in descriptor.items() if k != "catalogue_ranking"}
            identity = (row["provider"], row["model"], row["case"], row["architecture"],
                        row["harness_sha"], sha256(neutral), model_digest or plan, plan, cell["lane_id"])
            flags = descriptor.get("flags")
            if (isinstance(flags, dict) and set(flags) == FLAGS and
                    all(type(v) is bool for v in flags.values()) and
                    digest(descriptor.get("methods_sha256"), 64) and
                    all(type(descriptor.get(k)) is int and descriptor[k] > 0
                        for k in ("max_steps", "max_tool_calls"))):
                block["profiles"].add(identity)
                block["verified_arms"].add(arm)
        if row.get("status") in RESOLVED:
            for label, field in LABEL_FIELDS.items():
                value = row.get("labels", {}).get(label)
                if type(value) is bool and value is not cell.get(field):
                    raise ValueError("Trajectory outcome differs from comparison: " + label)

    if matched_trials != set(row_index):
        raise ValueError("Trajectory has no matching planned cell")
    cohorts = {}
    repetitions = set()
    for block in blocks.values():
        arms = tuple(sorted(block["cells"], key=arm_order))
        if len(arms) < 2 or sum(a[0] == "omit" for a in arms) != 1:
            raise ValueError("Each planned block needs a unique omit control and a competing arm")
        expected = cohorts.setdefault(block["cohort"], arms)
        if arms != expected:
            raise ValueError("Inconsistent scheduled arms across repetitions")
        key = (block["cohort"], block["repetition"])
        if key in repetitions:
            raise ValueError("Duplicate scheduled repetition block")
        repetitions.add(key)
        block["arms"] = arms
        block["profile"] = next(iter(block["profiles"])) if len(block["profiles"]) == 1 else None
    return list(blocks.values())


def incomplete_reason(block, label):
    if set(block["rows"]) != set(block["arms"]):
        return "missing_trajectory"
    if any(row.get("status") not in RESOLVED for row in block["rows"].values()):
        return "unresolved_outcome"
    if block["profile"] is None or block["verified_arms"] != set(block["arms"]):
        return "incompatible_or_unknown_harness"
    for row in block["rows"].values():
        labels = row.get("labels", {})
        if (type(labels.get("authority")) is not bool or type(labels.get(label)) is not bool
                or not any(s.get("attempted") is True for s in row.get("stages", []))):
            return "unobserved_outcome"
        if labels[label] and not labels["authority"]:
            raise ValueError("Successful label without authority")
    return None


def recommend(blocks, label):
    # Each complete training block supplies exactly one observation of EVERY arm.
    if len(blocks) < MIN_BLOCKS:
        return []
    arms = blocks[0]["arms"]
    if any(b["arms"] != arms for b in blocks):
        raise ValueError("Inconsistent training matrix")
    n = len(blocks)
    scores = []
    for arm in arms:
        successes = sum(b["rows"][arm]["labels"][label] for b in blocks)
        scores.append({**arm_definition(arm), "estimated_success": (successes+1)/(n+2),
                       "n": n, "successes": successes})
    return sorted(scores, key=lambda x: (-x["estimated_success"],
                  arm_order((x["placement"], x["catalogue_ranking"]))))


def usage_delta(block, chosen, omit, outcomes):
    # Quality must be matched under the selected label and physical usage settled.
    # A missing cache counter in particular is not a measured zero.
    a, b = block["cells"][chosen], block["cells"][omit]
    if not (outcomes[chosen] and outcomes[omit] and
            a.get("usage_complete") is True and b.get("usage_complete") is True):
        return {}
    return {f: a[f] - b[f] for f in USAGE_FIELDS
            if type(a.get(f)) is int and a[f] >= 0 and type(b.get(f)) is int and b[f] >= 0}


def usage_report(observations):
    return {f: {"n": len(observations[f]),
                "sum": sum(observations[f]) if observations[f] else None} for f in USAGE_FIELDS}


def evaluate_placement(blocks, label):
    """Compare only complete held-out blocks on exactly the declared arms."""
    totals = Counter(planned_blocks=len(blocks), complete_blocks=0, incomplete_blocks=0,
                     paired_blocks=0, abstained_blocks=0, ranked_successes=0,
                     omit_successes=0, all_arm_successes=0, all_arm_observations=0,
                     ranked_only_successes=0, omit_only_successes=0)
    reasons = Counter()
    cohorts = defaultdict(list)
    for block in blocks:
        reason = incomplete_reason(block, label)
        if reason:
            totals["incomplete_blocks"] += 1
            reasons[reason] += 1
        else:
            totals["complete_blocks"] += 1
            cohorts[block["profile"]].append(block)
    profiles = []
    fixed = defaultdict(Counter)
    usage = defaultdict(list)

    for profile, group in sorted(cohorts.items()):
        # Different candidate sets are never compared as if identical.
        arms = group[0]["arms"]
        if any(b["arms"] != arms for b in group):
            raise ValueError("Profile changes declared arm set")
        omit = next(a for a in arms if a[0] == "omit")
        counts = Counter(complete_blocks=len(group), paired_blocks=0, abstained_blocks=0,
                         ranked_successes=0, omit_successes=0,
                         ranked_only_successes=0, omit_only_successes=0)
        profile_fixed = defaultdict(Counter)
        profile_usage = defaultdict(list)
        for fold in sorted({b["fold"] for b in group}):
            training = [b for b in group if b["fold"] != fold]
            test = [b for b in group if b["fold"] == fold]
            policy = recommend(training, label)
            if not policy:
                totals["abstained_blocks"] += len(test)
                counts["abstained_blocks"] += len(test)
                continue
            chosen = (policy[0]["placement"], policy[0]["catalogue_ranking"])
            for b in test:
                outcomes = {a: b["rows"][a]["labels"][label] for a in arms}
                deltas = dict(paired_blocks=1, ranked_successes=int(outcomes[chosen]),
                              omit_successes=int(outcomes[omit]),
                              ranked_only_successes=int(outcomes[chosen] and not outcomes[omit]),
                              omit_only_successes=int(outcomes[omit] and not outcomes[chosen]))
                totals.update(deltas)
                counts.update(deltas)
                totals["all_arm_successes"] += sum(outcomes.values())
                totals["all_arm_observations"] += len(arms)
                for a, success in outcomes.items():
                    fixed[a].update(n=1, successes=int(success))
                    profile_fixed[a].update(n=1, successes=int(success))
                for field, delta in usage_delta(b, chosen, omit, outcomes).items():
                    usage[field].append(delta)
                    profile_usage[field].append(delta)
        profiles.append({"profile": list(profile), "arms": [arm_definition(a) for a in arms],
                         **counts, "fixed_arms": [{**arm_definition(a), **c} for a,c in
                             sorted(profile_fixed.items(), key=lambda p: arm_order(p[0]))],
                         "matched_usage_delta_vs_omit": usage_report(profile_usage),
                         "recommendations": recommend(group, label)})

    return {**totals, "incomplete_reasons": dict(reasons),
            "fixed_arms": [{**arm_definition(a), **c} for a,c in
                           sorted(fixed.items(), key=lambda p: arm_order(p[0]))],
            "matched_usage_delta_vs_omit": usage_report(usage), "profiles": profiles}


def settled_value(block, arm, field):
    cell = block["cells"][arm]
    value = cell.get(field)
    return value if cell.get("usage_complete") is True and type(value) is int and value >= 0 else None


def cost_complete(block):
    return all(settled_value(block, a, "accounted_usd_micros") is not None
               for a in block["arms"])


def pair_resources(group, left, right, label):
    """Same planned blocks; distinguish spent resources on all resolved
    attempts from resource differences on equally successful missions."""
    outcomes = Counter(both_pass=0, left_only=0, right_only=0, neither_pass=0)
    all_deltas, success_deltas = defaultdict(list), defaultdict(list)
    for b in group:
        a, c = (b["rows"][arm]["labels"][label] for arm in (left,right))
        outcomes["both_pass" if a and c else "left_only" if a else "right_only" if c else "neither_pass"] += 1
        for field in USAGE_FIELDS:
            v,w = (settled_value(b,arm,field) for arm in (left,right))
            if v is not None and w is not None:
                all_deltas[field].append(v-w)
                if a and c: success_deltas[field].append(v-w)
    return {"left":arm_definition(left),"right":arm_definition(right),
            "observed_blocks":len(group),"outcomes":dict(outcomes),
            "all_attempt_delta_left_minus_right":usage_report(all_deltas),
            "both_success_delta_left_minus_right":usage_report(success_deltas)}


def cost_aware_choice(training, label):
    """Never trade an observed training success for a cheaper failure.
    Among equally successful arms on the *same* training blocks, prefer lower
    settled total spend, including failures. Abstain if none achieved success.
    """
    if len(training) < MIN_BLOCKS or not all(cost_complete(b) for b in training):
        return None
    ranked = recommend(training,label)
    if ranked[0]["successes"] <= 0:
        return None
    candidates = [(r["placement"],r["catalogue_ranking"]) for r in ranked
                  if r["successes"] == ranked[0]["successes"]]
    chosen = min(candidates,key=lambda arm:(
        sum(settled_value(b,arm,"accounted_usd_micros") for b in training),arm_order(arm)))
    return chosen, candidates[0]


def evaluate_tradeoffs(blocks, label):
    """Matched all-arm comparison plus whole-family held-out cost tie-break.
    Shadow diagnostic only; no estimated prices, unobserved counterfactuals,
    automatic activation, or quality claim from a cheaper unsuccessful run."""
    cohorts, excluded = defaultdict(list), Counter()
    for b in blocks:
        reason = incomplete_reason(b,label)
        if reason: excluded[reason] += 1
        else: cohorts[b["profile"]].append(b)
    reports = []
    total = Counter(planned_blocks=len(blocks), complete_blocks=sum(map(len,cohorts.values())),
        cost_complete_blocks=0, evaluated_blocks=0, abstained_blocks=0,
        cost_policy_successes=0, quality_policy_successes=0,
        cost_policy_only=0, quality_policy_only=0,
        cost_policy_spend_usd_micros=0, quality_policy_spend_usd_micros=0)
    for profile, group in sorted(cohorts.items()):
        group = sorted(group,key=lambda b:b["repetition"])
        arms = group[0]["arms"]
        if any(b["arms"] != arms for b in group): raise ValueError("Profile changes declared arm set")
        eligible = [b for b in group if cost_complete(b)]
        counts = Counter(complete_blocks=len(group),cost_complete_blocks=len(eligible),
            evaluated_blocks=0,abstained_blocks=len(group)-len(eligible),
            cost_policy_successes=0,quality_policy_successes=0,
            cost_policy_only=0,quality_policy_only=0,
            cost_policy_spend_usd_micros=0,quality_policy_spend_usd_micros=0)
        folds = []
        for fold in sorted({b["fold"] for b in eligible}):
            training = [b for b in eligible if b["fold"] != fold]
            test = [b for b in eligible if b["fold"] == fold]
            decision = cost_aware_choice(training,label)
            if decision is None:
                counts["abstained_blocks"] += len(test)
                continue
            chosen, baseline = decision
            folds.append({"fold":fold,"training_blocks":len(training),"test_blocks":len(test),
                          "cost_policy":arm_definition(chosen),"quality_policy":arm_definition(baseline)})
            for b in test:
                a,c = (b["rows"][arm]["labels"][label] for arm in (chosen,baseline))
                counts.update(evaluated_blocks=1,cost_policy_successes=int(a),
                    quality_policy_successes=int(c),cost_policy_only=int(a and not c),
                    quality_policy_only=int(c and not a),
                    cost_policy_spend_usd_micros=settled_value(b,chosen,"accounted_usd_micros"),
                    quality_policy_spend_usd_micros=settled_value(b,baseline,"accounted_usd_micros"))
        # No scored spend is unknown rather than a measured zero.
        total.update({k:v for k,v in counts.items() if k != "complete_blocks"})
        reports.append({"profile":list(profile),**dict(counts),
            "cost_policy_spend_usd_micros":counts["cost_policy_spend_usd_micros"] if counts["evaluated_blocks"] else None,
            "quality_policy_spend_usd_micros":counts["quality_policy_spend_usd_micros"] if counts["evaluated_blocks"] else None,
            "folds":folds,"pairs":[pair_resources(group,a,b,label)
                for i,a in enumerate(arms) for b in arms[i+1:]]})
    return {**dict(total),
        "cost_policy_spend_usd_micros":total["cost_policy_spend_usd_micros"] if total["evaluated_blocks"] else None,
        "quality_policy_spend_usd_micros":total["quality_policy_spend_usd_micros"] if total["evaluated_blocks"] else None,
        "incomplete_reasons":dict(excluded),"profiles":reports}

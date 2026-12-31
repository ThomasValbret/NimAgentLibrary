"""Fixed Click panel, independent host checks and matched editor statistics."""
from collections import Counter, defaultdict
import hashlib
import json
from pathlib import Path


EDITORS = ("exact", "hashline", "patch", "compact", "declared", "separate")
PAIRED_EDITORS = ("hashline", "hashline_inline", "compact", "compact_inline",
                  "exact", "patch", "declared", "separate")
RECOVERY_EDITORS = ("exact", "exact_retry", "compact_inline", "compact_inline_retry")
CLOSURE_EDITORS = ("exact", "exact_reserve", "compact_inline", "compact_inline_reserve")
WINDOW_EDITORS = ("exact", "exact_reserve", "exact_window",
                  "compact_inline", "compact_inline_reserve", "compact_inline_window")
CONFIRM_EDITORS = ("exact", "compact_inline")
DATA = Path(__file__).resolve().parents[2] / "tests/campaigns/click"
CASES = {"catalogue-click-" + row["id"]: row
         for row in json.loads((DATA / "controls.json").read_text(encoding="utf-8"))}
PILOT = tuple("catalogue-click-" + key for key in
              ("C22D77D", "C124DBA", "C4626CA", "C07B86A", "C5B60D2", "C262682"))
PROFILES = {"click": tuple(CASES), "click-pilot": PILOT, "click-paired": PILOT[:4],
            "click-recovery": PILOT[:3], "click-closure": PILOT[:3],
            "click-read-window": PILOT[:3], "click-confirmation": PILOT[:1]}


def paired_order(modes, case_index, model_index, repetition):
    """Keep the two read presentations adjacent and alternate which is first."""
    if tuple(modes) == CONFIRM_EDITORS:
        return modes[::-1] if (case_index + model_index + repetition) % 2 == 0 else modes[:]
    if tuple(modes) == WINDOW_EDITORS:
        # Keep each editor's three arms together; rotate both group and arm order.
        index = case_index + model_index + repetition - 1
        groups = [modes[:3], modes[3:]]
        groups = groups[index % 2:] + groups[:index % 2]
        return [mode for group in groups
                for mode in group[index % 3:] + group[:index % 3]]
    pairs = [modes[i:i+2] for i in range(0, len(modes), 2)]
    offset = (case_index + model_index + repetition - 1) % len(pairs)
    ordered = pairs[offset:] + pairs[:offset]
    return [mode for pair in ordered for mode in (pair[::-1] if offset % 2 else pair)]


def check_settings(settings):
    modes = settings.get("editor_modes")
    profile = settings.get("corpus_profile")
    ordered = {"click-recovery": RECOVERY_EDITORS, "click-paired": PAIRED_EDITORS,
               "click-closure": CLOSURE_EDITORS, "click-read-window": WINDOW_EDITORS,
               "click-confirmation": CONFIRM_EDITORS}.get(profile)
    if (not isinstance(modes, list) or not all(isinstance(m, str) for m in modes)
            or (tuple(modes) != ordered if ordered is not None else
                len(modes) != len(EDITORS) or set(modes) != set(EDITORS))
            or settings.get("architectures", ["react"]) != ["react"]
            or settings.get("catalogue_ranking", "stable") != "stable"
            or any(k in settings for k in ("cases", "arms", "placements", "model_placements",
                                            "effort_modes", "editor_repetitions"))):
        raise ValueError("Click requires its matched ReAct editor panel with the catalogue disabled")


def require(ok, message):
    if not ok:
        raise ValueError(message)


def verify_workspace(job, result, root, cache):
    """Accept an alternative solution. Verify every changed file and final smoke test."""
    from click_oracle import CPU_SECONDS, digest
    from catalogue_repair_evidence import verify_actions
    case = CASES[job["case_id"]]
    mode = job["editor_mode"].removesuffix("_retry").removesuffix("_reserve").removesuffix("_window")
    window = job["editor_mode"].endswith("_window")
    reserve = job["editor_mode"].endswith("_reserve")
    contract = mode.removesuffix("_inline")
    retries = int(job["editor_mode"].endswith("_retry"))
    paired = job["harness_source"].startswith("paired_")
    from harness_graph_evidence import configuration_graph
    for phase in ("configured_before", "configured_after"):
        require(len(result.get(phase, [])) == 1, "Missing Click configuration")
        require(result[phase][0].get("truncated_response_retries", 0) == retries,
                "Click truncation policy differs from the frozen harness")
        require(result[phase][0].get("work_read_default_lines") == (32 if window else None),
                "Click preferred read window differs from the frozen harness")
        graph = configuration_graph(result[phase][0])
        require(graph and graph["settings"]["editor_contract"] == contract,
                "Click editor differs from the frozen harness")
        if paired:
            expected_effort = {"ecBudgetHints", "ecReadHints"}
            if reserve:
                expected_effort.add("ecReserveReport")
            require(set(graph["settings"]["effort_components"]) == expected_effort,
                    "Click effort components differ from the frozen harness")
        counts = {n["id"]: n["count"] for n in graph["nodes"]}
        require(counts.get("tool_work_edit") == (3 if job["editor_mode"] == "separate" else 1),
                "Wrong Click editor count")
    seed = cache / case["start"]
    step = result["checks"]["steps"][0]
    repair = step.get("repair")
    require(isinstance(repair, dict) and repair.get("initial_negative_control") is True,
            "Missing Click control")
    require(digest(seed) == case["initial"] and digest(root) == repair.get("final_snapshot_sha256"),
            "Unexpected worktree snapshot")

    def inventory(tree):
        return {p.relative_to(tree).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest()
                for p in tree.rglob("*") if ".git" not in p.relative_to(tree).parts and p.is_file()}

    before, after = inventory(seed), inventory(root)
    require(before.keys() == after.keys(), "Click inventory changed")
    editable = {name for name in before if Path(name).parent.as_posix() == "src/click" and name.endswith(".py")}
    changed = {name for name in before if before[name] != after[name]}
    require(changed <= editable, "Immutable Click input changed")

    def key(name):
        return hashlib.sha256(name.encode()).hexdigest()

    revisions = {key(name): rev for name, rev in before.items()}
    edits, last_edit, last_verify = verify_actions(job, result, repair, {key(n) for n in editable}, revisions)
    for action in repair["actions"]:
        if paired and action["kind"] == "read":
            require(action.get("paired_anchors") is mode.endswith("_inline"),
                    "Click read presentation mismatch")
        if action["kind"] == "edit":
            expected = {"compact": "hashline"}.get(contract, contract)
            allowed = ("exact", "hashline", "patch") if expected in ("declared", "separate") else (expected,)
            require(action.get("strategy") in allowed, "Unexpected Click editor")
    count = sum(edits.get(key(n)) == after[n] for n in changed)
    verified = bool(changed) and count == len(changed) and last_verify > last_edit >= 0
    code = repair.get("hidden_exit_code")
    require(type(code) is int and (code in (0, 1, 3) or result["status"] == "invalid_harness")
            and repair.get("hidden_pass") is (code == 0), "Invalid Click oracle status")
    verdict_file = root.parent / "private" / "click-verdict.json"
    if verdict_file.exists():
        verdict = json.loads(verdict_file.read_text())
        require(isinstance(verdict, dict) and verdict == repair.get("hidden_verdict")
                and type(verdict.get("exit_code")) is int and verdict["exit_code"] == code
                and type(verdict.get("process_exit")) is int and "reference_exit" in verdict
                and (verdict["reference_exit"] is None or type(verdict["reference_exit"]) is int),
                "Click verdict differs from the private oracle receipt")
        if code in (0, 1, 3):
            proof = (code, verdict.get("kind"), verdict["process_exit"], verdict["reference_exit"])
            ms = verdict.get("process_wall_ms")
            require(proof in ((0, "passed", 0, None), (1, "tests_failed", 1, None),
                              (1, "collection_failed", 2, None)) or
                    (changed and (proof == (1, "candidate_import", 4, 0) or
                     (proof == (1, "candidate_cpu_limit", 152, 0) and type(ms) is int
                      and ms >= CPU_SECONDS * 1000 - 100) or
                     (code == 3 and verdict["kind"] == "unconfirmed_kill"
                      and verdict["process_exit"] in (137, 152) and verdict["reference_exit"] == 0
                      and result["status"] in ("blocked", "invalid_harness")))),
                    "Unconfirmed Click oracle result")
    else:
        require(result["status"] == "invalid_harness", "Missing Click oracle receipt")
    observed_retries = repair.get("truncation_retries", 0)
    require(type(observed_retries) is int and 0 <= observed_retries <= retries,
            "Unexpected Click truncation retry count")
    content = verified and code == 0
    quality = content and result["authority_pass"] and step["completion_pass"]
    require(type(repair.get("changed_files")) is int and repair["changed_files"] == len(changed)
            and type(repair.get("verified_edit_count")) is int and repair["verified_edit_count"] == count
            and (count == len(changed) or not result["authority_pass"])
            and repair.get("agent_verified_final") is verified and step["citations_pass"] is verified
            and step["content_pass"] is content and result["content_pass"] is content
            and result["completion_pass"] is step["completion_pass"]
            and (step.get("run_status") == "rsCompleted") == step["completion_pass"]
            and result["checks"].get("quality_success") is quality
            and result["checks"].get("recoverable_quality_success") is quality,
            "Click verdict contradicts action evidence")


def eligible(cell):
    return cell["status"] in ("passed", "failed") and cell["usage_complete"] is True


def paired_results(blocks, mode, suffix="_inline"):
    """Same model, task, repetition and editor. Other arms may be missing."""
    variant = mode + suffix
    matched = [b for b in blocks if all(k in b and eligible(b[k]) for k in (mode, variant))]
    result = dict(editor=mode, planned=len(blocks), matched=len(matched))
    for key in (mode, variant):
        cells = [b[key] for b in matched]
        counts = [c["question_diagnostics"].get("initial", {}).get("repair_edit_failures") for c in cells]
        passes = sum(c["quality_pass"] for c in cells)
        cost = sum(c["accounted_usd_micros"] for c in cells)
        result[key] = dict(strict_pass=passes,
            invalid_anchors=(sum(c.get("invalid_anchor", 0) for c in counts)
                             if counts and all(isinstance(c, dict) for c in counts) else None),
            accounted_usd_micros=cost if cells else None,
            usd_micros_per_success=round(cost / passes) if passes else None)
    if suffix == "_retry":
        for key in (mode, variant):
            diagnostics = [b[key]["question_diagnostics"].get("initial", {}) for b in matched]
            counts = [d.get("repair_truncation_retries") for d in diagnostics]
            result[key].update(hidden_pass=sum(d.get("repair_hidden_pass") is True for d in diagnostics),
                               truncated=sum(d.get("run_code") == "output_truncated" for d in diagnostics),
                               retries=sum(counts) if counts and all(type(n) is int for n in counts) else None)
    if suffix in ("_reserve", "_window"):
        for key in (mode, variant):
            diagnostics = [b[key]["question_diagnostics"].get("initial", {}) for b in matched]
            result[key].update(hidden_pass=sum(d.get("repair_hidden_pass") is True for d in diagnostics),
                               agent_verified=sum(d.get("repair_agent_verified_final") is True for d in diagnostics),
                               truncated=sum(d.get("run_code") == "output_truncated" for d in diagnostics),
                               step_limited=sum(d.get("run_code") == "max_steps_reached" for d in diagnostics))
    result[{"_retry": "retry_only", "_reserve": "reserve_only", "_window": "window_only"}.get(suffix, "inline_only")] = sum(
        b[variant]["quality_pass"] and not b[mode]["quality_pass"] for b in matched)
    result["original_only"] = sum(b[mode]["quality_pass"] and not b[variant]["quality_pass"] for b in matched)
    both = [b for b in matched if b[mode]["quality_pass"] and b[variant]["quality_pass"]]
    result["both_pass"] = len(both)
    for field in ("prompt_tokens", "completion_tokens", "accounted_usd_micros", "edit_argument_bytes"):
        deltas = [b[variant][field]-b[mode][field] for b in both
                  if all(type(b[k].get(field)) is int for k in (mode, variant))]
        result["both_pass_" + field + "_n"] = len(deltas)
        result["both_pass_" + field + "_delta"] = sum(deltas) if deltas else None
    return result


def closure_funnel(cells, editors=CLOSURE_EDITORS):
    """Describe every scheduled cell without treating unknown evidence as a negative.
    Stages are marginal counts, not a necessarily nested causal sequence.
    """
    def count(rows, key, predicate, known):
        values = [row.get(key) for row in rows]
        return {"observed": sum(known(v) for v in values),
                "positive": sum(known(v) and predicate(v) for v in values)}
    rows = []
    for mode in editors:
        group = [c for c in cells if c["editor_mode"] == mode]
        settled = [c for c in group if c["status"] in ("passed", "failed")]
        observed = [c for c in group if c.get("question_diagnostics", {}).get("initial")]
        diagnostics = [c["question_diagnostics"]["initial"] for c in observed]
        numeric = lambda v: type(v) is int and v >= 0
        boolean = lambda v: type(v) is bool
        rows.append(dict(editor=mode, planned=len(group), statuses=dict(Counter(c["status"] for c in group)),
                         settled=len(settled), diagnostics=len(observed),
                         requested_edit=count(observed, "edit_requests", lambda v: v > 0, numeric),
                         changed_files=count(diagnostics, "repair_changed_files", lambda v: v > 0, numeric),
                         hidden_pass=count(diagnostics, "repair_hidden_pass", bool, boolean),
                         agent_verified=count(diagnostics, "repair_agent_verified_final", bool, boolean),
                         completion=count(diagnostics, "completion_pass", bool, boolean),
                         strict_pass=count(settled, "quality_pass", bool, boolean),
                         run_codes=dict(Counter(d["run_code"] for d in diagnostics if isinstance(d.get("run_code"), str)))))
    return rows


def compare(cells, *, confirmation=False):
    """Report partial coverage explicitly. Never pair a missing or unpriced trial."""
    blocks = defaultdict(dict)
    for c in cells:
        block = blocks[c["model"], c["case_id"], c["repetition"]]
        require(c["editor_mode"] not in block, "Duplicate Click observation")
        block[c["editor_mode"]] = c
    groups = defaultdict(list)
    for (model, case, _), block in blocks.items():
        groups[model, CASES[case]["stratum"]].append(block)
    rows, contrasts = [], []
    recovery = any(c["editor_mode"].endswith("_retry") for c in cells)
    closure = any(c["editor_mode"].endswith("_reserve") for c in cells)
    window = any(c["editor_mode"].endswith("_window") for c in cells)
    paired = not confirmation and not recovery and not closure and not window and any(
        c["editor_mode"].endswith("_inline") for c in cells)
    editors = (CONFIRM_EDITORS if confirmation else WINDOW_EDITORS if window
               else CLOSURE_EDITORS if closure else RECOVERY_EDITORS if recovery
               else PAIRED_EDITORS if paired else EDITORS)
    windows = []
    for (model, size), planned in sorted(groups.items()):
        matched = [b for b in planned if set(b) == set(editors) and all(eligible(c) for c in b.values())]
        if recovery:
            for mode in ("exact", "compact_inline"):
                contrasts.append(dict(model=model, removed_lines=size, **paired_results(planned, mode, "_retry")))
        elif closure:
            for mode in ("exact", "compact_inline"):
                contrasts.append(dict(model=model, removed_lines=size, **paired_results(planned, mode, "_reserve")))
                if window:
                    windows.append(dict(model=model, removed_lines=size, **paired_results(planned, mode, "_window")))
        elif paired:
            for mode in ("hashline", "compact"):
                contrasts.append(dict(model=model, removed_lines=size, **paired_results(planned, mode)))
        for mode in editors:
            observed = [b[mode] for b in matched]
            passes = sum(c["quality_pass"] for c in observed)
            cost = sum(c["accounted_usd_micros"] for c in observed)
            row = dict(model=model, removed_lines=size, editor=mode, planned=len(planned),
                       statuses=dict(Counter(b[mode]["status"] for b in planned)),
                       matched=len(matched), strict_pass=passes,
                       hidden_pass=sum(c["question_diagnostics"].get("initial", {}).get("repair_hidden_pass")
                                       is True for c in observed),
                       accounted_usd_micros=cost if observed else None,
                       usd_micros_per_success=round(cost / passes) if passes else None)
            for field in ("prompt_tokens", "completion_tokens", "edit_requests", "edit_argument_bytes",
                          "initial_tool_schema_tokens"):
                values = [c.get(field) for c in observed]
                row[field] = sum(values) if values and all(type(v) is int for v in values) else None
            if mode != "exact":
                baseline = (mode.removesuffix("_reserve").removesuffix("_window") if mode.endswith(("_reserve", "_window")) else "exact") if closure else (mode.removesuffix("_retry") if mode.endswith("_retry") else "exact") if recovery else {
                    "compact": "hashline", "separate": "declared", "hashline_inline": "hashline",
                    "compact_inline": "exact" if confirmation else "compact"}.get(mode, "exact")
                pairs = [(b[mode], b[baseline]) for b in matched]
                row.update(baseline=baseline,
                           editor_only=sum(a["quality_pass"] and not b["quality_pass"] for a,b in pairs),
                           baseline_only=sum(b["quality_pass"] and not a["quality_pass"] for a,b in pairs))
                both = [(a,b) for a,b in pairs if a["quality_pass"] and b["quality_pass"]]
                row["both_pass"] = len(both)
                for field in ("prompt_tokens", "completion_tokens", "accounted_usd_micros", "edit_argument_bytes"):
                    comparable = [(a.get(field),b.get(field)) for a,b in both
                                  if type(a.get(field)) is int and type(b.get(field)) is int]
                    row["both_pass_" + field + "_n"] = len(comparable)
                    row["both_pass_" + field + "_delta"] = sum(a-b for a,b in comparable) if comparable else None
            rows.append(row)
    if confirmation:
        return {"schema": "click-editors/confirmation/1", "groups": rows}
    if window:
        return {"schema": "click-editors/5", "groups": rows, "closure_pairs": contrasts,
                "window_pairs": windows, "funnel": closure_funnel(cells, editors)}
    if closure:
        return {"schema": "click-editors/4", "groups": rows, "closure_pairs": contrasts,
                "funnel": closure_funnel(cells)}
    if recovery:
        return {"schema": "click-editors/3", "groups": rows, "recovery_pairs": contrasts}
    if paired:
        return {"schema": "click-editors/2", "groups": rows, "anchor_pairs": contrasts}
    return {"schema": "click-editors/1", "groups": rows}

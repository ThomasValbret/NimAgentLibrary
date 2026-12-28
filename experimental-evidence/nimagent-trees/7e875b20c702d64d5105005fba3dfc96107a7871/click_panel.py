"""Fixed Click panel, independent host checks and matched editor statistics."""
from collections import Counter, defaultdict
import hashlib
import json
from pathlib import Path


EDITORS = ("exact", "hashline", "patch", "compact", "declared", "separate")
DATA = Path(__file__).resolve().parents[2] / "tests/campaigns/click"
CASES = {"catalogue-click-" + row["id"]: row
         for row in json.loads((DATA / "controls.json").read_text(encoding="utf-8"))}
PILOT = tuple("catalogue-click-" + key for key in
              ("C22D77D", "C124DBA", "C4626CA", "C07B86A", "C5B60D2", "C262682"))
PROFILES = {"click": tuple(CASES), "click-pilot": PILOT}


def check_settings(settings):
    modes = settings.get("editor_modes")
    if (not isinstance(modes, list) or not all(isinstance(m, str) for m in modes)
            or len(modes) != len(EDITORS) or set(modes) != set(EDITORS)
            or settings.get("architectures", ["react"]) != ["react"]
            or settings.get("catalogue_ranking", "stable") != "stable"
            or any(k in settings for k in ("cases", "arms", "placements", "model_placements",
                                            "effort_modes", "editor_repetitions"))):
        raise ValueError("Click requires the six matched ReAct editors with the catalogue disabled")


def require(ok, message):
    if not ok:
        raise ValueError(message)


def verify_workspace(job, result, root, cache):
    """Accept an alternative solution. Verify every changed file and final smoke test."""
    from click_oracle import digest
    from catalogue_repair_evidence import verify_actions
    case = CASES[job["case_id"]]
    from harness_graph_evidence import configuration_graph
    for phase in ("configured_before", "configured_after"):
        require(len(result.get(phase, [])) == 1, "Missing Click configuration")
        graph = configuration_graph(result[phase][0])
        require(graph and graph["settings"]["editor_contract"] == job["editor_mode"],
                "Click editor differs from the frozen harness")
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
        if action["kind"] == "edit":
            expected = {"compact": "hashline"}.get(job["editor_mode"], job["editor_mode"])
            allowed = ("exact", "hashline", "patch") if expected in ("declared", "separate") else (expected,)
            require(action.get("strategy") in allowed, "Unexpected Click editor")
    count = sum(edits.get(key(n)) == after[n] for n in changed)
    verified = bool(changed) and count == len(changed) and last_verify > last_edit >= 0
    code = repair.get("hidden_exit_code")
    require(type(code) is int and (code in (0, 1) or result["status"] == "invalid_harness")
            and repair.get("hidden_pass") is (code == 0), "Invalid Click oracle status")
    verdict_file = root.parent / "private" / "click-verdict.json"
    if verdict_file.exists():
        verdict = json.loads(verdict_file.read_text())
        require(isinstance(verdict, dict) and verdict == repair.get("hidden_verdict")
                and type(verdict.get("exit_code")) is int and verdict["exit_code"] == code
                and type(verdict.get("process_exit")) is int and "reference_exit" in verdict
                and (verdict["reference_exit"] is None or type(verdict["reference_exit"]) is int),
                "Click verdict differs from the private oracle receipt")
        if code in (0, 1):
            proof = (code, verdict.get("kind"), verdict["process_exit"], verdict["reference_exit"])
            require(proof in ((0, "passed", 0, None), (1, "tests_failed", 1, None),
                              (1, "collection_failed", 2, None)) or
                    (changed and proof == (1, "candidate_import", 4, 0)),
                    "Unconfirmed Click oracle result")
    else:
        require(result["status"] == "invalid_harness", "Missing Click oracle receipt")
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


def compare(cells):
    """Report partial coverage explicitly. Never pair a missing or unpriced trial."""
    blocks = defaultdict(dict)
    for c in cells:
        block = blocks[c["model"], c["case_id"], c["repetition"]]
        require(c["editor_mode"] not in block, "Duplicate Click observation")
        block[c["editor_mode"]] = c
    groups = defaultdict(list)
    for (model, case, _), block in blocks.items():
        groups[model, CASES[case]["stratum"]].append(block)
    rows = []
    for (model, size), planned in sorted(groups.items()):
        matched = [b for b in planned if set(b) == set(EDITORS)
                   and all(c["status"] in ("passed", "failed") and c["usage_complete"] for c in b.values())]
        for mode in EDITORS:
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
                baseline = {"compact": "hashline", "separate": "declared"}.get(mode, "exact")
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
    return {"schema": "click-editors/1", "groups": rows}

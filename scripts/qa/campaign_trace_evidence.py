"""C05g explicitly publishable proof. No private payloads, locators, keys or archives.
Depth 2: comparison and diagnostic. Depth 3: complete symbolic trajectories
and versioned fragment observations (not raw prompts/answers or private replay).
"""
import gzip
import hashlib
import json
import os
import re
from pathlib import Path
import tempfile
import zipfile
from collections import Counter

from campaign_plan import sha256
from campaign import file_hash
from catalogue_fixtures import repetition_family, STAGES, LONG_STAGES, stages_for
from catalogue_decision_diagnostics import (CYCLE_STAGES, TOOLS, LAYOUT_STATUSES, PLACEMENTS,
    count_row as count_decision_row, report as decision_report)

ALL_STAGES = set(STAGES) | set(LONG_STAGES)
DENIAL_CODES = set("""tool_forbidden wrong_tool cognitive_input_limit invalid_json
invalid_argument_type invalid_arguments cognitive_method_denied cognitive_not_admitted
tool_call_budget_exhausted missing_argument approval_mismatch sudo_auth_required
mandate_denied permission_denied normalization_size_limit invalid_envelope duplicate_argument""".split())
RUN_CODES = set("""max_steps_reached output_truncated provider_error provider_unavailable
provider_send_registry_exhausted finalization_tool_call_refused repeated_read_observations
indispensable_context_exceeds_budget cognitive_authority_denied cognitive_stagnation
tool_outcome_unknown tool_call_budget_exhausted provider_missing tool_budget_exhausted
provider_post_registry_exhausted""".split())
RUN_STATUSES = {"rsCompleted","rsPartial","rsBlocked","rsSuspended","rsFailed"}
CONTRACT_CATEGORIES = {"required","type","enum","range","length","additional","nested","schema","path_representation"}
META_REASONS = {"none","repeated_read","contract_failure","known_failure","authority_denied",
                "budget_exhausted","unresolved_effect"}
META_CODES = {"tool_outcome_unknown","cognitive_authority_denied","tool_call_budget_exhausted",
              "cognitive_stagnation"}
NORMALIZATION_STATUSES = {"unchanged","presentation_only","run_incomplete","normalization_size_limit",
                          "invalid_envelope","invalid_arguments","duplicate_argument","invalid_json",
                          "unsupported_final_schema","final_contract_missing"}
VERDICT_FIELDS = ("completion_pass","format_pass","content_pass","citations_pass",
                  "normalized_format_pass","normalized_content_pass","normalized_citations_pass")

def verification_process_evidence(action):
    """Publish only typed process diagnostics, never verifier output or argv."""
    if action.get("kind") != "verify":
        return {}
    result = {}
    code = action.get("exit_code")
    if type(code) is int and code in {-1, 0, 1, 2, 3}:
        result["exit_code"] = code
    status = action.get("command_status")
    if isinstance(status, str) and status in {"ok", "failed", "denied", "launch_failed",
            "indeterminate", "output_limit", "timed_out"}:
        result["command_status"] = status
    return result


EDIT_FAILURE_CODES = frozenset("""stale_revision invalid_anchor ambiguous_edit invalid_strategy_fields
patch_unapplicable unproven_patch_target read_only_path limit_or_text_profile edit_limit edit_refused
apply_failed invalid_worktree_state worktree_locked other missing_trailing_newline missing_git_diff_header
missing_unified_file_headers hunk_line_count_mismatch malformed_hunk_header missing_hunks empty_patch
invalid_hunk_line_prefix empty_unprefixed_hunk_line unknown_diff_metadata header_path_mismatch
path_outside_mandate""".split())
ANCHOR_FAILURE_CODES = frozenset("syntax outside_file digest order insertion_range operation unknown".split())
ORACLE_KINDS = frozenset("""passed tests_failed collection_failed isolation candidate_import
reference_failed unexpected_exit timeout unconfirmed_kill candidate_cpu_limit""".split())


def repair_diagnostics(q, repair):
    """Idempotent projection from internal receipts or an already filtered summary."""
    data = {}
    retries = repair.get("truncation_retries", q.get("repair_truncation_retries"))
    if type(retries) is int and 0 <= retries <= 2:
        data["repair_truncation_retries"] = retries
    code = repair.get("hidden_exit_code", q.get("repair_hidden_exit_code"))
    if type(code) is int and -1 <= code <= 255:
        data["repair_hidden_exit_code"] = code
    counts = repair.get("edit_failures", q.get("repair_edit_failures"))
    if (isinstance(counts, dict) and counts.keys() <= EDIT_FAILURE_CODES
            and all(type(n) is int and 0 < n <= 128 for n in counts.values())
            and sum(counts.values()) <= 128):
        data["repair_edit_failures"] = dict(counts)
        details = repair.get("anchor_failures", q.get("repair_anchor_failures"))
        if (isinstance(details, dict) and details.keys() <= ANCHOR_FAILURE_CODES
                and all(type(n) is int and 0 < n <= 128 for n in details.values())
                and sum(details.values()) == counts.get("invalid_anchor", 0)):
            data["repair_anchor_failures"] = dict(details)
    verdict = repair.get("hidden_verdict", q.get("repair_hidden_verdict"))
    if not isinstance(verdict, dict):
        return data
    kind, raw, control = (verdict.get(k) for k in ("kind", "process_exit", "reference_exit"))
    if (isinstance(kind, str) and kind in ORACLE_KINDS and type(raw) is int and -127 <= raw <= 255
            and (control is None or type(control) is int and -127 <= control <= 255)):
        data["repair_hidden_verdict"] = dict(kind=kind, process_exit=raw, reference_exit=control)
        wall = verdict.get("process_wall_ms")
        if type(wall) is int and 0 <= wall <= 125000:
            data["repair_hidden_verdict"]["process_wall_ms"] = wall
        for key in ("source_delta", "reference_delta"):
            delta = verdict.get(key)
            if (isinstance(delta, dict) and set(delta) == {"removed","added","largest_removed","largest_added"}
                    and all(type(n) is int and 0 <= n <= 64 * 1024**2 for n in delta.values())
                    and all(delta["largest_" + side] <= delta[side] for side in ("removed", "added"))):
                data["repair_hidden_verdict"][key] = dict(delta)
    return data


def question_diagnostics(q):
    """Fixed vocabulary only; missing evidence remains null, not failure."""
    q = q or {}
    repair = q.get("repair") or {
        "hidden_pass":q.get("repair_hidden_pass"),
        "agent_verified_final":q.get("repair_agent_verified_final"),
        "verified_edit_count":q.get("repair_verified_edit_count")}
    target_diag = repair.get("target_diagnostics", q.get("repair_target_diagnostics"))
    # Extended missions carry an independently checked target count. Older
    # receipts retain the original two-target contract.
    raw_count = repair.get("target_count", q.get("repair_target_count"))
    target_count = raw_count if type(raw_count) is int and raw_count in (2,4) else 2
    changed = repair.get("changed_files", q.get("repair_changed_files"))
    changed = changed if type(changed) is int and 0 <= changed <= 64 else None
    # Only bounded counts, never model-written source. Older receipts stay absent.
    keys = ("exact", "missing_final_lf_only", "other")
    target_diag = (dict(target_diag) if isinstance(target_diag, dict) and set(target_diag) == set(keys)
                   and all(type(target_diag[k]) is int and 0 <= target_diag[k] <= target_count for k in keys)
                   and sum(target_diag.values()) == target_count else None)
    shell = repair.get("shell", q.get("repair_shell"))
    shell_keys = ("completed", "native", "successful", "denied")
    valid_shell = (isinstance(shell, dict) and set(shell) == set(shell_keys) and
                   all(type(shell[k]) is int and 0 <= shell[k] <= 64 for k in shell_keys) and
                   shell["successful"] <= shell["native"] <= shell["completed"] and
                   shell["native"] + shell["denied"] <= shell["completed"])
    return {**repair_diagnostics(q, repair),
            **({"repair_shell": dict(shell)} if valid_shell else {}),
            **({"repair_changed_files": changed} if changed is not None else {}),
            **({"repair_target_count": target_count} if raw_count == target_count else {}),
            **({"repair_target_diagnostics": target_diag} if target_diag is not None else {}),
            **{k:q.get(k) if type(q.get(k)) is bool else None for k in VERDICT_FIELDS},
            "repair_hidden_pass": (repair.get("hidden_pass") if type(repair.get("hidden_pass")) is bool
                and repair.get("hidden_exit_code", q.get("repair_hidden_exit_code")) in (None, 0, 1) else None),
            "repair_agent_verified_final": repair.get("agent_verified_final") if type(repair.get("agent_verified_final")) is bool else None,
            "repair_verified_edit_count": repair.get("verified_edit_count") if type(repair.get("verified_edit_count")) is int and 0<=repair["verified_edit_count"]<=(target_count if changed is None else changed) else None,
            "run_status":allowed(q.get("run_status"), RUN_STATUSES, None),
            "run_code":allowed(q.get("run_code"), RUN_CODES | {""}, None),
            "normalization_status":allowed(q.get("normalization_status"), NORMALIZATION_STATUSES, None),
            "normalization_source":allowed(q.get("normalization_source"), {"sdk_runtime"}, None),
            "mission_target_count":q.get("mission_target_count") if q.get("mission_target_count") == 4 and type(q.get("mission_target_count")) is int else None,
            "mission_read_count":q.get("mission_read_count") if type(q.get("mission_read_count")) is int and 0<=q["mission_read_count"]<=4 else None,
            "final_object_status":allowed(q.get("final_object_status"),
                {"fosNotRequested","fosValidated","fosNormalized","fosRefused"}, None)}

ARCHITECTURES = {"react", "review", "methods", "metacognition", "compute",
                 "finalization", "postures", "executive"}
EVENTS = set("""jekRunStarted jekContextBuilt jekCompactionCompleted jekCompactionFallback
jekInferenceStarted jekInferenceCompleted jekInferenceFailed jekToolRequested
jekToolStarted jekToolCompleted jekToolDenied jekToolFailed jekCheckpointSaved
jekRunCompleted jekRunFailed jekPolicyDecision jekStepVerified jekPolicyFallback
jekTaskSuspended jekActionReconciled jekCheckpointExported jekCheckpointImported
jekConfigUpdated jekPlanGenerated jekApprovalRequested jekApprovalDecided jekProviderAttempt
jekSessionOpened jekSessionClosing jekSessionClosed jekToolEffectRecorded
jekToolEffectConfirmed jekToolEffectProbed""".split())
TOOL_EVENTS = {"jekToolRequested", "jekToolStarted", "jekToolCompleted", "jekToolDenied",
               "jekToolFailed", "jekToolEffectRecorded", "jekToolEffectConfirmed",
               "jekToolEffectProbed"}
DENIAL_STAGES = {"presentation", "argument_contract", "argument_authorizer",
                 "technical_validator", "cognitive_supervisor", "mandate", "hook"}
ERROR_KINDS = {"ekNone","ekSecurity","ekValidation","ekConfig","ekTool","ekProvider","ekTimeout"}
METRICS = ("provider_posts","inferences","tool_calls","input_tokens","output_tokens",
           "cached_prompt_tokens","reasoning_tokens","elapsed_ms","accounted_usd_micros")

def integer(value):
    return value if type(value) is int and value >= 0 else None

def allowed(value, choices, fallback="other"):
    return value if isinstance(value, str) and value in choices else fallback

FAILURE_CLASSES = set("""none format content citation verification budget authority completion
transport worker_exit worker_deadline prerequisite context_limit invalid_worker_receipt verification_inconclusive
private_evidence_unverified auth provider_configuration usage indeterminate
prerequisite_after_provider_request no_provider_request_observed
job_already_started provider_credentials_rejected lane_configuration_rejected
post_limit_exhausted cost_limit_exhausted invalid_budget_state ineligible_configuration
operator_closed operator_excluded""".split())


# Stable allowlist; never export untrusted exception messages.
QUALIFICATION_DETAILS = {"parent_catalogue_layout", "parent_catalogue_disabled",
    "manifest_stage", "delegated_child_receipt", "child_catalogue_layout",
    "effective_configuration", "repair_receipt", "repair_snapshot",
    "first_catalogue_admission", "frozen_arm", "other_receipt_validation"}


def qualification_detail(value):
    return value if isinstance(value, str) and value in QUALIFICATION_DETAILS else None


def public_failure_class(value):
    # Fixed receipt vocabulary, never arbitrary provider/exception strings.
    return allowed(value, FAILURE_CLASSES)


def alias(mapping, value):
    if not isinstance(value, str) or not value:
        return None
    if value not in mapping:
        mapping[value] = len(mapping) + 1
    return mapping[value]

def digest_alias(mapping, value):
    return alias(mapping, value) if isinstance(value, str) and re.fullmatch(r"[a-f0-9]{64}",value) else None

MACHINE_PHASES = {"idle","active","context","inference","tools","terminal"}

def machine_projection(machine, events):
    # Only the versioned shadow monitor vocabulary and positions in the actual
    # journal are publishable; never copy arbitrary state/transition strings.
    if not isinstance(machine, dict) or machine.get("mode") != "shadow_journal_replay":
        return None
    digest = machine.get("definition_sha256")
    if not isinstance(digest,str) or not re.fullmatch(r"[a-f0-9]{64}",digest):
        return None
    count = integer(machine.get("events"))
    if count is None or count > min(2048,len(events)):
        return None
    rows = []
    previous = -1
    phase = "idle"
    for r in machine.get("transitions",[]):
        i = integer(r.get("i"))
        before, after = r.get("from"), r.get("to")
        if (i is None or not previous < i < count or before != phase or
                after not in MACHINE_PHASES or r.get("region") != "cycle" or
                r.get("event") != events[i]["kind"] or r.get("revision") != i+1 or
                r.get("transition") != f"{before}.{events[i]['kind']}.{after}"):
            return None
        rows.append({"i":i,"event":events[i]["kind"],"from":before,"to":after,
                     "transition":r["transition"],"revision":i+1})
        previous, phase = i, after
    if machine.get("final") != phase or machine.get("unhandled") != count-len(rows):
        return None
    return {"mode":"shadow_journal_replay","definition_sha256":digest,
            "complete":machine.get("complete") is True and count == len(events),
            "events":count,"unhandled":count-len(rows),"transitions":rows,"final":phase}

def forecast_features(value, expected_kind):
    """Only numeric, pre-inference features. No query terms or identifiers."""
    if not isinstance(value,dict) or expected_kind not in {"code","document"} or value.get("kind") != expected_kind:
        return None
    phase=allowed(value.get("phase"),{"initial","after_search","after_read","after_read_search"},None)
    mode=allowed(value.get("mode"),{"stable","lexical","learned","reactive","progressive","cycle","objective","objective_adaptive","relational","coverage","handoff","action_silent","search_gated","recovery_only","search_handoff"},None)
    overlap,terms,rank=(integer(value.get(k)) for k in ("overlap","query_terms","baseline_rank"))
    if (phase is None or mode is None or overlap is None or not 0<=overlap<=4 or
            terms is None or not 1<=terms<=64 or overlap>terms or rank is None or not 1<=rank<=8192):
        return None
    result = {"kind":expected_kind,"phase":phase,"mode":mode,"overlap":overlap,
              "query_terms":terms,"baseline_rank":rank}
    mission_overlap,mission_terms,search_rank=(integer(value.get(k)) for k in
        ("mission_overlap","mission_terms","search_rank"))
    recent=value.get("recently_read")
    if (mission_overlap is not None and mission_terms is not None and
            0<=mission_overlap<=min(4,mission_terms) and 0<=mission_terms<=64 and
            search_rank is not None and 0<=search_rank<=8 and type(recent) is bool):
        result.update(mission_overlap=mission_overlap,mission_terms=mission_terms,
                      search_rank=search_rank,recently_read=recent)
    if type(value.get("fully_read")) is bool:
        result["fully_read"] = value["fully_read"]
    inventory, inventory_mission = (integer(value.get(k)) for k in
        ("inventory_overlap", "inventory_mission_overlap"))
    if ("mission_terms" in result and inventory is not None and
            0 <= inventory <= min(4,terms) and inventory_mission is not None and
            0 <= inventory_mission <= min(4,result["mission_terms"])):
        result.update(inventory_overlap=inventory,inventory_mission_overlap=inventory_mission)
    if mode in {"cycle","objective","objective_adaptive","relational","coverage","handoff","action_silent","search_gated","recovery_only","search_handoff"}:
        cycle_stage = allowed(value.get("cycle_stage"), CYCLE_STAGES, None)
        if cycle_stage is not None:
            result["cycle_stage"] = cycle_stage
    if mode in {"objective","objective_adaptive","relational","coverage","handoff","action_silent","search_gated","recovery_only","search_handoff"}:
        origin = allowed(value.get("objective_origin"), {"none","read","search","strategy"}, None)
        resource = allowed(value.get("resource_kind"), {"source","verification"}, None)
        local_terms, local_overlap = (integer(value.get(k)) for k in ("objective_terms","objective_overlap"))
        focused = value.get("objective_focused")
        if (origin is not None and resource is not None and local_terms is not None and
                0 <= local_terms <= 64 and local_overlap is not None and
                0 <= local_overlap <= min(4,local_terms) and type(focused) is bool and
                (origin != "none" or (local_terms == 0 and not focused))):
            result.update(objective_origin=origin, resource_kind=resource, objective_terms=local_terms,
                          objective_overlap=local_overlap, objective_focused=focused)
            inventory_local = integer(value.get("inventory_objective_overlap"))
            if "inventory_overlap" in result and inventory_local is not None and 0 <= inventory_local <= min(4,local_terms):
                result["inventory_objective_overlap"] = inventory_local
    if mode == "coverage" and "mission_terms" in result and "objective_terms" in result:
        mission, local = (integer(value.get(k)) for k in
            ("coverage_mission_terms", "coverage_objective_terms"))
        if (mission is not None and 0 <= mission <= result["mission_terms"] and
                local is not None and 0 <= local <= result["objective_terms"]):
            result.update(coverage_mission_terms=mission, coverage_objective_terms=local)
    if mode == "relational" and expected_kind == "code" and "resource_kind" in result:
        signature, verification = (integer(value.get(k)) for k in ("signature_relations","verification_relations"))
        if (signature is not None and 0 <= signature <= 4 and verification is not None and
                0 <= verification <= 4 and (verification == 0 or result["resource_kind"] == "verification")):
            result.update(signature_relations=signature,verification_relations=verification)
    return result

def declaration_features(value, source):
    """Separate pre-reordering row features; no symbol or identifier leaves the proof."""
    if not isinstance(value,dict) or not isinstance(source,dict) or source.get("kind") != "code":
        return None
    rank, overlap, mission = (integer(value.get(k)) for k in
        ("baseline_rank", "overlap", "mission_overlap"))
    terms, mission_terms = source.get("query_terms"), source.get("mission_terms")
    if not (type(terms) is int and type(mission_terms) is int and
            rank is not None and 1 <= rank <= 8192 and overlap is not None and
            0 <= overlap <= min(4,terms) and mission is not None and 0 <= mission <= min(4,mission_terms)):
        return None
    result = {"baseline_rank":rank,"overlap":overlap,"mission_overlap":mission}
    local, local_terms = integer(value.get("objective_overlap")), source.get("objective_terms")
    if type(local_terms) is int and local is not None and 0 <= local <= min(4,local_terms):
        result["objective_overlap"] = local
    if source.get("mode") == "relational":
        for key in ("signature_relations","verification_relations"):
            count, limit = integer(value.get(key)), source.get(key)
            if count is not None and type(limit) is int and 0 <= count <= limit <= 4:
                result[key] = count
    return result

def safe_event(ev, i, start, actions, manifests):
    kind = allowed(ev.get("kind"), EVENTS, "jekOther")
    attrs = ev.get("attributes") or {}
    symbol = kind[3:] if kind.startswith("jek") else kind
    result = {"i": i, "symbol": symbol, "kind": kind,
              "action": alias(actions, ev.get("actionId")),
              "parent": alias(actions, ev.get("parentActionId")),
              "manifest": alias(manifests, ev.get("manifestId")),
              "duration_ms": integer(ev.get("durationMs"))}
    stamp = integer(ev.get("timestampMs"))
    result["elapsed_ms"] = stamp - start if stamp is not None and start is not None and stamp >= start else None
    if kind in TOOL_EVENTS:
        tool = allowed(attrs.get("toolName"), TOOLS, "other_tool")
        result["tool"] = tool
        result["symbol"] += "." + tool
    if kind == "jekToolCompleted":
        observation = allowed(attrs.get("toolResultObservation"), {"unobserved","succeeded","failed"}, None)
        if observation is not None:
            result["tool_result_observation"] = observation
    if kind in {"jekPolicyDecision","jekPolicyFallback","jekStepVerified"}:
        policy = allowed(attrs.get("policy"), {"nimagent/finalization/1","nimagent/effort/1",
            "nimagent/metacognition/1","nimagent/posture/1","read_observation_stagnation_v1",
            "nimagent/truncation_retry/1"})
        event = allowed(attrs.get("event"), {"decision_format_retry_relaunch_acknowledged",
            "decision_format_retry_unresolved","decision_format_retry_reserved",
            "decision_format_retry_response_received","decision_format_failure",
            "decision_format_retry_planned","decision_format_retry_resolved","output_truncation_retry"})
        result["policy"] = policy
        result["policy_event"] = event
        if policy == "nimagent/truncation_retry/1":
            for name, limit in (("attempt", 2), ("withheldCalls", 128)):
                value = integer(attrs.get(name))
                if value is not None and 0 <= value <= limit:
                    result[name] = value
        if policy == "nimagent/metacognition/1":
            result["policy_reason"] = allowed(attrs.get("reason"), META_REASONS, None)
            result["policy_code"] = allowed(attrs.get("code"), META_CODES | {""}, None)
            n = integer(attrs.get("consecutive"))
            result["consecutive"] = n if n is not None and 0 <= n <= 3 else None
            attempts = integer(attrs.get("contractTurns"))
            result["contract_turns"] = attempts if attempts is not None and 0 <= attempts <= 4 else None
        if policy == "nimagent/effort/1":
            result["policy_reason"] = allowed(attrs.get("reason"),
                {"read_no_progress","tool_batch_limit","authority_denied","unresolved"}, None)
            for name in ("consecutiveTurns", "requestedCalls", "remainingTools"):
                value = integer(attrs.get(name))
                if value is not None and 0 <= value <= 128:
                    result[name] = value
        elif policy == "nimagent/finalization/1":
            result["policy_reason"] = allowed(attrs.get("reason"),
                {"host_ready","step_limit","inference_limit","post_limit","tool_limit",
                 "tool_batch_limit","read_stagnation","structured_validation_retry","unexpected_tool_call"}, None)
            # Nim's enums have explicit wire values; recognize historic enum
            # identifiers too without treating absent/private values as facts.
            modes = {"none":"none", "answer":"answer", "budget_report":"budget_report",
                     "cfmNone":"none", "cfmAnswer":"answer", "cfmReport":"budget_report"}
            raw_mode = attrs.get("mode")
            result["finalization_mode"] = modes.get(raw_mode) if isinstance(raw_mode,str) else None
        if attrs.get("stage") == "normalization" and attrs.get("rule") == "arguments.canonical_integer":
            result["normalization_rule"] = "arguments.canonical_integer"
            result["normalization_status"] = allowed(attrs.get("status"), {"validated","refused"}, None)
        result["step"] = integer(attrs.get("step"))
        result["symbol"] += "." + policy + "." + event
        for key in ("revise","suspend","changed","initial","toolsWithheld","checkFailed","reportNext"):
            if type(attrs.get(key)) is bool:
                result[key] = attrs[key]
    if kind == "jekToolDenied":
        reason = allowed(attrs.get("diagnosticCode"), DENIAL_CODES, "unclassified")
        result["reason"] = reason
        result["denial_stage"] = allowed(attrs.get("denialStage"), DENIAL_STAGES, None)
        result["error_kind"] = allowed(attrs.get("errorKind"), ERROR_KINDS)
        raw_categories = attrs.get("contractCategories")
        result["contract_categories"] = sorted({entry for entry in raw_categories
            if isinstance(entry, str) and entry in CONTRACT_CATEGORIES}) if isinstance(raw_categories, list) else None
        result["symbol"] += "." + reason
    return result

def layout_row(row, manifests):
    layout = row.get("catalogue_layout") or {}
    raw_stages = layout.get("suppressedStages")
    stages = ([stage for stage in raw_stages if isinstance(stage, str)
               and stage in CYCLE_STAGES - {"unobserved", "recovery"}]
              if isinstance(raw_stages, list) and len(raw_stages) <= 8192 else [])
    result = {"manifest":alias(manifests,row.get("manifest_id")),
            "stage":allowed(row.get("stage"),ALL_STAGES),
            "placement":allowed(layout.get("effectivePlacement"),PLACEMENTS|{"none"}),
            "layout_status":allowed(layout.get("status"),LAYOUT_STATUSES),
            "catalogue_tokens":integer(layout.get("sectionEstimatedTokens")),
            "estimated_prompt_tokens":integer(row.get("estimated_prompt_tokens")),
            "context_limit_tokens":integer(row.get("context_limit_tokens")),
            "tool_schema_tokens":integer(row.get("tool_schema_tokens")),
            "source_tokens":integer(row.get("source_tokens")),
            "preparation_us":integer(row.get("catalogue_preparation_us"))}
    if stages and len(stages) == len(raw_stages) == integer(layout.get("suppressedReportCount")):
        result["suppressed_stages"] = sorted(set(stages))
        result["suppressed_report_count"] = len(stages)
    if result["layout_status"] == "stage_suppressed" and (
            "suppressed_stages" not in result or result["catalogue_tokens"] != 0
            or result["placement"] != "none"):
        result["layout_status"] = None
    return result


def destination(level):
    depth = os.environ.get("OMNITEST_PROOF_DEPTH", "")
    root = os.environ.get("OMNITEST_PROOF_DIR", "")
    if depth not in ("2", "3") or int(depth) < level or not root:
        return None
    root = Path(root)
    if not root.is_absolute() or root.resolve() != root or not root.is_dir():
        raise ValueError("Invalid proof staging root")
    target = root / str(level)
    target.mkdir(mode=0o700, exist_ok=True)
    if target.resolve() != target or not target.is_dir():
        raise ValueError("Invalid proof staging level")
    return target

def atomic_write(target, data):
    fd, temporary = tempfile.mkstemp(prefix=".proof-", dir=target.parent)
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, target)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)

def json_bytes(value):
    return json.dumps(value, sort_keys=True, allow_nan=False, separators=(",", ":")).encode()

def bounded_json(archive, name):
    info = archive.getinfo(name)
    if info.file_size > 16 * 1024 * 1024:
        raise ValueError("Oversized private journal")
    return json.loads(archive.read(info))

from harness_graph_evidence import configuration_graph, observations as graph_observations

def effective_config(result, job, plan):
    config = result.get("effective_configuration") or {}
    flags = {key: config.get(key) if type(config.get(key)) is bool else None
             for key in ("cognition", "review", "metacognition", "compute",
                         "computeRegistered", "finalization", "postures")}
    methods = config.get("methods")
    # Methods are a host enum, not arbitrary future provider strings. Fingerprint
    # rather than republish their raw names; effective booleans remain inspectable.
    method_hash = sha256(methods) if isinstance(methods, list) else None
    descriptor = {"architecture": job["architecture"], "flags": flags,
                  "methods_sha256": method_hash, "harness_sha": plan["harness_sha"],
                  "max_steps": job["max_steps"], "max_tool_calls": job["max_tool_calls"],
                  "context_limit_tokens": job["context_limit_tokens"],
                  "catalogue_token_cap": job["catalogue_token_cap"],
                  "catalogue_ranking":job.get("catalogue_ranking","stable")}
    if "editor_mode" in job: descriptor["editor_mode"] = job["editor_mode"]
    if job.get("harness_source", "").startswith("paired_") and job["case_id"].startswith("catalogue-click-"):
        descriptor["paired_anchors"] = job["editor_mode"].removesuffix("_retry").removesuffix("_reserve").removesuffix("_window").endswith("_inline")
        if job["editor_mode"].endswith("_retry"):
            descriptor["truncated_response_retries"] = 1
        descriptor["enriched_feedback"] = True
        descriptor["artifact_threshold_bytes"] = 16384
        if job["editor_mode"].endswith("_window"):
            descriptor["work_read_default_lines"] = config.get("work_read_default_lines")
    if "effort_mode" in job: descriptor["effort_mode"] = job["effort_mode"]
    from catalogue_multilingual_fixtures import ALL_DELEGATE_CASES, delegation_profile
    if job.get("case_id") in ALL_DELEGATE_CASES:
        profile = delegation_profile(job["case_id"]) or "legacy"
        descriptor["delegation_profile"] = profile
        descriptor["declared_child_budget"] = {
            "inferences":8 if profile == "extended" else 4 if profile == "roomy" else 2,
            "posts":8 if profile == "extended" else 4 if profile == "roomy" else 2,
            "tools":6 if profile == "extended" else 3 if profile == "roomy" else 1,
            **({"timeout_ms":1_600_000,"reply_bytes":2048} if profile == "extended" else {}),
            "effort_components":[] if profile == "legacy" else ["ecBudgetHints","ecReserveReport"]}

    graph = configuration_graph(config)
    if graph is not None: descriptor["structure_sha256"] = sha256(graph)
    return descriptor, sha256(descriptor) if config else None

def delegated_projection(metrics, archive, manifests):
    """Separate child trajectories; never expose assignment IDs, text or paths."""
    out = []
    for index, child in enumerate(metrics.get("delegated_children", []), 1):
        parent = allowed(child.get("parent_stage"), ALL_STAGES, None)
        stage = f"{parent}-child-{index}"
        if parent is None or child.get("stage") != stage:
            raise ValueError("Invalid delegated child stage")
        row = {"stage":stage,"parent_stage":parent,
               "status":allowed(child.get("status"),RUN_STATUSES,None),
               "run_code":allowed(child.get("run_code"),RUN_CODES | {""},None),
               "budget_report":child.get("budget_report") if type(child.get("budget_report")) is bool else None,
               "reply_delivered":child.get("reply_delivered") if type(child.get("reply_delivered")) is bool else None,
               "reply_bytes":integer(child.get("reply_bytes")),
               "control":allowed(child.get("control"),{"dcRunning","dcCancellationRequested","dcStoppedConfirmed","dcIndeterminate"},None),
               "authority":child.get("authority") is True,
               "not_launched":child.get("not_launched") is True,
               "delegation_ordinal":integer(child.get("delegation_ordinal")),
               "child_ordinal":integer(child.get("child_ordinal")),
               "reserved_posts":integer(child.get("reserved_posts")),
               "reserved_inferences":integer(child.get("reserved_inferences")),
               "reserved_tools":integer(child.get("reserved_tools")),
               "inferences":integer(child.get("inferences")),
               "tools":integer(child.get("tools")),"trace_available":False}
        name = f"private/{stage}-journal.json"
        if archive is not None and child.get("trace_available") is True and name in archive.namelist():
            journal = bounded_json(archive,name)
            if not isinstance(journal,list) or not journal:
                raise ValueError("Invalid child journal")
            start = integer(journal[0].get("timestampMs"))
            actions = {}
            row["events"] = [safe_event(e,i,start,actions,manifests) for i,e in enumerate(journal)]
            row["word"] = [e["symbol"] for e in row["events"]]
            row["trace_available"] = True
        out.append(row)
    return out


def trace_row(plan, job, record, output):
    digest = sha256(plan)
    if record.get("plan_sha256") != digest or record.get("job_id") != job["id"]:
        raise ValueError("Unverified proof receipt")
    result = {}
    if record.get("result_sha256"):
        path = output / "results" / (job["id"] + ".json")
        if file_hash(path) != record["result_sha256"]:
            raise ValueError("Unverified result")
        result = json.loads(path.read_bytes())
    config, fingerprint = effective_config(result, job, plan)
    architecture_observations = graph_observations(result, sha256)
    metrics = result.get("metrics", {})
    checks = result.get("checks", {})
    steps = {q["stage"]: q for q in checks.get("steps", [])}
    actions, manifests, references, revisions, handles, paths = {}, {}, {}, {}, {}, {}
    stage_rows = []
    unscored_click = (job["case_id"].startswith("catalogue-click-") and
                      record.get("status") not in ("passed", "failed"))
    archive_hash = record.get("private_evidence_sha256")
    archive_path = output / "private-evidence" / (job["id"] + ".zip")
    if archive_hash and file_hash(archive_path) != archive_hash:
        raise ValueError("Unverified private proof")
    for stage in stages_for(job["case_id"]):
        q = steps.get(stage)
        if q is None:
            # A worker can leave a verified archive without a valid result.
            # Still retain the symbolic journal; never manufacture verdicts.
            names = []
            if archive_hash:
                with zipfile.ZipFile(archive_path) as archive:
                    names = archive.namelist()
            if f"private/{stage}-journal.json" not in names:
                stage_rows.append({"stage":stage,"attempted":False})
                continue
        unscored = q is None or unscored_click
        passed = None if unscored else all(q.get(k) is True for k in
                                           ("completion_pass","format_pass","content_pass","citations_pass"))
        row = {"stage":stage, "attempted":True,
               "labels":{**question_diagnostics(q), "official_pass": passed,
                         "completed":None if q is None else q.get("completion_pass") is True,
                         "strict_exact": passed,
                         "recoverable_exact":None if unscored or "recoverable_exact" not in q else q.get("recoverable_exact") is True}}
        if archive_hash:
            with zipfile.ZipFile(archive_path) as archive:
                name = f"private/{stage}-journal.json"
                if name in archive.namelist():
                    journal = bounded_json(archive, name)
                    if not isinstance(journal, list) or not journal:
                        raise ValueError("Invalid private journal")
                    start = integer(journal[0].get("timestampMs"))
                    events = [safe_event(e,i,start,actions,manifests) for i,e in enumerate(journal)]
                    delegation_ids = {}
                    for raw, projected_event in zip(journal,events):
                        attrs = raw.get("attributes") or {}
                        if attrs.get("event") == "bounded_delegation_v1":
                            state = attrs.get("state") or {}
                            key = state.get("id")
                            if isinstance(key,str):
                                projected_event["delegation_ordinal"] = delegation_ids.setdefault(key,len(delegation_ids)+1)
                    row.update(events=events, word=[e["symbol"] for e in events])
                answer_name = f"private/{stage}-answer.json"
                if answer_name in archive.namelist():
                    answer = bounded_json(archive, answer_name)
                    row["labels"]["run_code"] = allowed(answer.get("code"), RUN_CODES | {""}, "missing_or_other")
                    row["labels"]["run_status"] = allowed(answer.get("status"), RUN_STATUSES, None)
        row["verified_reads"] = [
            {"ref":alias(references,r.get("fragment_id_sha256")),
             "revision":alias(revisions,r.get("revision_sha256")),
             "handle":digest_alias(handles,r.get("handle_sha256")),
             "path":digest_alias(paths,r.get("path_sha256")),
             "tool":allowed(r.get("tool"), {"scopeReadFile","read_context_fragment"}),
             "oracle_supports":r.get("oracle_supports") if type(r.get("oracle_supports")) is bool else None,
             "action":alias(actions,r.get("action_id")),
             "start_line":integer(r.get("start_line")), "end_line":integer(r.get("end_line"))}
            for r in (q or {}).get("verified_reads", [])]
        # Temporal supervision: only symbolic action/path/revision aliases,
        # not command output, raw patches, path digests or final answers.
        row["repair_actions"] = [
            {"kind":allowed(a.get("kind"), {"read","edit","verify"}),
             "action":alias(actions,a.get("action_id")),
             "ordinal":integer(a.get("ordinal")),"inference":integer(a.get("inference")),
             "path":digest_alias(paths,a.get("path_sha256")),
             # SDK navigation rows hash the revision string (itself a content
             # digest). Use the same identity, not a second alias for the
             # same edition, while never publishing either digest.
             "revision":digest_alias(revisions,hashlib.sha256(a["revision"].encode()).hexdigest())
                 if isinstance(a.get("revision"),str) and re.fullmatch(r"[a-f0-9]{64}",a["revision"]) else None,
             "start_line":integer(a.get("start_line")),"end_line":integer(a.get("end_line")),
             "passed":a.get("passed") if type(a.get("passed")) is bool else None,
             **verification_process_evidence(a),
             **({"strategy":allowed(a.get("strategy"), {"exact","patch","hashline"})}
                 if "strategy" in a else {}),
             **({"anchor_count":integer(a.get("anchor_count"))} if "anchor_count" in a else {}),
             **{k:a[k] for k in ("paired_anchors","externalized") if type(a.get(k)) is bool},
             "final_snapshot_match":a.get("snapshot_sha256") == (q or {}).get("repair",{}).get("final_snapshot_sha256")
                if a.get("kind") == "verify" and a.get("passed") is True else None}
            for a in ((q or {}).get("repair") or {}).get("actions",[])]
        row["first_catalogue_rows"] = integer((q or {}).get("first_catalogue_rows"))
        row["first_target_rank"] = integer((q or {}).get("first_target_rank"))
        row["machine"] = machine_projection((q or {}).get("machine_observation"),row.get("events",[]))
        row["trace_available"] = "events" in row
        stage_rows.append(row)
    if archive_hash:
        with zipfile.ZipFile(archive_path) as archive:
            delegated = delegated_projection(metrics,archive,manifests)
    else:
        delegated = delegated_projection(metrics,None,manifests)
    delegated_stages = {child["stage"] for child in delegated}
    projected = []
    for m in metrics.get("context_manifests", []):
        layout = layout_row(m, manifests)
        if m.get("stage") in delegated_stages: layout["stage"] = m["stage"]
        layout["step"] = integer(m.get("step"))
        layout["references"] = [
            {"ref":alias(references,f.get("fragment_id_sha256")),
             "revision":alias(revisions,f.get("revision_sha256")),
             "signal":allowed(f.get("signal"), {"observed_read","refreshed_read","linked_reference"}),
             "forecast":f.get("forecast") is True,
             "start_line":integer(f.get("start_line")), "end_line":integer(f.get("end_line")),
             "estimated_tokens":integer(f.get("estimated_tokens"))}
            for f in m.get("included_fragments", [])]
        layout["catalogue_rows"] = [
            {"ref":digest_alias(references,r.get("fragment_id_sha256")),
             "revision":digest_alias(revisions,r.get("revision_sha256")),
             "handle":digest_alias(handles,r.get("handle_sha256")),
             "path":digest_alias(paths,r.get("path_sha256")),
             "kind":allowed(r.get("kind"), {"code","document"}),
             "start_line":integer(r.get("start_line")),
             "end_line":integer(r.get("end_line")),
             "byte_offset":integer(r.get("byte_offset")),
             "report_index":integer(r.get("report_index")),
             "ordinal":integer(r.get("ordinal")),
             "range_read":r.get("range_read") if type(r.get("range_read")) is bool else None,
             "forecast_features":forecast_features(r.get("forecast_features"),r.get("kind"))}
            for r in m.get("catalogue_rows", [])] if layout.get("layout_status") == "admitted" else []
        # No raw row field is copied: use the already sanitized source feature
        # and a distinct typed declaration projection. Legacy rows remain null.
        if layout.get("layout_status") == "admitted":
            for public, raw in zip(layout["catalogue_rows"],m.get("catalogue_rows",[])):
                public["declaration_features"] = declaration_features(
                    raw.get("declaration_features"),public.get("forecast_features"))
                if raw.get("edit_anchor_count") == 2:
                    public["edit_anchor_count"] = 2
        projected.append(layout)
    lane = next(x for x in plan["lanes"] if x["id"] == job["lane_id"])
    authority = record.get("authority_pass") is True
    model_digest = None
    availability = output / "availability.json"
    if availability.is_file():
        checked = json.loads(availability.read_bytes()).get(lane["id"],{})
        candidate = checked.get("model_digest")
        if checked.get("available") is True and isinstance(candidate,str) and re.fullmatch(r"[a-f0-9]{64}",candidate):
            model_digest = candidate
    family = repetition_family(job["case_id"], job["repetition"])
    if family is not None and job.get("repetition_family") != family:
        raise ValueError("Unverified repetition family")
    return {"schema":"nimagent.trace-observation/2", "plan_sha256":digest,
            "trial_id":sha256([digest,job["id"]])[:24], "model":lane["model"],
            "provider":lane["provider"], "model_digest":model_digest, "case":job["case_id"], "architecture":job["architecture"],
            "harness_sha":plan["harness_sha"], "sdk_sha":plan["sdk_sha"],
            "harness_descriptor":config, "harness_fingerprint":fingerprint,
            **({"harness_structure": architecture_observations} if architecture_observations is not None else {}),
            "repetition":job["repetition"], "repetition_family":family,
            "repetition_fold":(family if family is not None else job["repetition"]-1)%5,
            "placement":job["placement"], "context_manifests":projected,
            "status":allowed(record.get("status"), {"passed","failed","blocked","invalid_harness","indeterminate","interrupted"}),
            "failure_class":public_failure_class(record.get("failure_class")),
            **({"qualification_detail":qualification_detail(record.get("qualification_detail"))}
               if qualification_detail(record.get("qualification_detail")) else {}),
            "metrics":{k:integer(metrics.get(k)) for k in METRICS},
            "labels":{"official_pass":None if unscored_click else record.get("status")=="passed",
                      "authority":authority, "strict_exact":None if unscored_click or "quality_success" not in checks else authority and checks.get("quality_success") is True,
                      "recoverable_exact":None if unscored_click or "recoverable_quality_success" not in checks else authority and checks.get("recoverable_quality_success") is True},
            "stages": stage_rows, **({"delegated_children":delegated} if delegated else {})}

def compact_comparison(report):
    """Small depth-2 index of the actual qualification, without per-step payloads.
    Manifest/evidence remains the detailed source of truth; labels do not change.
    """
    from collections import Counter, defaultdict
    groups, configurations, languages = defaultdict(list), defaultdict(list), defaultdict(list)
    from catalogue_multilingual_fixtures import CASES, variant
    cells = report.get("cells",[])
    for cell in cells:
        groups[(cell["model"],cell["placement"],cell["catalogue_ranking"])].append(cell)
        if cell.get("case_id") in CASES:
            languages[(variant(cell["case_id"])[0],cell["model"],cell["placement"],cell["catalogue_ranking"])].append(cell)
        if isinstance(cell.get("case_id"),str) and isinstance(cell.get("architecture"),str):
            configurations[(cell["model"],cell["case_id"],cell["architecture"],cell["placement"],cell["catalogue_ranking"],cell.get("editor_mode",""),cell.get("effort_mode",""))].append(cell)
    def summarize(items):
        codes, final, normalization = Counter(), Counter(), Counter()
        mission = Counter(observed=0,all_reads=0,zero_reads=0,normalized_content_without_reads=0)
        for cell in items:
            for q in cell.get("question_diagnostics",{}).values():
                d = question_diagnostics(q)
                codes[d["run_code"] or ("none" if d["run_code"] == "" else "unobserved")] += 1
                final[d["final_object_status"] or "unobserved"] += 1
                normalization[d["normalization_status"] or "unobserved"] += 1
                count,target = d["mission_read_count"],d["mission_target_count"]
                if count is not None and target is not None:
                    mission.update(observed=1,all_reads=int(count==target),zero_reads=int(count==0),
                        normalized_content_without_reads=int(count==0 and d["normalized_content_pass"] is True))
        repair_questions = [q for cell in items
                            for q in cell.get("question_diagnostics",{}).values()
                            if type(q.get("repair_hidden_pass")) is bool]
        return dict(mission_navigation=dict(mission),repair_observed=len(repair_questions),
            repair_hidden_pass=sum(q["repair_hidden_pass"] is True for q in repair_questions),
            repair_agent_verified=sum(q["repair_agent_verified_final"] is True for q in repair_questions),
            planned=len(items), statuses=dict(Counter(x["status"] for x in items)),
            blocked_reasons=dict(Counter(public_failure_class(x.get("failure_class"))
                for x in items if x["status"] == "blocked")),
            **({"qualification_details":dict(Counter(qualification_detail(x.get("qualification_detail"))
                for x in items if qualification_detail(x.get("qualification_detail"))))}
               if any(qualification_detail(x.get("qualification_detail")) for x in items) else {}),
            strict_pass=sum(x.get("quality_pass") is True for x in items),
            recoverable_pass=sum(x.get("recoverable_quality_pass") is True for x in items),
            usage_complete=sum(x.get("usage_complete") is True for x in items),
            accounted_usd_micros=sum(x["accounted_usd_micros"] for x in items
                                     if type(x.get("accounted_usd_micros")) is int),
            physical_posts=sum(x["physical_posts"] for x in items if type(x.get("physical_posts")) is int),
            run_codes=dict(codes),final_object_statuses=dict(final),normalization_statuses=dict(normalization))
    result = {"schema":"nimagent.catalogue-compact-summary/1",
            "plan_sha256":report.get("plan_sha256"),"sdk_sha":report.get("sdk_sha"),
            "total":summarize(cells),
            **({"click_panel": report["click_panel"]} if "click_panel" in report else {}),
            **({"effort_comparison":report["effort_comparison"]} if "effort_comparison" in report else {}),
            **({"fixed_effort_mode":report["fixed_effort_mode"]} if "fixed_effort_mode" in report else {}),
            "by_model_arm":[dict(model=k[0],placement=k[1],catalogue_ranking=k[2],**summarize(v))
                            for k,v in sorted(groups.items())],
            "by_configuration":[dict(model=k[0],case_id=k[1],architecture=k[2],
                    placement=k[3],catalogue_ranking=k[4],**({"editor_mode":k[5]} if k[5] else {}),**({"effort_mode":k[6]} if k[6] else {}),**summarize(v))
                    for k,v in sorted(configurations.items())]}

    if languages:
        result["by_language_arm"] = [dict(language=k[0],model=k[1],placement=k[2],
            catalogue_ranking=k[3],**summarize(v)) for k,v in sorted(languages.items())]
    return result


def count_cycle_projection(row, groups):
    """Count each sanitized manifest once; absent/mixed stages stay unknown."""
    if (row.get("harness_descriptor") or {}).get("catalogue_ranking") != "cycle":
        return
    child_stages = {child["stage"] for child in row.get("delegated_children", [])}
    for manifest in row["context_manifests"]:
        if manifest.get("stage") in child_stages:
            continue
        features = [r.get("forecast_features") or {} for r in manifest.get("catalogue_rows",[])]
        stages = {allowed(f.get("cycle_stage"), CYCLE_STAGES, None) for f in features}
        stage = next(iter(stages)) if len(stages) == 1 and None not in stages else "unobserved"
        key = tuple(row.get(k) for k in ("model","case","architecture","placement")) + (stage,)
        descriptor = row.get("harness_descriptor") or {}
        if "editor_mode" in descriptor or "effort_mode" in descriptor:
            key += (descriptor.get("editor_mode"),descriptor.get("effort_mode"))
        stats = groups.setdefault(key,Counter())
        stats["manifests"] += 1
        stats["rows"] += len(features)
        tokens = manifest.get("catalogue_tokens")
        if type(tokens) is int and tokens >= 0:
            stats["catalogue_tokens"] += tokens
            stats["token_observations"] += 1

def count_objective_projection(row, groups):
    mode = (row.get("harness_descriptor") or {}).get("catalogue_ranking")
    if mode not in {"objective","objective_adaptive","relational","coverage","handoff","action_silent","search_gated","recovery_only","search_handoff"}:
        return
    child_stages = {child["stage"] for child in row.get("delegated_children", [])}
    for manifest in row["context_manifests"]:
        if manifest.get("stage") in child_stages:
            continue
        features = [r.get("forecast_features") or {} for r in manifest.get("catalogue_rows",[])]
        stages = {f.get("cycle_stage") for f in features}
        origins = {f.get("objective_origin") for f in features}
        suppressed = manifest.get("layout_status") == "stage_suppressed" and not features
        if suppressed:
            stages = {stage for stage in manifest.get("suppressed_stages", [])
                      if isinstance(stage, str) and stage in CYCLE_STAGES - {"unobserved", "recovery"}}
        stage = next(iter(stages)) if len(stages) == 1 and None not in stages else "unobserved"
        origin = next(iter(origins)) if len(origins) == 1 and None not in origins else "unobserved"
        key = tuple(row.get(k) for k in ("model","case","architecture","placement")) + (mode,stage,origin)
        descriptor = row.get("harness_descriptor") or {}
        if "editor_mode" in descriptor or "effort_mode" in descriptor:
            key += (descriptor.get("editor_mode"),descriptor.get("effort_mode"))
        stats = groups.setdefault(key,Counter())
        stats["manifests"] += 1
        stats["rows"] += len(features)
        if suppressed:
            stats["stage_suppressed_manifests"] += 1
        stats["focused_rows"] += sum(f.get("objective_focused") is True for f in features)
        stats["verification_rows"] += sum(f.get("resource_kind") == "verification" for f in features)
        if mode == "relational":
            for key in ("signature_relations","verification_relations"):
                stats[key+"_observed_rows"] += sum(type(f.get(key)) is int for f in features)
                stats[key+"_positive_rows"] += sum(type(f.get(key)) is int and f[key] > 0 for f in features)
        if mode == "coverage":
            for field in ("coverage_mission_terms", "coverage_objective_terms"):
                stats[field+"_observed_rows"] += sum(type(f.get(field)) is int for f in features)
                stats[field+"_sum"] += sum(f[field] for f in features if type(f.get(field)) is int)
        tokens = manifest.get("catalogue_tokens")
        if type(tokens) is int and tokens >= 0:
            stats["catalogue_tokens"] += tokens
            stats["token_observations"] += 1


def count_denial_diagnostics(row, groups):
    """Count only observed typed events, never infer authority from a missing trace."""
    key = tuple(row.get(k) for k in ("model","case","architecture","placement")) + (
        row.get("harness_descriptor",{}).get("catalogue_ranking"),)
    for dimension in ("editor_mode","effort_mode"):
        if row.get("harness_descriptor",{}).get(dimension):
            key += (row["harness_descriptor"][dimension],)
    stats = groups.setdefault(key, Counter())
    stats["trials"] += 1
    for stage in row.get("stages",[]):
        if "events" not in stage:
            continue
        stats["observed_stages"] += 1
        denials = [e for e in stage["events"] if e.get("kind") == "jekToolDenied"]
        for i,event in enumerate(denials):
            if event.get("error_kind") == "ekSecurity":
                kind = "security_denials"
            elif event.get("denial_stage") == "argument_contract" and "path_representation" in (event.get("contract_categories") or []):
                kind = "locator_contract_denials"
            elif event.get("denial_stage") == "argument_contract":
                kind = "other_contract_denials"
            else:
                kind = "other_denials"
            stats[kind] += 1
            if i == 0: stats["first_" + kind] += 1


def count_repair_trajectory(row, groups):
    """Observed repair navigation, not causal credit or a substitute oracle.
    Target path aliases are usable only when the verified first catalogue
    rank identifies a row in that same manifest; omit/hidden arms have no
    such target label. Missing trace or alias never means a failed action.
    """
    key = tuple(row.get(k) for k in ("model","case","architecture","placement")) + (
        row.get("harness_descriptor",{}).get("catalogue_ranking"),)
    for dimension in ("editor_mode","effort_mode"):
        if row.get("harness_descriptor",{}).get(dimension):
            key += (row["harness_descriptor"][dimension],)
    for stage in row.get("stages",[]):
        labels = stage.get("labels") or {}
        if type(labels.get("repair_hidden_pass")) is not bool:
            continue
        stats = groups.setdefault(key,Counter())
        stats["repair_outcomes_observed"] += 1
        stats["hidden_pass"] += int(labels["repair_hidden_pass"])
        stats["strict_pass"] += int(labels.get("strict_exact") is True)
        stats["verified_final"] += int(labels.get("repair_agent_verified_final") is True)
        stats["hidden_without_strict"] += int(labels["repair_hidden_pass"] is True and labels.get("strict_exact") is False)
        stats["verified_without_strict"] += int(labels.get("repair_agent_verified_final") is True and labels.get("strict_exact") is False)
        diag = labels.get("repair_target_diagnostics")
        if isinstance(diag, dict):
            stats["target_diagnostic_trials"] += 1
            for name in ("exact", "missing_final_lf_only", "other"):
                stats["targets_"+name] += diag[name]
        events = stage.get("events")
        if not isinstance(events,list) or not events:
            continue
        stats["trace_observed"] += 1
        for e in events:
            if e.get("kind") != "jekPolicyDecision": continue
            policy = e.get("policy")
            if policy == "nimagent/effort/1":
                reason = allowed(e.get("policy_reason"), {"read_no_progress","tool_batch_limit","authority_denied","unresolved"}, "unobserved")
                stats["effort_event_"+reason] += 1
            if policy == "nimagent/finalization/1":
                reason = allowed(e.get("policy_reason"), {"host_ready","step_limit","inference_limit","post_limit","tool_limit",
                    "tool_batch_limit","read_stagnation","structured_validation_retry","unexpected_tool_call"}, "unobserved")
                stats["finalization_event_"+reason] += 1
                if e.get("toolsWithheld") is True:
                    stats["finalization_withheld_turns"] += 1
                    mode = allowed(e.get("finalization_mode"), {"none","answer","budget_report"}, "unobserved")
                    stats["finalization_mode_"+mode] += 1
        requested = [e for e in events if e.get("kind") == "jekToolRequested"]
        first = allowed(requested[0].get("tool"), TOOLS, "other_tool") if requested else "none"
        stats["first_tool_"+first] += 1
        stats["logical_result_observed"] += sum(e.get("tool_result_observation") in {"failed","succeeded"}
            for e in events if e.get("kind") == "jekToolCompleted")
        stats["logical_failures"] += sum(e.get("tool_result_observation") == "failed"
            for e in events if e.get("kind") == "jekToolCompleted")
        actions = stage.get("repair_actions")
        if not isinstance(actions,list):
            continue
        stats["action_receipts_observed"] += 1
        # Tie a successful final-edition verification to its settled tool event.
        # Missing or ambiguous joins are not evidence of no further requests.
        final_verifications = [a for a in actions if a.get("kind") == "verify"
            and a.get("passed") is True and a.get("final_snapshot_match") is True]
        if final_verifications:
            action = final_verifications[-1].get("action")
            joined = [i for i,e in enumerate(events) if action is not None and
                      e.get("action") == action and e.get("kind") == "jekToolCompleted"]
            if len(joined) == 1:
                after = [e for e in events[joined[0]+1:] if e.get("kind") == "jekToolRequested"]
                stats["final_verify_trace_joined"] += 1
                stats["requests_after_final_verify"] += len(after)
                stats["trials_with_requests_after_final_verify"] += bool(after)
                for event in after:
                    stats["after_verify_"+allowed(event.get("tool"),TOOLS,"other_tool")] += 1
        reads = [a for a in actions if a.get("kind") == "read"]
        edits = [a for a in actions if a.get("kind") == "edit"]
        stats["reads"] += len(reads)
        stats["edits"] += len(edits)
        stats["with_edit"] += int(bool(edits))
        stats["with_passing_verify"] += int(any(a.get("kind") == "verify" and a.get("passed") is True for a in actions))
        def positive(x):
            return type(x) is int and x > 0
        exact = [tuple(a.get(k) for k in ("path","revision","start_line","end_line")) for a in reads]
        exact = [r for r in exact if all(positive(v) for v in r) and r[2] <= r[3]]
        for a in reads:
            if type(a.get("anchor_count")) is int:
                stats["anchor_read_observations"] += 1
                stats["anchors_returned"] += a["anchor_count"]
        for a in edits:
            if a.get("strategy") in {"exact","patch","hashline"}:
                stats["edit_" + a["strategy"]] += 1
        stats["exact_read_observations"] += len(exact)
        stats["exact_repeated_reads"] += len(exact)-len(set(exact))
        rank = stage.get("first_target_rank")
        manifest = next((m for m in row.get("context_manifests",[]) if m.get("stage") == stage.get("stage")),None)
        if not manifest or manifest.get("layout_status") != "admitted":
            continue
        rows = manifest.get("catalogue_rows",[])
        if not positive(rank) or rank > len(rows) or stage.get("first_catalogue_rows") != len(rows):
            continue
        target = rows[rank-1].get("path")
        if not positive(target):
            continue
        stats["initial_target_observed"] += 1
        stats["initial_target_rank_sum"] += rank
        if reads and positive(reads[0].get("path")):
            stats["first_read_target_comparable"] += 1
            stats["first_read_target"] += int(reads[0]["path"] == target)
        if any(a.get("path") == target for a in reads):
            stats["target_read_comparable"] += 1
            stats["target_read_any"] += 1
        elif all(positive(a.get("path")) for a in reads):
            stats["target_read_comparable"] += 1
        if edits and positive(edits[0].get("path")):
            stats["first_edit_target_comparable"] += 1
            stats["first_edit_target"] += int(edits[0]["path"] == target)


def harness_structure_index(plan, records, output):
    """Depth-two normalized graph dictionary; no private journal must be opened."""
    plan_digest = sha256(plan)
    jobs = {job["id"] for job in plan["jobs"]}
    graphs, trials = {}, []
    seen = set()
    for record in records:
        job = record["job_id"]
        if job not in jobs or job in seen or record.get("plan_sha256") != plan_digest:
            raise ValueError("Unverified structural receipt")
        seen.add(job)
        result = {}
        if record.get("result_sha256"):
            path = output / "results" / (job + ".json")
            if file_hash(path) != record["result_sha256"]:
                raise ValueError("Unverified structural result")
            result = json.loads(path.read_bytes())
        topology = graph_observations(result, sha256)
        if topology is not None:
            graphs.update(topology["graphs"])
        trials.append({"trial_id":sha256([plan_digest,job])[:24],
                       "before":topology["configured_before"] if topology is not None else None,
                       "after":topology["configured_after"] if topology is not None else None})
    return {"schema":"nimagent.harness-structure-index/1", "plan_sha256":plan_digest,
            "planned":len(jobs), "received":len(trials),
            "observed":sum(t["before"] is not None for t in trials),
            "graphs":graphs, "trials":trials}


def publish(plan, records, output, report):
    detail = destination(2)
    if detail is None:
        return
    atomic_write(detail / "catalogue-comparison.json", json_bytes(report))
    atomic_write(detail / "catalogue-summary.json", json_bytes(compact_comparison(report)))
    # The same read-only observer can inspect already-running older campaigns.
    from catalogue_performance import observe
    atomic_write(detail / "catalogue-performance.json", json_bytes(observe(output, journals=True, plan=plan, records=records)))
    atomic_write(detail / "harness-structures.json", json_bytes(harness_structure_index(plan, records, output)))
    full = destination(3)
    if full is None:
        return
    jobs = {job["id"]:job for job in plan["jobs"]}
    cells = {cell["id"]: cell for cell in report.get("cells", [])}
    def trace_with_accounting(record):
        row = trace_row(plan,jobs[record["job_id"]],record,output)
        cell = cells.get(record["job_id"], {})
        # Costs come from the physical ledger comparison, not the SDK's usage
        # estimates. Keep unknown/non-settled costs distinct from zero.
        if cell:
            row["metrics"]["accounted_usd_micros"] = (
                integer(cell.get("accounted_usd_micros"))
                if cell.get("usage_complete") is True and cell.get("status") == row["status"]
                else None)
        return row
    rows = (trace_with_accounting(r) for r in records)
    target = full / "catalogue-trajectories.jsonl.gz"
    paired_rows = []
    # Aggregate only already sanitized per-trial observations as they stream;
    # depth two alone does not invent a declaration/selection label.
    from context_policy_learning import evaluate_inventory_choices, evaluate_declaration_choices
    inventory_total = Counter(evaluate_inventory_choices([]))
    declaration_total = Counter(evaluate_declaration_choices([]))
    navigation_groups = {}
    cycle_groups = {}
    objective_groups = {}
    denial_groups = {}
    repair_groups = {}
    decision_groups, decision_coverage = {}, Counter()
    fd, temporary = tempfile.mkstemp(prefix=".proof-",dir=full)
    try:
        with os.fdopen(fd,"wb") as stream:
            with gzip.GzipFile(fileobj=stream,mode="wb",mtime=0,filename="") as zipped:
                for row in rows:
                    zipped.write(json_bytes(row)+b"\n")
                    inventory = evaluate_inventory_choices([row])
                    declarations = evaluate_declaration_choices([row])
                    inventory_total.update(inventory)
                    declaration_total.update(declarations)
                    if inventory["observed_choices"] or declarations["observed_choices"]:
                        key = tuple(row.get(k) for k in ("provider","model","model_digest","case",
                            "architecture","harness_fingerprint","placement"))
                        group = navigation_groups.setdefault(key,(Counter(),Counter()))
                        group[0].update(inventory)
                        group[1].update(declarations)
                    count_cycle_projection(row,cycle_groups)
                    count_objective_projection(row,objective_groups)
                    count_denial_diagnostics(row,denial_groups)
                    count_repair_trajectory(row,repair_groups)
                    count_decision_row(row, decision_groups, decision_coverage)
                    # Keep only the existing safe fields needed for the plan
                    # join. Do not retain potentially large trace event arrays.
                    paired_rows.append({**{k:row[k] for k in (
                        "schema","plan_sha256","sdk_sha","trial_id","provider","model","model_digest",
                        "case","architecture","harness_sha","harness_descriptor","harness_fingerprint",
                        "repetition","repetition_family","repetition_fold","placement","status","labels")},
                        "stages":[{"stage":s.get("stage"), "attempted":s.get("attempted"),
                            "labels":{k:s.get("labels",{}).get(k) for k in ("strict_exact","recoverable_exact")}}
                            for s in row["stages"]]})
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary,target)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)
    atomic_write(detail / "catalogue-navigation-diagnostics.json", json_bytes({
        "schema":"nimagent.catalogue-navigation-diagnostics/1",
        "plan_sha256":sha256(plan), "sdk_sha":plan.get("sdk_sha"),
        "evaluation":"observed_stable_choice_sets_only",
        "inventory":dict(inventory_total), "declarations":dict(declaration_total),
        "by_configuration":[{**dict(zip(("provider","model","model_digest","case",
            "architecture","harness_fingerprint","placement"),key)),
            "inventory":dict(group[0]),"declarations":dict(group[1])}
            for key,group in sorted(navigation_groups.items(),key=lambda x:str(x[0]))],
        "cycle_projection":[{**dict(zip(("model","case","architecture","placement","cycle_stage","editor_mode","effort_mode"),key)),
            **dict(stats)} for key,stats in sorted(cycle_groups.items(),key=lambda x:str(x[0]))],
        "objective_projection":[{**dict(zip(("model","case","architecture","placement","catalogue_ranking",
            "cycle_stage","objective_origin","editor_mode","effort_mode"),key)), **dict(stats)}
            for key,stats in sorted(objective_groups.items(),key=lambda x:str(x[0]))],
        "denial_diagnostics":[{**dict(zip(("model","case","architecture","placement","catalogue_ranking","editor_mode","effort_mode"),key)),
            **dict(stats)} for key,stats in sorted(denial_groups.items(),key=lambda x:str(x[0]))],
        "repair_navigation":[{**dict(zip(("model","case","architecture","placement","catalogue_ranking","editor_mode","effort_mode"),key)),
            **dict(stats)} for key,stats in sorted(repair_groups.items(),key=lambda x:str(x[0]))],
        "deployment":"shadow_only"}))
    atomic_write(detail / "catalogue-decision-diagnostics.json", json_bytes(
        decision_report(sha256(plan), plan.get("sdk_sha"), decision_groups, decision_coverage)))
    if report.get("protocol") == "nimagent-catalogue-comparison/1":
        from catalogue_tradeoffs import compare, SCHEMA
        try:
            tradeoffs = compare(paired_rows,report)
        except (ValueError, KeyError, TypeError):
            # An independently published projection remains available for
            # diagnosis; never manufacture a comparison on invalid evidence.
            tradeoffs = {"schema":SCHEMA,"status":"unavailable","reason":"incompatible_matched_evidence",
                         "deployment":"shadow_only","plan_sha256":report.get("plan_sha256")}
        tradeoff_bytes = json_bytes(tradeoffs)
        atomic_write(detail / "catalogue-tradeoffs.json",tradeoff_bytes)
        # Reuse the already verified matched aggregates. No additional trace
        # retention or provider calls, and a failure never hides the source.
        from catalogue_family_transfer import transfer, SCHEMA as TRANSFER_SCHEMA
        transfer_sha = hashlib.sha256(tradeoff_bytes).hexdigest()
        try:
            family_transfer = transfer(tradeoffs, transfer_sha)
        except (ValueError, KeyError, TypeError):
            family_transfer = {"schema":TRANSFER_SCHEMA,"status":"unavailable",
                "reason":"incompatible_matched_evidence","deployment":"shadow_only",
                "plan_sha256":report.get("plan_sha256"),"tradeoffs_sha256":transfer_sha}
        atomic_write(detail / "catalogue-family-transfer.json",json_bytes(family_transfer))
        from catalogue_trajectory_contrasts import compare as compare_trajectories, SCHEMA as TRAJECTORY_SCHEMA
        try:
            trajectories = compare_trajectories(paired_rows,report)
        except (ValueError, KeyError, TypeError):
            trajectories = {"schema":TRAJECTORY_SCHEMA,"status":"unavailable",
                "reason":"incompatible_matched_evidence","deployment":"shadow_only",
                "plan_sha256":report.get("plan_sha256")}
        atomic_write(detail / "catalogue-trajectory-contrasts.json",json_bytes(trajectories))

def publish_diagnostic(diagnostic):
    detail = destination(2)
    if detail is not None:
        atomic_write(detail / "catalogue-diagnostic.json", json_bytes(diagnostic))

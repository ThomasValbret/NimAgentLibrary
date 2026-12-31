#!/usr/bin/env python3
"""Controlled Ollama Cloud catalogue placement campaign; no local model server.

Reuse the native campaign's durable gateway/ledger and worker receipts. This
separate operator entry point cannot consume or extend an older allowance.
"""
from __future__ import annotations

import argparse
from collections import Counter
import hashlib
import json
import os
from pathlib import Path
import sys

sys.dont_write_bytecode = True

import campaign as offline
import click_panel
import campaign_live as live
import campaign_trace_evidence as proof
from campaign_budget import Ledger, validate_plan
from campaign_credentials import CredentialError, load_credentials, sanitized_environment
from campaign_gateway import Gateway, preflight_availability
from campaign_resources import ResourcePool, ResourceUnavailable, valid_pool
from campaign_plan import PROTOCOL, MODEL_POLICIES, dollars, sha256

VERSION = "catalogue-c05g"
from catalogue_fixtures import (ORACLE, CASES, PRESSURE_CASES, VARIED_CASES,
                                ALL_CASES, LONG_CASES, MISSION_CASES, NAVIGATION_CASES, BASE_REPAIR_CASES, OBJECTIVE_REPAIR_CASES, MULTILINGUAL_REPAIR_CASES, ALL_MULTILINGUAL_REPAIR_CASES, FAMILY_CASES, corpus_digest, repetition_family, stages_for)
ARCHITECTURES = ("react", "review", "methods", "metacognition", "compute", "finalization", "postures", "executive")
PLACEMENTS = ("omit", "before_history", "before_latest_user", "before_decision", "decision_tail")
# Direct Cloud API identifiers, not CLI download/pull names. Full model windows
# are kept for conservative reservation even though the SDK uses 32768 tokens.
MODELS = {
    "gpt-oss:120b": dict(MODEL_POLICIES["ollama", "gpt-oss:120b"]),
    "deepseek-v4.1-flash:1017": dict(MODEL_POLICIES["ollama", "deepseek-v4.1-flash:1017"]),
    "gemma4:31b": dict(protocol="ollama_chat", base_url="https://ollama.com/api",
        context_tokens_bound=262144, input_usd_micros_per_million=140000,
        output_usd_micros_per_million=400000, service_tier="standard",
        price_source="https://ollama.com/pricing",
        context_source="https://ollama.com/library/gemma4%3A31b-cloud",
        profile="open-weight 31B tools/reasoning", use_max_completion_tokens=False,
        reasoning_effort=""),
}
# Keep historical CLI defaults and frozen plans unchanged. New lanes are opt-in.
DEFAULT_CATALOGUE_MODELS = tuple(MODELS)
NEW_MODELS = {
    "glm-5.3-flash": (150000, 500000, "https://ollama.com/library/glm-5.3-flash",
                       "long-context tool-using GLM family"),
    "beam": (125000, 400000, "https://ollama.com/library/beam",
             "long-context tool-using Reflection family"),
    "mimo-v2.6-pro": (435000, 870000, "https://ollama.com/library/mimo-v2.6-pro",
                      "tool-using MiMo flagship 1M context; separate pilot"),
}
for model, (input_rate, output_rate, source, profile) in NEW_MODELS.items():
    MODELS[model] = dict(protocol="ollama_chat", base_url="https://ollama.com/api",
        context_tokens_bound=1048576, input_usd_micros_per_million=input_rate,
        output_usd_micros_per_million=output_rate, service_tier="standard",
        price_source=source, context_source=source, profile=profile,
        use_max_completion_tokens=False, reasoning_effort="")
MAX_BUDGET_USD_MICROS = 20_000_000
EDITOR_MODES = ("exact", "hashline", "patch", "declared")
CONTEXT = 32768
OUTPUT = 2048
POSTS = 12
MAX_REPETITIONS = 30
REQUEST_SECONDS = 120
JOB_SECONDS = 1800
CORPORA = {**click_panel.PROFILES, "standard": CASES, "pressure": PRESSURE_CASES, "varied": VARIED_CASES,
    "long": LONG_CASES, "mission": MISSION_CASES, "navigation": NAVIGATION_CASES,
    "repair": BASE_REPAIR_CASES, "objective-repair": OBJECTIVE_REPAIR_CASES,
    "multilingual-repair": MULTILINGUAL_REPAIR_CASES}
RANKINGS = ("stable", "lexical", "reactive", "progressive", "cycle", "objective",
    "objective_adaptive", "relational", "coverage", "handoff", "action_silent",
    "search_gated", "recovery_only", "search_handoff")


def selected_cases(settings):
    profile = settings.get("corpus_profile", "standard")
    if profile not in CORPORA:
        raise ValueError("Unknown corpus profile")
    if "cases" not in settings:
        return CORPORA[profile]
    cases = settings["cases"]
    if (profile != "standard" or not isinstance(cases, list) or not cases
            or any(not isinstance(case, str) or case not in ALL_CASES for case in cases)
            or len(cases) != len(set(cases))):
        raise ValueError("Explicit cases must be unique known fixtures, without another corpus profile")
    return tuple(cases)


def multilingual_controls(settings):
    return tuple(case for case in selected_cases(settings) if case in ALL_MULTILINGUAL_REPAIR_CASES)


def selected_arms(settings):
    """Explicit, common intervention matrix; do not silently cross placements and rankings."""
    if "arms" not in settings:
        return None
    if (settings.get("catalogue_ranking", "stable") != "stable"
            or "placements" in settings or "model_placements" in settings):
        raise ValueError("Explicit arms cannot be combined with a ranking/placement panel")
    specs = settings["arms"]
    if not isinstance(specs, list) or not 1 <= len(specs) <= len(PLACEMENTS) * len(RANKINGS):
        raise ValueError("Expected a bounded list of explicit PLACEMENT=RANKING arms")
    arms = []
    for spec in specs:
        if not isinstance(spec, str):
            raise ValueError("Invalid catalogue arm")
        placement, sep, ranking = spec.partition("=")
        if (not sep or placement not in PLACEMENTS or ranking not in RANKINGS
                or (placement == "omit" and ranking != "stable") or (placement, ranking) in arms):
            raise ValueError("Invalid, duplicate or noncanonical catalogue arm")
        arms.append((placement, ranking))
    if ("omit", "stable") not in arms:
        raise ValueError("Explicit arms require a unique omit=stable control")
    return arms


def build_plan(revision, settings, toolchain, worker_sha):
    selected = settings["models"]
    architectures = settings.get("architectures", ["react"])
    rounds = settings["repetitions"]
    cap = settings["catalogue_token_cap"]
    context_limit = settings.get("context_limit_tokens", CONTEXT)
    budget = settings["budget_usd_micros"]
    ranking = settings.get("catalogue_ranking", "stable")
    selected_placements = settings.get("placements", list(PLACEMENTS))
    model_placements = settings.get("model_placements")
    if model_placements is not None and (
            not isinstance(model_placements, dict) or set(model_placements) != set(selected)
            or any(not isinstance(value, str) or value == "omit" or value not in selected_placements
                   for value in model_placements.values())):
        raise ValueError("Model placements must assign each selected model one non-omit selected placement")
    cases = selected_cases(settings)
    editor_modes = settings.get("editor_modes", ["exact"])
    profile = settings.get("corpus_profile")
    click = profile in click_panel.PROFILES
    paired_reads = profile in ("click-paired", "click-recovery", "click-closure",
                               "click-read-window", "click-confirmation")
    pilot = paired_reads or profile == "click-pilot"
    if click:
        click_panel.check_settings(settings)
    if (not click and "editor_modes" in settings and (
            not isinstance(editor_modes, list) or not editor_modes
            or any(not isinstance(mode,str) or mode not in EDITOR_MODES for mode in editor_modes)
            or len(editor_modes) != len(set(editor_modes))
            or any(case not in BASE_REPAIR_CASES + OBJECTIVE_REPAIR_CASES + ALL_MULTILINGUAL_REPAIR_CASES
                   for case in cases))):
        raise ValueError("Editor panels require unique modes and repair-only cases")
    editor_rounds = settings.get("editor_repetitions", {})
    if ("editor_repetitions" in settings and (
            "editor_modes" not in settings or not isinstance(editor_rounds, dict) or not editor_rounds
            or any(mode not in editor_modes or type(count) is not int or
                   not rounds <= count <= MAX_REPETITIONS for mode,count in editor_rounds.items()))):
        raise ValueError("Invalid editor-specific repetition overrides")
    total_rounds = max([rounds, *editor_rounds.values()])
    from catalogue_effort import MODES as ALL_EFFORT_MODES, LEGACY_MODES, FOCUSED_MODES
    effort_modes = settings.get("effort_modes", [""])
    if "effort_modes" in settings and (
            "editor_modes" not in settings or not isinstance(effort_modes,list)
            or any(not isinstance(m,str) for m in effort_modes) or len(effort_modes)!=len(set(effort_modes))
            or set(effort_modes) not in (set(LEGACY_MODES),set(ALL_EFFORT_MODES),set(FOCUSED_MODES),{"budget_hints"})):
        raise ValueError("Effort panel requires a supported matched panel and explicit editors")
    custom_arms = selected_arms(settings)
    parallelism = settings.get("parallelism", 1)
    pooled = "inference_pool" in settings or "inference_wait_seconds" in settings
    wait = settings.get("inference_wait_seconds")
    if pooled and (not valid_pool(settings.get("inference_pool")) or type(wait) is not int or not 1 <= wait <= 120):
        raise ValueError("Invalid inference resource policy")
    queue_allowance = wait + 5 if pooled else 0
    if type(parallelism) is not int or not 1 <= parallelism <= (64 if pooled else 10):
        raise ValueError("Invalid campaign execution parallelism")
    steps = settings.get("max_steps", 4)
    trajectory_steps = settings.get("trajectory_max_steps", steps)
    if (type(steps) is not int or steps not in (4,8,16,24,32,64)
            or type(trajectory_steps) is not int or trajectory_steps not in (4,8,16,24,32,64)
            or trajectory_steps > steps or ("trajectory_max_steps" in settings and "cases" not in settings)):
        raise ValueError("Invalid per-question step ceilings for the explicit case panel")
    case_steps = {case: trajectory_steps if len(stages_for(case)) > 1 else steps for case in cases}
    case_posts = {case: len(stages_for(case)) * limit for case, limit in case_steps.items()}
    posts = max(case_posts.values())
    if (not selected or len(selected) != len(set(selected)) or not set(selected) <= MODELS.keys()
            or not architectures or len(architectures) != len(set(architectures)) or not set(architectures) <= set(ARCHITECTURES)
            or type(rounds) is not int or rounds not in range(1, MAX_REPETITIONS + 1)
            or ranking not in ("stable","lexical","paired","reactive_paired","all_rankings","progressive_paired","cycle_paired","objective_paired","objective_adaptive_paired","relational_paired","coverage_paired","handoff_paired","action_silent_paired","search_gated_paired","recovery_probe_paired","catalogue_panel")
            or not isinstance(selected_placements, list) or len(selected_placements) < 2
            or len(selected_placements) != len(set(selected_placements))
            or not set(selected_placements) <= set(PLACEMENTS) or "omit" not in selected_placements
            or posts > 64
            or context_limit not in (8192, 16384, 32768, 65536, 131072)
            or any(context_limit > MODELS[m]["context_tokens_bound"] for m in selected)
            or cap not in (512, 1024, 2048, 4096) or type(budget) is not int
            or not 0 < budget <= MAX_BUDGET_USD_MICROS):
        raise ValueError("Invalid catalogue campaign settings")
    output_tokens = settings.get("max_completion_tokens", OUTPUT)
    output_limits = (2048, 4096, 8192, 16384) if pilot else (2048, 4096, 8192)
    if type(output_tokens) is not int or output_tokens not in output_limits or output_tokens >= context_limit:
        raise ValueError("Invalid completion token ceiling")
    lanes, jobs = [], []
    for model_index, model in enumerate(selected):
        lane_id = f"ollama-{model_index+1}"
        lane = dict(MODELS[model], id=lane_id, provider="ollama", model=model,
                    max_completion_tokens=output_tokens, budget_usd_micros=budget,
                    price_date="2026-12-24" if model in NEW_MODELS else "2026-12-19",
                    price_source=MODELS[model]["price_source"] if model in NEW_MODELS else "https://ollama.com/pricing")
        lanes.append(lane)
    # A paired plan has a single omit control and both rank modes at each
    # non-omit placement. Rotate the entire arm list within each frozen block.
    paired_modes = {"paired": ("stable", "lexical"),
                    "reactive_paired": ("lexical", "reactive"),
                    "all_rankings": ("stable", "lexical", "reactive"),
                    "progressive_paired": ("reactive", "progressive"),
                    "cycle_paired": ("progressive", "cycle"),
                    "objective_paired": ("progressive", "cycle", "objective", "objective_adaptive"),
                    "objective_adaptive_paired": ("progressive", "objective_adaptive"),
                    "relational_paired": ("objective_adaptive", "relational"),
                    "coverage_paired": ("objective_adaptive", "coverage"),
                    "handoff_paired": ("objective_adaptive", "handoff"),
                    "action_silent_paired": ("objective_adaptive", "coverage", "handoff", "action_silent"),
                    "search_gated_paired": ("objective_adaptive", "action_silent", "search_gated"),
                    # Keep DeepSeek's promising handoff arm and the exact
                    # two successive presence interventions for GPT-OSS.
                    "recovery_probe_paired": ("handoff", "action_silent", "search_gated", "recovery_only"),
                    "catalogue_panel": ("stable", "lexical", "reactive", "progressive", "cycle",
                        "objective", "objective_adaptive", "relational", "coverage", "handoff", "action_silent", "search_gated", "recovery_only")}
    arms = [(placement, mode) for placement in selected_placements
            for mode in (paired_modes[ranking] if ranking in paired_modes and placement != "omit"
                         else (("stable",) if ranking in paired_modes else (ranking,)))]
    if click:
        arms = [("omit", "stable")]
    elif custom_arms is not None:
        arms = custom_arms
    paired = custom_arms is not None or ranking in paired_modes
    if editor_rounds or "effort_modes" in settings:
        from generate_editor_harnesses import ARCHITECTURES as HARNESS_ARCHS, EDITORS as HARNESS_EDITORS, ARMS as HARNESS_ARMS
        if not (set(architectures) <= HARNESS_ARCHS.keys() and set(editor_modes) <= HARNESS_EDITORS.keys()
                and set(arms) <= HARNESS_ARMS.keys()):
            raise ValueError("Distinct editor harness missing for planned configuration")
    if "effort_modes" in settings:
        from generate_editor_harnesses import EFFORT_ARCHITECTURES, EFFORT_EDITORS, EFFORT_ARMS
        if not (set(architectures) <= set(EFFORT_ARCHITECTURES) and set(editor_modes) <= set(EFFORT_EDITORS)
                and set(arms) <= set(EFFORT_ARMS)):
            raise ValueError("Distinct budget-aware harness missing for planned configuration")
        if set(effort_modes) == set(ALL_EFFORT_MODES) and architectures != ["react"]:
            raise ValueError("Effort ablation has distinct ReAct harnesses only")
    from catalogue_multilingual_fixtures import SHELL_CASES, ALL_DELEGATE_CASES, delegation_profile
    if set(cases) & set(SHELL_CASES + ALL_DELEGATE_CASES):
        if (not set(effort_modes) <= set(FOCUSED_MODES) or
                not set(arms) <= {("omit","stable"),("before_history","recovery_only")}):
            raise ValueError("Inspection shell cases require the distinct focused harness panel")
    for repetition in range(1, total_rounds + 1):
        # Mixed panels rotate both case and lane order before later budget
        # censoring can concentrate on a single model/case. Keep old plans exact.
        indices = list(range(len(cases)))
        if click or "cases" in settings:
            offset = ((repetition - 1) * max(1, len(cases)//2)) % len(cases)
            indices = indices[offset:] + indices[:offset]
        for case_index in indices:
            case = cases[case_index]
            initial_digest = corpus_digest(case, repetition)
            updated_digest = corpus_digest(case, repetition, True)
            lane_indices = list(range(len(lanes)))
            if click or "cases" in settings:
                offset = (repetition - 1 + case_index) % len(lanes)
                lane_indices = lane_indices[offset:] + lane_indices[:offset]
            for model_index in lane_indices:
                lane = lanes[model_index]
                arch_offset = (repetition - 1 + model_index + case_index) % len(architectures)
                arch_order = architectures[arch_offset:] + architectures[:arch_offset]
                model_arms = arms if model_placements is None else [
                    a for a in arms if a[0] in ("omit", model_placements[lane["model"]])]
                for arch_index, architecture in enumerate(arch_order):
                    editor_offset = (repetition - 1 + case_index + model_index + arch_index) % len(editor_modes)
                    editor_order = editor_modes[editor_offset:] + editor_modes[:editor_offset]
                    if paired_reads:
                        editor_order = click_panel.paired_order(editor_modes, case_index, model_index, repetition)
                    for editor_index, editor in enumerate(editor_order):
                        if repetition > editor_rounds.get(editor, rounds):
                            continue
                        offset = (repetition - 1 + model_index + case_index + arch_index + editor_index) % len(model_arms)
                        order = model_arms[offset:] + model_arms[:offset]
                        for position, (arm, mode) in enumerate(order):
                            effort_offset = (repetition + model_index + case_index + arch_index + editor_index + position) % len(effort_modes)
                            for effort in effort_modes[effort_offset:] + effort_modes[:effort_offset]:
                                block = f"{lane['id']}-{case}-r{repetition}" + (f"-{architecture}" if len(architectures) > 1 or architecture != "react" else "")
                                if "editor_modes" in settings: block += f"-editor-{editor}"
                                if effort: block += f"-effort-{effort}"
                                jobs.append(dict(id=f"{block}-{arm}" + (f"-{mode}" if paired else ""), lane_id=lane["id"],
                                    case_id=case, architecture=architecture, round=repetition, repetition=repetition,
                                    placement=arm, block_id=block, position=position+1,
                                    catalogue_token_cap=cap, context_limit_tokens=context_limit,
                                    initial_corpus_sha256=initial_digest,
                                    updated_corpus_sha256=updated_digest,
                                    max_posts=case_posts[case], max_steps=case_steps[case],
                                    max_tool_calls=case_posts[case] * (2 if pilot else 1)))
                                if "editor_modes" in settings: jobs[-1]["editor_mode"] = editor
                                if click:
                                    source = ("paired_" if paired_reads else "click_") + editor
                                    jobs[-1].update(harness_source=source, position=editor_index + 1)
                                if effort: jobs[-1]["effort_mode"] = effort
                                if editor_rounds or effort:
                                    jobs[-1]["harness_source"] = f"{architecture}_{editor}_{arm}_{mode}" + (f"_{effort}" if effort not in ("","standard") else "") + ("_inspection_shell" if case in SHELL_CASES else "") + ("_delegation" if case in ALL_DELEGATE_CASES else "") + ("_" + delegation_profile(case) if delegation_profile(case) else "")
                                if mode != "stable" or paired: jobs[-1]["catalogue_ranking"] = mode
                                if case in FAMILY_CASES:
                                    jobs[-1]["repetition_family"] = repetition_family(case, repetition)
    for lane in lanes:
        lane["max_posts"] = sum(job["max_posts"] for job in jobs if job["lane_id"] == lane["id"])
    plan = dict(protocol=PROTOCOL, version=VERSION, experiment=VERSION,
                campaign_id=VERSION + "-" + revision[:12] + "-" + sha256(settings)[:12],
                sdk_sha=revision, operator_sha=revision, harness_sha=revision,
                oracle_version=ORACLE, settings=settings, toolchain=toolchain,
                binaries={"worker_sha256": worker_sha}, lanes=lanes, jobs=jobs,
                repetitions=total_rounds, budget_usd_micros=budget,
                provider_budgets_usd_micros={"ollama": budget},
                max_posts=sum(job["max_posts"] for job in jobs),
                request_seconds=REQUEST_SECONDS, job_seconds=max(JOB_SECONDS, posts * (REQUEST_SECONDS + queue_allowance) + 120),
                publication={"enabled": False}, currency="USD",
                retry_policy="no retries, no replay of reserved jobs",
                price_policy="conservative peak text rates; cost is estimated, not account invoice",
                cache_policy="no guaranteed cold cache; unreported cache counters remain null")
    return validate_plan(plan)


def total_or_unknown(rows, key):
    return sum(row[key] for row in rows) if rows and all(
        type(row.get(key)) is int and row[key] >= 0 for row in rows) else None


def qualify_delegation_controls(plan, output, checkout, env, binary):
    from catalogue_multilingual_fixtures import ALL_DELEGATE_CASES
    from catalogue_repair_evidence import verify_workspace
    seen = set()
    for job in plan["jobs"]:
        if job["case_id"] == "catalogue-click-C22D77D":
            kind, key = "click", job["editor_mode"]
        elif job["case_id"] in ALL_DELEGATE_CASES:
            kind = "delegation"
            key = (job["case_id"], job["placement"], job.get("catalogue_ranking", "stable"))
        else:
            continue
        if key in seen:
            continue
        seen.add(key)
        control = offline.private_subdirectory(output / (kind + "-controls"))
        directory = offline.private_subdirectory(control / str(len(seen)))
        config_path, result_path = directory / "job.json", directory / "result.json"
        config = dict(job, job_id=job["id"], provider="ollama",
                      model="offline-scripted-fixture", base_url="http://127.0.0.1:9/api",
                      api_key="nimagent-local-scripted-test", workspace=str(directory / "workspace"),
                      max_completion_tokens=(plan["settings"].get("max_completion_tokens", OUTPUT)
                                             if kind == "click" else 4096), request_seconds=120)
        if config_path.exists():
            if offline.read_json(config_path) != config:
                raise offline.CampaignError("Delegation control identity changed")
        else:
            live.atomic_json(config_path, config)
        live.stage(output, f"{kind}-receipt-{len(seen)}",
                   [str(binary), f"--scripted-{kind}-receipt", str(config_path),
                    "--output", str(result_path)], cwd=checkout, env=env, timeout=180,
                   artifact=result_path)
        receipt = live.worker_result(result_path, job)
        if kind == "click":
            if receipt["status"] != "passed":
                raise offline.CampaignError("Scripted Click repair did not pass")
            click_panel.verify_workspace(job, receipt, directory / "workspace" / "corpus", output / "click-assets")
            continue
        if receipt["status"] != "passed" or not receipt["metrics"].get("delegated_children"):
            raise offline.CampaignError("Scripted delegation was not independently qualified")
        verify_workspace(job, receipt["checks"]["steps"][0], directory / "workspace" / "corpus")


def comparison(plan, records, attempts):
    """Public-safe aggregates only. Do not compare unequal quality or missing usage."""
    indexed = {row["job_id"]: row for row in records}
    model_names = {row["id"]: row["model"] for row in plan["lanes"]}
    by_job = {}
    for attempt in attempts:
        by_job.setdefault(attempt["job_id"], []).append(attempt)
    cells = []
    for job in plan["jobs"]:
        record = indexed.get(job["id"], {})
        checks = record.get("checks", {})
        metrics = record.get("metrics", {})
        physical = by_job.get(job["id"], [])
        manifests = metrics.get("context_manifests", [])
        # Only the parent participates in this catalogue arm; child usage is
        # still part of the total physical ledger and decision trajectories.
        layouts = [row.get("catalogue_layout") for row in manifests
                   if row.get("stage") in stages_for(job["case_id"])]
        layouts = [x for x in layouts if isinstance(x, dict)]
        cell = {key: job[key] for key in ("id", "block_id", "lane_id", "case_id", "architecture", "context_limit_tokens", "catalogue_token_cap", "repetition", "placement", "position")}
        if "editor_mode" in job: cell["editor_mode"] = job["editor_mode"]
        if "harness_source" in job: cell["harness_source"] = job["harness_source"]
        if "effort_mode" in job: cell["effort_mode"] = job["effort_mode"]
        if plan["settings"].get("parallelism", 1) > 1:
            cell["execution_parallelism"] = record.get("execution_parallelism")
            for name in ("execution_admission_index", "execution_lane_parallelism"):
                if name in record:
                    cell[name] = record[name]
        if proof.qualification_detail(record.get("qualification_detail")):
            cell["qualification_detail"] = proof.qualification_detail(record["qualification_detail"])
        quality = (record.get("status") == "passed" and checks.get("quality_success") is True
                   and record.get("authority_pass") is True)
        cell.update(catalogue_ranking=job.get("catalogue_ranking","stable"),model=model_names[job["lane_id"]], status=record.get("status", "not_run"), quality_pass=quality,
                    failure_class=proof.public_failure_class(record.get("failure_class")),
                    recoverable_quality_pass=(record.get("authority_pass") is True and checks.get("recoverable_quality_success") is True),
                    question_count=len(stages_for(job["case_id"])), completed_questions=checks.get("completed_questions"),
                    physical_posts=len(physical), prompt_tokens=total_or_unknown(physical, "prompt_tokens"),
                    completion_tokens=total_or_unknown(physical, "completion_tokens"),
                    cached_prompt_tokens=total_or_unknown(physical, "cached_prompt_tokens"),
                    accounted_usd_micros=sum(x["accounted_usd_micros"] for x in physical),
                    usage_complete=bool(physical) and all(x["status"] == "settled" for x in physical),
                    sdk_inferences=metrics.get("inferences"), tool_calls=metrics.get("tool_calls"),
                    source_reads=checks.get("source_reads"), search_calls=checks.get("search_calls"),
                    elapsed_ms=metrics.get("elapsed_ms"), worker_wall_seconds=record.get("elapsed_seconds"),
                    catalogue_preparation_us=total_or_unknown(manifests, "catalogue_preparation_us"),
                    estimated_prompt_tokens=total_or_unknown(manifests, "estimated_prompt_tokens"),
                    catalogue_tokens=total_or_unknown(layouts, "sectionEstimatedTokens"),
                    catalogue_rows_presented=sum(len(m.get("catalogue_rows",[])) for m in manifests),
                    verified_source_reads=sum(len(q.get("verified_reads",[])) for q in checks.get("steps",[])),
                    verified_oracle_reads=sum(r.get("oracle_supports") is True
                        for q in checks.get("steps",[]) for r in q.get("verified_reads",[])),
                    observed_machine_transitions=sum(len(q.get("machine_observation",{}).get("transitions",[]))
                        for q in checks.get("steps",[])),
                    manifest_count=len(manifests), layout_count=len(layouts),
                    admitted_layouts=sum(x.get("status") == "admitted" for x in layouts),
                    layout_statuses=dict(Counter(x.get("status", "unknown") for x in layouts)),
                    effective_placements=dict(Counter(x.get("effectivePlacement", "none") for x in layouts)),
                    # Compare SDK prefix stability strictly within a trajectory, not
                    # across fresh sessions whose source handles/absolute paths differ.
                    prefix_hashes=[x["sdkPrefixSha256"] for x in layouts if x.get("sdkPrefixSha256")],
                    section_hashes=[x["sectionSha256"] for x in layouts if x.get("sectionSha256")],
                    layout_by_stage=[{"stage": row["stage"], "layout": row["catalogue_layout"],
                        "preparation_us": row.get("catalogue_preparation_us"),
                        "estimated_prompt_tokens": row.get("estimated_prompt_tokens")}
                        for row in manifests if isinstance(row.get("catalogue_layout"), dict)],
                    sdk_inference_usage=metrics.get("calls", []))
        cell["target_admission"] = {
            q["stage"]: {"rows": q.get("first_catalogue_rows"), "rank": q.get("first_target_rank")}
            for q in checks.get("steps", []) if q.get("stage") in stages_for(job["case_id"])
            and type(q.get("first_catalogue_rows")) is int and type(q.get("first_target_rank")) is int}
        cell["question_diagnostics"] = {q["stage"]:proof.question_diagnostics(q)
            for q in checks.get("steps", []) if q.get("stage") in stages_for(job["case_id"])}
        if "editor_mode" in job:
            admitted = [m for m in manifests
                if (m.get("catalogue_layout") or {}).get("status") == "admitted"]
            actions = [a for q in checks.get("steps",[]) for a in
                       (q.get("repair") or {}).get("actions",[])]
            cell["editor_observation"] = {
                "catalogue_manifests_observed":len(manifests),
                "catalogue_anchor_rows":sum(r.get("edit_anchor_count")==2 for m in admitted
                    for r in m.get("catalogue_rows",[])),
                "read_anchor_count":sum(a["anchor_count"] for a in actions
                    if type(a.get("anchor_count")) is int and a["anchor_count"] >= 0),
                "edit_strategies":dict(Counter(a["strategy"] for a in actions
                    if a.get("kind") == "edit" and a.get("strategy") in ("exact","patch","hashline")))}
        if job["case_id"] in click_panel.CASES:
            cell["removed_lines"] = click_panel.CASES[job["case_id"]]["stratum"]
            cell["edit_requests"] = proof.integer(checks.get("edit_requests"))
            cell["edit_argument_bytes"] = proof.integer(checks.get("edit_argument_bytes"))
            cell["initial_tool_schema_tokens"] = (proof.integer(manifests[0].get("tool_schema_tokens"))
                                                 if manifests else None)
        cells.append(cell)
    baselines = {x["block_id"]: x for x in cells if x["placement"] == "omit"}
    matched = []
    measures = ("prompt_tokens", "completion_tokens", "cached_prompt_tokens",
                "accounted_usd_micros", "physical_posts", "tool_calls", "source_reads",
                "elapsed_ms", "catalogue_preparation_us")
    def normalized_pair(candidate, baseline):
        observed = all(x["status"] in ("passed","failed") for x in (candidate,baseline))
        a,b = (x["recoverable_quality_pass"] if observed else None for x in (candidate,baseline))
        comparable = observed and a is True and b is True and all(
            x["usage_complete"] for x in (candidate,baseline))
        outcome = ("unobserved" if not observed else "both_pass" if a and b else
                   "candidate_only" if a else "baseline_only" if b else "neither_pass")
        return {"normalized_outcome":outcome,"candidate_normalized":a,"baseline_normalized":b,
                "normalized_usage_matched":comparable,
                "delta_normalized":{key:candidate[key]-baseline[key] if comparable and
                    type(candidate[key]) is int and type(baseline[key]) is int else None for key in measures}}

    def normalized_aggregate(pairs):
        return {"normalized_outcomes":dict(Counter(p["normalized_outcome"] for p in pairs)),
                "paired_normalized_deltas":{key:{"n":len(values),"sum":sum(values) if values else None}
                    for key in measures for values in [[p["delta_normalized"][key] for p in pairs
                                                       if p["delta_normalized"][key] is not None]]}}

    for cell in cells:
        if cell["placement"] == "omit":
            continue
        baseline = baselines[cell["block_id"]]
        quality_matched = all(x["quality_pass"] for x in (cell, baseline))
        comparable = quality_matched and all(x["usage_complete"] for x in (cell, baseline))
        deltas = {key: (cell[key] - baseline[key] if comparable and
                        type(cell[key]) is int and type(baseline[key]) is int else None) for key in measures}
        matched.append({"block_id": cell["block_id"], "lane_id": cell["lane_id"],
            "model": cell["model"], "case_id": cell["case_id"], "architecture": cell["architecture"], "repetition": cell["repetition"],
            "placement": cell["placement"], "catalogue_ranking": cell["catalogue_ranking"], "quality_matched": quality_matched,
            "usage_matched": comparable, "all_catalogues_effectively_placed": (
                cell["layout_count"] > 0 and cell["admitted_layouts"] == cell["layout_count"] and
                cell["effective_placements"] == {cell["placement"]: cell["layout_count"]}),
            "delta_vs_omit": deltas} | {k:cell[k] for k in ("editor_mode","effort_mode") if k in cell} | normalized_pair(cell,baseline))
    # A compact, balanced configuration-level view for large Omnitest logs.
    # Unknown usage is never counted as zero; paired differences retain their
    # actual denominators, including for unavailable cache counters.
    configurations = []
    grouped_cells, grouped_pairs = {}, {}
    for row in cells:
        key = (row["model"], row["case_id"], row["architecture"], row["placement"], row["catalogue_ranking"], row.get("editor_mode"), row.get("effort_mode"))
        grouped_cells.setdefault(key, []).append(row)
    for row in matched:
        key = (row["model"], row["case_id"], row["architecture"], row["placement"], row["catalogue_ranking"], row.get("editor_mode"), row.get("effort_mode"))
        grouped_pairs.setdefault(key, []).append(row)
    for (model, case, architecture, arm, mode, editor, effort), rows in grouped_cells.items():
        pairs = grouped_pairs.get((model, case, architecture, arm, mode, editor, effort), [])
        aggregate = {
            "model": model, "case_id": case, "architecture": architecture, "placement": arm, "catalogue_ranking": mode,
            "context_limit_tokens": rows[0]["context_limit_tokens"], "catalogue_token_cap": rows[0]["catalogue_token_cap"],
            "recoverable_quality_passed": sum(x["recoverable_quality_pass"] for x in rows),
            "planned": len(rows), "quality_passed": sum(x["quality_pass"] for x in rows),
            "statuses": dict(Counter(x["status"] for x in rows)),
            "usage_complete_trials": sum(x["usage_complete"] for x in rows),
            "physical_posts": sum(x["physical_posts"] for x in rows),
            "accounted_usd_micros": sum(x["accounted_usd_micros"] for x in rows),
            "totals": {k: total_or_unknown(rows, k) for k in
                       ("prompt_tokens", "completion_tokens", "cached_prompt_tokens", "elapsed_ms")},
        }
        questions = [q for x in rows for q in x["question_diagnostics"].values()]
        aggregate["question_diagnostics"] = {
            "observed":len(questions),
            "run_statuses":dict(Counter(q["run_status"] or "unreported" for q in questions)),
            "run_codes":dict(Counter("none" if q["run_code"] == "" else
                                     q["run_code"] or "unreported_or_other" for q in questions)),
            "normalization_statuses":dict(Counter(q["normalization_status"] or "unreported_or_other" for q in questions)),
            "verdicts":{k:{"observed":sum(q[k] is not None for q in questions),
                           "passed":sum(q[k] is True for q in questions)} for k in proof.VERDICT_FIELDS}}
        if arm != "omit":
            aggregate.update(
                quality_matched=sum(x["quality_matched"] for x in pairs),
                usage_matched=sum(x["usage_matched"] for x in pairs),
                effectively_placed=sum(x["all_catalogues_effectively_placed"] for x in pairs),
                paired_deltas={})
            aggregate.update(normalized_aggregate(pairs))
            for metric in measures:
                values = [x["delta_vs_omit"][metric] for x in pairs
                          if x["delta_vs_omit"][metric] is not None]
                aggregate["paired_deltas"][metric] = {
                    "n": len(values), "sum": sum(values) if values else None}
        if effort is not None: aggregate["effort_mode"] = effort
        if editor is not None:
            aggregate["editor_mode"] = editor
            obs = [r["editor_observation"] for r in rows]
            aggregate["editor_observation"] = {
                k:sum(x[k] for x in obs) for k in
                ("catalogue_manifests_observed","catalogue_anchor_rows","read_anchor_count")}
            aggregate["editor_observation"]["edit_strategies"] = dict(sum(
                (Counter(x["edit_strategies"]) for x in obs),Counter()))
        configurations.append(aggregate)
    rank_pairs = []
    rank_index = {(x["block_id"], x["placement"], x["catalogue_ranking"]): x for x in cells}
    for lexical in cells:
        if lexical["placement"] == "omit" or lexical["catalogue_ranking"] != "lexical":
            continue
        stable = rank_index.get((lexical["block_id"], lexical["placement"], "stable"))
        if stable is None:
            continue
        # A non-run/blocked arm is not evidence that the other ranker won.
        observed = all(x["status"] in ("passed", "failed") for x in (lexical, stable))
        matched_quality = observed and all(x["quality_pass"] for x in (lexical, stable))
        comparable = matched_quality and all(x["usage_complete"] for x in (lexical, stable))
        target_pairs = []
        for stage, rank in lexical["target_admission"].items():
            baseline = stable["target_admission"].get(stage)
            if baseline is not None:
                target_pairs.append({"stage": stage, "stable_rank": baseline["rank"],
                                     "lexical_rank": rank["rank"]})
        rank_pairs.append({key: lexical[key] for key in
            ("block_id", "model", "case_id", "architecture", "placement", "repetition")} | {k:lexical[k] for k in ("editor_mode","effort_mode") if k in lexical} | {
            "observed": observed, "stable_pass": stable["quality_pass"] if observed else None,
            "lexical_pass": lexical["quality_pass"] if observed else None,
            "quality_matched": matched_quality, "usage_matched": comparable,
            "target_admission_pairs": target_pairs,
            "delta_lexical_vs_stable": {key: lexical[key] - stable[key] if comparable
                and type(lexical[key]) is int and type(stable[key]) is int else None for key in measures}}
            | normalized_pair(lexical,stable))
    ranking_groups = {}
    for pair in rank_pairs:
        key = tuple(pair[k] for k in ("model","case_id","architecture","placement")) + tuple(pair[k] for k in ("editor_mode","effort_mode") if k in pair)
        ranking_groups.setdefault(key, []).append(pair)
    ranking_comparisons = []
    for key, pairs in ranking_groups.items():
        counts = Counter(("both_pass" if p["stable_pass"] and p["lexical_pass"] else
                          "stable_only" if p["stable_pass"] else
                          "lexical_only" if p["lexical_pass"] else "neither_pass")
                         if p["observed"] else "unobserved" for p in pairs)
        comparison = dict(zip(("model","case_id","architecture","placement","editor_mode","effort_mode"), key))
        target_pairs = [stage for pair in pairs for stage in pair["target_admission_pairs"]]
        comparison.update(planned_pairs=len(pairs), outcomes=dict(counts), paired_deltas={},
            first_inference_target_admission={
                "matched_questions": len(target_pairs),
                "stable_shown": sum(p["stable_rank"] > 0 for p in target_pairs),
                "lexical_shown": sum(p["lexical_rank"] > 0 for p in target_pairs),
                "both_shown": sum(p["stable_rank"] > 0 and p["lexical_rank"] > 0 for p in target_pairs)})
        for metric in measures:
            values = [p["delta_lexical_vs_stable"][metric] for p in pairs
                      if p["delta_lexical_vs_stable"][metric] is not None]
            comparison["paired_deltas"][metric] = {"n": len(values), "sum": sum(values) if values else None}
        comparison.update(normalized_aggregate(pairs))
        ranking_comparisons.append(comparison)
    reactive_pairs = []
    for candidate in cells:
        if candidate["placement"] == "omit" or candidate["catalogue_ranking"] != "reactive":
            continue
        baseline = rank_index.get((candidate["block_id"], candidate["placement"], "lexical"))
        if baseline is None:
            continue
        observed = all(x["status"] in ("passed", "failed") for x in (candidate, baseline))
        strict = [x["quality_pass"] if observed else None for x in (baseline, candidate)]
        normalized = [x["recoverable_quality_pass"] if observed else None for x in (baseline, candidate)]
        comparable = observed and all(x is True for x in normalized) and all(
            x["usage_complete"] for x in (candidate, baseline))
        reactive_pairs.append({key: candidate[key] for key in
            ("block_id","model","case_id","architecture","placement","repetition")} | {k:candidate[k] for k in ("editor_mode","effort_mode") if k in candidate} | {
            "observed": observed, "lexical_strict": strict[0], "reactive_strict": strict[1],
            "lexical_normalized": normalized[0], "reactive_normalized": normalized[1],
            "normalized_usage_matched": comparable,
            "delta_reactive_vs_lexical": {key: candidate[key] - baseline[key] if comparable
                and type(candidate[key]) is int and type(baseline[key]) is int else None for key in measures}})
    reactive_groups = {}
    for pair in reactive_pairs:
        key = tuple(pair[k] for k in ("model","case_id","architecture","placement")) + tuple(pair[k] for k in ("editor_mode","effort_mode") if k in pair)
        reactive_groups.setdefault(key, []).append(pair)
    reactive_comparisons = []
    for key, pairs in reactive_groups.items():
        aggregate = dict(zip(("model","case_id","architecture","placement","editor_mode","effort_mode"), key),
                         planned_pairs=len(pairs), observed_pairs=sum(p["observed"] for p in pairs))
        for label in ("strict","normalized"):
            aggregate[label+"_outcomes"] = dict(Counter(
                "unobserved" if not p["observed"] else
                "both_pass" if p["lexical_"+label] and p["reactive_"+label] else
                "lexical_only" if p["lexical_"+label] else
                "reactive_only" if p["reactive_"+label] else "neither_pass" for p in pairs))
        aggregate["paired_normalized_deltas"] = {}
        for metric in measures:
            values = [p["delta_reactive_vs_lexical"][metric] for p in pairs
                      if p["delta_reactive_vs_lexical"][metric] is not None]
            aggregate["paired_normalized_deltas"][metric] = {
                "n":len(values),"sum":sum(values) if values else None}
        reactive_comparisons.append(aggregate)
    progressive_pairs = []
    progressive_groups = {}
    for candidate in cells:
        if candidate["placement"] == "omit" or candidate["catalogue_ranking"] != "progressive":
            continue
        baseline = rank_index.get((candidate["block_id"],candidate["placement"],"reactive"))
        if baseline is None:
            continue
        observed = all(x["status"] in ("passed","failed") for x in (candidate,baseline))
        pair = {key:candidate[key] for key in ("block_id","model","case_id","architecture","placement","repetition")}
        for key in ("editor_mode","effort_mode"):
            if key in candidate: pair[key] = candidate[key]
        pair.update(observed=observed, progressive_strict=candidate["quality_pass"] if observed else None,
                    reactive_strict=baseline["quality_pass"] if observed else None)
        pair.update(normalized_pair(candidate,baseline))
        progressive_pairs.append(pair)
        progressive_groups.setdefault(tuple(pair[k] for k in ("model","case_id","architecture","placement")) + tuple(pair[k] for k in ("editor_mode","effort_mode") if k in pair),[]).append(pair)
    progressive_comparisons = []
    for key,pairs in progressive_groups.items():
        aggregate = dict(zip(("model","case_id","architecture","placement","editor_mode","effort_mode"),key),
                         planned_pairs=len(pairs),observed_pairs=sum(p["observed"] for p in pairs))
        aggregate["strict_outcomes"] = dict(Counter(
            "unobserved" if not p["observed"] else "both_pass" if p["progressive_strict"] and p["reactive_strict"] else
            "candidate_only" if p["progressive_strict"] else "baseline_only" if p["reactive_strict"] else "neither_pass"
            for p in pairs))
        aggregate.update(normalized_aggregate(pairs))
        progressive_comparisons.append(aggregate)
    from catalogue_effort import compare_effort
    effort_modes = plan["settings"].get("effort_modes", [])
    # A fixed effort policy is a valid experimental control, not a contrast.
    effort_comparison = compare_effort(cells, effort_modes) if len(effort_modes) > 1 else None
    return {"protocol": "nimagent-catalogue-comparison/1", "plan_sha256": sha256(plan),
            "sdk_sha": plan["sdk_sha"], "campaign_id": plan["campaign_id"],
            "cells": cells, "matched_comparisons": matched,
            **({"click_panel": click_panel.compare(
                cells, confirmation=plan["settings"].get("corpus_profile") == "click-confirmation")}
               if plan["settings"].get("corpus_profile") in click_panel.PROFILES else {}),
            **({"effort_comparison": effort_comparison} if effort_comparison is not None else {}),
            **({"fixed_effort_mode": effort_modes[0]} if len(effort_modes) == 1 else {}),
            "configurations": configurations,
            "ranking_pairs": rank_pairs, "ranking_comparisons": ranking_comparisons,
            "reactive_pairs": reactive_pairs, "reactive_comparisons": reactive_comparisons,
            "progressive_pairs": progressive_pairs, "progressive_comparisons": progressive_comparisons,
            "quality_by_rank_and_placement": [
                {"placement": arm, "catalogue_ranking": mode,
                 "passed": sum(x["quality_pass"] for x in cells if x["placement"] == arm and x["catalogue_ranking"] == mode),
                 "planned": sum(x["placement"] == arm and x["catalogue_ranking"] == mode for x in cells)}
                for arm, mode in sorted({(x["placement"], x["catalogue_ranking"]) for x in cells})],
            "quality_by_placement": {arm: {"passed": sum(x["quality_pass"] for x in cells if x["placement"] == arm),
                "planned": sum(x["placement"] == arm for x in cells)} for arm in PLACEMENTS},
            "cache_counter_note": "Ollama native chat currently exposes no explicit cached-token counter to this adapter; null is unknown, not zero.",
            "scope": "synthetic navigation tasks; no universal optimum, no invoice claim"}


def credential_reason(error):
    # CredentialError messages are controlled here, but do not publish them:
    # map to stable nonsecret codes, independent of paths or key values.
    message = str(error)
    for prefix, code in (
        ("Credential file is missing", "credential_file_unreadable"),
        ("Credential file could not be read", "credential_file_unreadable"),
        ("Credential file must be a regular", "credential_file_unreadable"),
        ("Credential file must not be a symlink", "credential_file_unreadable"),
        ("No exact nimagent", "credential_section_missing"),
        ("Missing OLLAMA_API_KEY", "credential_key_missing"),
        ("Conflicting project environment", "credential_environment_conflict"),
    ):
        if message.startswith(prefix):
            return code
    return "credential_configuration"


def verify_execution_grant(width, environ=None):
    environ = os.environ if environ is None else environ
    if "OMNITEST_PARALLELISM" in environ:
        grant = environ["OMNITEST_PARALLELISM"]
        if not grant.isascii() or not grant.isdecimal() or not 1 <= int(grant) <= 64 or width > int(grant):
            raise offline.CampaignError("Campaign width exceeds execution capacity grant")


def main(argv=None, *, diagnostics=None):
    if diagnostics is None:
        diagnostics = {}
    diagnostics.update(phase="configuration", authorization="not_checked",
                       ledger="not_checked", credentials="not_checked",
                       availability="not_checked")
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--prepare", action="store_true", help="Compile, run scripted controls and freeze plan; zero cloud requests")
    mode.add_argument("--live", action="store_true", help="Run/resume a previously prepared exact plan")
    parser.add_argument("--output", required=True, type=Path, help="Private stable absolute path outside source")
    parser.add_argument("--budget-usd", required=True, help="New explicit maximum, not inherited allowance")
    parser.add_argument("--models", nargs="+", choices=tuple(MODELS), default=list(DEFAULT_CATALOGUE_MODELS))
    parser.add_argument("--architectures", nargs="+", choices=ARCHITECTURES, default=["react"])
    parser.add_argument("--editor-modes", nargs="+", choices=tuple(dict.fromkeys(click_panel.PAIRED_EDITORS + click_panel.RECOVERY_EDITORS + click_panel.CLOSURE_EDITORS + click_panel.WINDOW_EDITORS)), help="Explicit repair editor panel")
    from catalogue_effort import MODES as ALL_EFFORT_MODES
    parser.add_argument("--effort-modes", nargs="+", choices=ALL_EFFORT_MODES)
    parser.add_argument("--editor-repetitions", nargs="+", metavar="MODE=COUNT",
                        help="Override repeat count for selected editors; require independent SDK harness sources")
    parser.add_argument("--repetitions", type=int, choices=range(1, MAX_REPETITIONS + 1), default=1)
    parser.add_argument("--output-tokens", type=int, choices=(2048, 4096, 8192, 16384), default=OUTPUT)
    parser.add_argument("--context-limit", type=int, choices=(8192, 16384, 32768, 65536, 131072), default=CONTEXT)
    parser.add_argument("--catalogue-ranking", choices=("stable","lexical","paired","reactive_paired","all_rankings","progressive_paired","cycle_paired","objective_paired","objective_adaptive_paired","relational_paired","coverage_paired","handoff_paired","action_silent_paired","search_gated_paired","recovery_probe_paired","catalogue_panel"), default="stable")
    parser.add_argument("--placements", nargs="+", choices=PLACEMENTS, default=list(PLACEMENTS))
    parser.add_argument("--model-placements", nargs="+", metavar="MODEL=PLACEMENT",
                        help="Fix non-omit placement per selected model; omit remains paired")
    parser.add_argument("--corpus-profile", choices=tuple(CORPORA), default="standard")
    parser.add_argument("--cases", nargs="+", choices=ALL_CASES, help="Mixed panel of existing, exact fixtures")
    parser.add_argument("--arms", nargs="+", metavar="PLACEMENT=RANKING", help="Explicit common intervention arms, including omit=stable")
    parser.add_argument("--trajectory-max-steps", type=int, choices=(4,8,16,24,32,64), help="Separate per-question ceiling for multi-request cases in an explicit panel")
    parser.add_argument("--max-steps", type=int, choices=(4,8,16,24,32,64), default=4)
    parser.add_argument("--parallelism", type=int, choices=range(1, 65), default=1)
    parser.add_argument("--inference-pool", help="Host-managed named resource shared across test campaigns")
    parser.add_argument("--inference-wait-seconds", type=int, choices=range(1, 121), default=30)
    parser.add_argument("--catalogue-tokens", type=int, choices=(512, 1024, 2048, 4096), default=2048)
    parser.add_argument("--key-file", type=Path, default=Path("/home/work/.sec/.yek"))
    parser.add_argument("--authorize-plan", help="Exact printed SHA256; required on first live launch")
    args = parser.parse_args(argv)
    os.umask(0o077)
    env = sanitized_environment()
    repo = offline.ROOT.resolve()
    diagnostics["phase"] = "source"
    revision = offline.clean_revision(repo, env)
    diagnostics["phase"] = "plan"
    output = args.output
    if not output.is_absolute() or output.is_symlink() or output.resolve() != output or output == repo or repo in output.parents:
        raise offline.CampaignError("Use a canonical private absolute evidence path outside the source checkout")
    settings = {"version": VERSION, "models": args.models, "repetitions": args.repetitions,
                "catalogue_token_cap": args.catalogue_tokens, "budget_usd_micros": dollars(args.budget_usd)}
    if args.context_limit != CONTEXT:
        settings["context_limit_tokens"] = args.context_limit
    if args.catalogue_ranking != "stable":
        settings["catalogue_ranking"] = args.catalogue_ranking
    if args.placements != list(PLACEMENTS):
        settings["placements"] = args.placements
    if args.model_placements is not None:
        assignments = {}
        for entry in args.model_placements:
            model, sep, placement = entry.partition("=")
            if not sep or model in assignments:
                raise ValueError("Expected unique MODEL=PLACEMENT entries")
            assignments[model] = placement
        settings["model_placements"] = assignments
    if args.corpus_profile != "standard":
        settings["corpus_profile"] = args.corpus_profile
    if args.cases is not None:
        settings["cases"] = args.cases
    if args.arms is not None:
        settings["arms"] = args.arms
    if args.trajectory_max_steps is not None:
        settings["trajectory_max_steps"] = args.trajectory_max_steps
    if args.output_tokens != OUTPUT:
        settings["max_completion_tokens"] = args.output_tokens
    if args.max_steps != 4:
        settings["max_steps"] = args.max_steps
    if args.parallelism != 1:
        settings["parallelism"] = args.parallelism
    if args.inference_pool is not None:
        settings["inference_pool"] = args.inference_pool
        settings["inference_wait_seconds"] = args.inference_wait_seconds
    elif args.inference_wait_seconds != 30:
        raise ValueError("Inference wait requires a named resource pool")
    # In Omnitest, the requested, authorized width must fit the supervisor
    # grant. Direct CLI use has its own explicit approved plan.
    if args.live:
        verify_execution_grant(args.parallelism)
    if args.editor_modes is not None:
        settings["editor_modes"] = args.editor_modes
    if args.effort_modes is not None:
        settings["effort_modes"] = args.effort_modes
    if args.editor_repetitions is not None:
        overrides = {}
        for entry in args.editor_repetitions:
            mode, sep, count = entry.partition("=")
            if not sep or mode in overrides or not count.isdecimal():
                raise ValueError("Expected unique MODE=COUNT entries")
            overrides[mode] = int(count)
        settings["editor_repetitions"] = overrides
    if args.architectures != ["react"]:
        settings["architectures"] = args.architectures
    # Refuse duplicate panels before any durable state or compilation.
    if len(args.models) != len(set(args.models)):
        raise ValueError("Duplicate model")
    # Exercise report grouping on the complete scheduled panel before any
    # compilation, authorization or network use. Not-run cells stay unobserved.
    diagnostics["code"] = "control_reporting_panel"
    comparison(build_plan(revision, settings, {}, "0" * 64), [], [])
    diagnostics.pop("code", None)
    controls = multilingual_controls(settings)
    if args.live and not (output / "plan.json").is_file():
        raise offline.CampaignError("Prepare this exact campaign first; zero model calls")
    with offline.campaign_lock(output):
        offline.own_output(output, repo, revision)
        offline.freeze_plan(output / "settings.json", settings)
        diagnostics["phase"] = "preparation"
        checkout = offline.prepare_checkout(repo, revision, output, env)
        toolchain = {name: offline.capture([name, "--version"], cwd=checkout, env=env).strip()
                     for name in ("nim", "nimble")}
        click = settings.get("corpus_profile") in click_panel.PROFILES
        if click:
            import click_oracle
            diagnostics["code"] = "click_assets"
            assets = offline.private_subdirectory(output / "click-assets")
            toolchain.update(click_oracle.prepare(assets, acquire_assets=args.prepare))
            diagnostics["code"] = "click_tests"
            live.stage(output, "click-controls",
                       [sys.executable, "-I", "-B", str(checkout / "scripts/qa/click_oracle.py"),
                        "qualify", str(assets), "--cases", *selected_cases(settings)],
                       cwd=checkout, env=env, timeout=600)
            diagnostics.pop("code", None)
        if controls:
            from catalogue_multilingual_fixtures import variant
            languages = {variant(case)[0] for case in controls}
            # Preserve the old full-multilingual plan fingerprint. Mixed panels
            # require only their actually selected verifier backends.
            executables = ["python3"] + (["node"] if languages & {"typescript", "javascript"} else []) \
                + (["rustc"] if "rust" in languages else []) + (["cc"] if "c" in languages else [])
            for name in executables:
                diagnostics["code"] = "toolchain_" + name
                toolchain[name] = offline.capture([name,"--version"],cwd=checkout,env=env).strip()
            if "typescript" in languages:
                diagnostics["code"] = "toolchain_typescript"
                toolchain["typescript_backend"] = offline.capture(
                    ["python3", str(checkout / "scripts/qa/catalogue_repair_verify.py"),
                     "--probe-typescript-backend"], cwd=checkout, env=env).strip()
                if toolchain["typescript_backend"] == "tsc":
                    toolchain["tsc"] = offline.capture(["tsc", "--version"], cwd=checkout, env=env).strip()
            if "sql" in languages:
                diagnostics["code"] = "toolchain_sqlite"
                toolchain["sqlite"] = offline.capture(["python3","-c","import sqlite3; print(sqlite3.sqlite_version)"],cwd=checkout,env=env).strip()
            diagnostics.pop("code",None)
        binary = offline.private_subdirectory(output / "worker-bin") / "catalogue-worker"
        cache = offline.private_subdirectory(output / "compiler-cache")
        live.stage(output, "compile-catalogue-worker",
            ["nim", "c", "-d:ssl", "--path:" + str(checkout / "src"),
             "--nimcache:" + str(cache / "worker"), "-o:" + str(binary),
             str(checkout / "tests/campaigns/catalogue_worker.nim")],
            cwd=checkout, env=env, timeout=300, artifact=binary)
        # Click has no synthetic navigation fixtures. Its regression controls
        # and six independent SDK receipts run before the same approval gate.
        if not click:
            live.stage(output, "catalogue-scripted-controls", [str(binary), "--self-test"],
                       cwd=checkout, env=env, timeout=300)
            for editor in settings.get("editor_modes", []):
                diagnostics["code"] = "control_editor_" + editor
                live.stage(output, "editor-"+editor, [str(binary),"--self-test-editor",editor],
                           cwd=checkout,env=env,timeout=180)
        for effort in settings.get("effort_modes", []):
            for editor in settings["editor_modes"]:
                diagnostics["code"] = "control_effort_" + effort + "_" + editor
                live.stage(output, "effort-"+effort+"-"+editor,
                           [str(binary),"--self-test-effort",editor,effort],
                           cwd=checkout,env=env,timeout=180)
        # Exercise the new cross-architecture configuration before authorization.
        if ("review" in settings.get("architectures", []) and "budget_hints" in settings.get("effort_modes", [])
                and "before_history=action_silent" in settings.get("arms", [])):
            for editor in settings["editor_modes"]:
                diagnostics["code"] = "control_focused_" + editor
                live.stage(output, "focused-"+editor, [str(binary),"--self-test-focused",editor],
                           cwd=checkout,env=env,timeout=180)
        diagnostics.pop("code",None)
        if controls:
            for case in controls:
                diagnostics["code"] = "control_" + case.replace("-","_")
                live.stage(output, "multilingual-"+case, [str(binary),"--self-test-repair-case",case],
                           cwd=checkout,env=env,timeout=180)
            diagnostics.pop("code",None)
        if not click:
            observed = json.loads(offline.capture([str(binary), "--corpus-digests"], cwd=checkout, env=env))
            expected = [dict(case_id=case, repetition=rep, initial_corpus_sha256=corpus_digest(case, rep),
                             updated_corpus_sha256=corpus_digest(case, rep, True))
                        for case in ALL_CASES for rep in range(1, MAX_REPETITIONS + 1)]
            if observed != expected:
                raise offline.CampaignError("Worker source identities differ from the host plan; zero cloud requests")
        diagnostics["phase"] = "plan"
        plan = build_plan(revision, settings, toolchain, offline.file_hash(binary))
        diagnostics["code"] = "control_click_receipt" if click else "control_delegation_receipt"
        qualify_delegation_controls(plan, output, checkout, env, binary)
        diagnostics.pop("code", None)
        offline.freeze_plan(output / "plan.json", plan)
        digest = sha256(plan)
        print(f"C05g {digest}: {len(plan['jobs'])} trials, max {plan['max_posts']} physical POSTs, "
              f"USD micros ceiling {plan['budget_usd_micros']}", flush=True)
        if args.prepare:
            print("Prepared with zero cloud requests. Save the exact digest for --authorize-plan.")
            return 0
        # Authorization precedes key loading and even provider availability GET.
        diagnostics["phase"] = "authorization"
        if args.authorize_plan != digest:
            diagnostics["authorization"] = "rejected"
            raise offline.CampaignError("--live requires the exact prepared --authorize-plan SHA256")
        authorization = live.authorize(plan, output, digest)
        diagnostics.update(authorization="verified", phase="accounting", ledger="unverified")
        db = output / "budget.sqlite3"
        marker = output / "ledger-started.json"
        if marker.exists():
            if offline.read_json(marker) != {"plan_sha256": digest} or not db.is_file():
                raise offline.CampaignError("Missing or inconsistent prior ledger; no replacement")
        else:
            if db.exists() or (output / "receipts").exists():
                raise offline.CampaignError("Unowned existing accounting evidence")
            offline.atomic_json(marker, {"plan_sha256": digest})
        ledger = Ledger(db, plan, authorization)
        # Count only after ledger identity and contents have been validated.
        ledger_summary = ledger.summary()
        diagnostics.update(ledger="verified", reserved_posts=ledger_summary["reserved_posts"],
            accounted_usd_micros=ledger_summary["accounted_usd_micros"],
            budget_usd_micros=plan["budget_usd_micros"])
        # Re-read and verify existing terminal receipts without accessing keys.
        if (output / "summary.json").is_file() and offline.read_json(output / "summary.json").get("complete"):
            diagnostics["phase"] = "evidence"
            records = [live.inspect_live_receipt(output / "receipts" / (job["id"] + ".json"),
                       job, plan, output) for job in plan["jobs"]]
            summary = live.write_summary(plan, output, records, ledger.summary())
        else:
            if "inference_pool" in settings:
                diagnostics["phase"] = "inference_resource"
                try:
                    ResourcePool(settings["inference_pool"], settings["inference_wait_seconds"]).check()
                except ResourceUnavailable:
                    diagnostics["code"] = "inference_pool_unavailable"
                    raise offline.CampaignError("Named inference resource unavailable; no inference") from None
            diagnostics["phase"] = "credentials"
            try:
                keys = load_credentials(["OLLAMA_API_KEY"], key_file=args.key_file)
            except CredentialError:
                diagnostics["credentials"] = "rejected"
                raise
            diagnostics.update(credentials="configured", phase="availability", availability="unverified")
            availability = {lane["id"]: preflight_availability(lane, keys["OLLAMA_API_KEY"])
                            for lane in plan["lanes"]}
            if not all(row["available"] for row in availability.values()):
                diagnostics["availability"] = "rejected"
                reasons = {row.get("reason") for row in availability.values() if not row["available"]}
                statuses = {row.get("http_status") for row in availability.values() if not row["available"]}
                if len(statuses) == 1:
                    status = next(iter(statuses))
                    if type(status) is int and 100 <= status <= 599:
                        diagnostics["http_status"] = status
                # A fixed reason can be published; mixed or unfamiliar failures
                # remain a general availability refusal, with local details.
                for reason, code in (
                    ("credentials_rejected", "availability_credentials_rejected"),
                    ("model_not_found", "availability_model_not_found"),
                    ("availability_http_error", "availability_http_error"),
                    ("availability_unverified", "availability_unverified"),
                    ("invalid_model_digest", "availability_metadata_invalid"),
                    ("ambiguous_model_metadata", "availability_metadata_invalid"),
                ):
                    if reasons == {reason}:
                        diagnostics["code"] = code
                offline.atomic_json(output / "availability-rejected.json", availability)
                raise offline.CampaignError("Selected cloud model unavailable; zero new inference; no substitution")
            availability_path = output / "availability.json"
            if availability_path.exists():
                previous = offline.read_json(availability_path)
                if any(previous[key].get("model_digest") != row.get("model_digest") for key, row in availability.items()):
                    raise offline.CampaignError("Cloud model identity changed; no substitution")
            else:
                offline.atomic_json(availability_path, availability)
            diagnostics.update(availability="verified", phase="execution")
            # A pre-execution count becomes stale as soon as the runner can POST.
            diagnostics.pop("reserved_posts", None)
            diagnostics["ledger"] = "unverified"
            try:
                records, summary = live.execute_jobs(plan, output, checkout, env, binary, None, keys, ledger, Gateway)
            except BaseException:
                # Best-effort terminal proof even after launcher interruption.
                # Never inspect/mutate a running receipt or repeat a model call.
                try:
                    if proof.destination(2) is not None:
                        verified = []
                        unavailable = 0
                        for job in plan["jobs"]:
                            path = output / "receipts" / (job["id"] + ".json")
                            if not path.is_file():
                                continue
                            try:
                                if offline.read_json(path).get("status") not in live.TERMINAL:
                                    unavailable += 1
                                    continue
                                verified.append(live.inspect_live_receipt(path, job, plan, output))
                            except (OSError, ValueError, offline.CampaignError):
                                unavailable += 1
                        diagnostics.update(proof_receipts_verified=len(verified),
                                           proof_receipts_unavailable=unavailable)
                        proof.publish(plan, verified, output, comparison(plan, verified, ledger.attempts()))
                        diagnostics["proof_export"] = "partial"
                except Exception:
                    diagnostics["proof_export"] = "failed"
                raise
            finally:
                # Still under the campaign lock. If the ledger cannot be read,
                # leave the count unknown rather than reporting a stale zero.
                try:
                    ledger_summary = ledger.summary()
                    diagnostics.update(ledger="verified", reserved_posts=ledger_summary["reserved_posts"],
                        accounted_usd_micros=ledger_summary["accounted_usd_micros"],
                        budget_usd_micros=plan["budget_usd_micros"])
                except Exception:
                    pass
        diagnostics["phase"] = "reporting"
        report = comparison(plan, records, ledger.attempts())
        offline.atomic_json(output / "catalogue-comparison.json", report)
        diagnostics["phase"] = "proof_export"
        proof.publish(plan, records, output, report)
        diagnostics["phase"] = "reporting"
        # Only typed, public-safe aggregate fields are printed. Omnitest can
        # publish this comparison without copying raw prompts, responses or the ledger.
        if plan["repetitions"] <= 5 and len(plan["jobs"]) <= 150:
            print(json.dumps(report, sort_keys=True))
        print(json.dumps({"campaign_id": plan["campaign_id"], "plan_sha256": digest,
                          "complete": summary["complete"], "qualified": summary["qualified"],
                          "quality_by_placement": report["quality_by_placement"],
                          "quality_by_rank_and_placement": report["quality_by_rank_and_placement"],
                          **({"click_panel": report["click_panel"]} if "click_panel" in report
                             else {"configurations": report["configurations"]}),
                          "ranking_comparisons": report["ranking_comparisons"],
                          "reactive_comparisons": report["reactive_comparisons"],
                          "progressive_comparisons": report["progressive_comparisons"],
                          "physical_posts": ledger.summary()["reserved_posts"],
                          "accounted_usd_micros": ledger.summary()["accounted_usd_micros"],
                          "report": "catalogue-comparison.json"}, sort_keys=True))
        return 0 if summary["qualified"] else 1


def emit_diagnostic(diagnostics, code):
    # Fixed scalar fields only; never export paths, secrets or exception strings.
    fields = ("phase", "authorization", "ledger", "credentials", "availability",
              "reserved_posts", "accounted_usd_micros", "budget_usd_micros", "http_status", "proof_export", "proof_receipts_verified", "proof_receipts_unavailable")
    report = {key: diagnostics[key] for key in fields if key in diagnostics}
    report["code"] = code
    print("OMNITEST_DIAGNOSTIC_V2=" + json.dumps(report, sort_keys=True, separators=(",", ":")),
          file=sys.stderr, flush=True)
    try:
        proof.publish_diagnostic(report)
    except (OSError, ValueError):
        print("OMNITEST_PROOF_EXPORT_FAILED", file=sys.stderr, flush=True)
    # Keep the final V1 line compatible with earlier collectors.
    print("OMNITEST_DIAGNOSTIC_V1=" + code, file=sys.stderr, flush=True)


def cli(argv=None):
    diagnostics = {}
    try:
        result = main(argv, diagnostics=diagnostics)
        if result != 0:
            emit_diagnostic(diagnostics, "execution_unqualified")
        return result
    except (offline.CampaignError, ValueError, OSError) as error:
        phase = diagnostics.get("phase", "configuration")
        code = credential_reason(error) if isinstance(error, CredentialError) else diagnostics.get("code", phase)
        print("C05g blocked: " + code + ". Inspect the private plan and receipts.", file=sys.stderr)
        emit_diagnostic(diagnostics, code)
        return 2
    except SystemExit as error:
        # argparse errors occur before plan preparation; do not claim a ledger.
        if error.code == 2:
            emit_diagnostic(diagnostics, "configuration")
        raise
    except KeyboardInterrupt:
        print("C05g interrupted; same authorized plan retains its accounting.", file=sys.stderr)
        emit_diagnostic(diagnostics, "interrupted")
        return 130
    except Exception:
        # A dependency may raise an unexpected exception containing input data.
        # Report a controlled phase and code rather than an unsafe traceback.
        print("C05g blocked: internal error. Inspect the private plan and receipts.", file=sys.stderr)
        emit_diagnostic(diagnostics, "internal")
        return 2


if __name__ == "__main__":
    sys.exit(cli())


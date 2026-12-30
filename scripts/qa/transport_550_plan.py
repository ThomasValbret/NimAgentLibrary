"""Frozen experimental design of the 550 Ollama qualification."""
from __future__ import annotations

import re
from collections import Counter

from campaign_budget import cost, validate_plan
from campaign_catalogue import MODELS

NUMBER = 550
VERSION = "transport-550-v1"
CONTEXT = 32768
OUTPUT = 16384
BUDGET = 8_000_000
POOL = "inference-ollama"
ALIASES = ("deepseek-v4.1-flash:1017", "mimo-v2.6-pro", "glm-5.3-flash", "gemma4:31b")
RESERVES = (29492, 28509, 13108, 11142)
CASES = ("direct", "single", "chain")
SETTINGS = {"profile": "pilot", "repetitions": 4, "parallelism": 1,
            "context_tokens": CONTEXT, "generation_tokens": OUTPUT, "temperature": 0,
            "retries": 0, "resource": POOL}
REQUEST_SECONDS = 120
SEALED = ["worker", "qualification.json", "omnitest-recipe-kit.py"]
KIT_NAME = SEALED[2]
KIT_SHA = "e6b16f0ef307aa940f0f517aa72858aa8b0c10b8016c18af15983cb308ae467a"
RUNNER = "scripts/qa/transport_550.py"
GENERATOR = "scripts/qa/transport_550_omnicard.py"


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def attestation(profile):
    """Exact operator input. Source rates are only design assumptions until attested."""
    if profile is None:
        return None
    require(type(profile) is dict and set(profile) == set(ALIASES), "invalid_service_profile")
    for model, row in profile.items():
        fields = {"input_rate", "output_rate", "context", "output", "omit", "false", "thinking", "digest"}
        require(type(row) is dict and set(row) == fields, "invalid_service_profile")
        for key in ("omit", "false", "thinking"):
            require(type(row[key]) is bool, "invalid_service_profile")
        expected = MODELS[model]
        values = (row["input_rate"], row["output_rate"], row["context"], row["output"])
        require(all(type(value) is int for value in values) and values == (
            expected["input_usd_micros_per_million"], expected["output_usd_micros_per_million"],
            CONTEXT, OUTPUT), "rates_or_limits_require_new_plan")
        digest = row["digest"]
        require(digest is None or (type(digest) is str and re.fullmatch(r"[a-f0-9]{12}|[a-f0-9]{64}", digest)),
                "invalid_attested_digest")
    return profile


def build_plan(source, artifacts, toolchain, profile=None, *, output_identity=None):
    lanes, blocks, jobs = [], [], []
    for model_index, model in enumerate(ALIASES):
        for suffix, effort, limit in (("omit", "", 60), ("false", "none", 24)):
            lane = dict(MODELS[model], id=f"m{model_index}-{suffix}", model=model, provider="ollama",
                        context_tokens_bound=CONTEXT, max_completion_tokens=OUTPUT,
                        reasoning_effort=effort, max_posts=limit)
            hold = cost(lane, CONTEXT, OUTPUT)
            require(hold == RESERVES[model_index], "reservation_contract_mismatch")
            lane["budget_usd_micros"] = limit * hold
            lanes.append(lane)
    # Each triplet of matched jobs rotates through all permutations. D has its
    # own blocked restart boundary because the initial response lives in RAM.
    for rep in range(4):
        for case_index, case in enumerate(CASES):
            for m in range(4):
                block = f"b-m{m}-r{rep}-{case}"
                arms = ["native", "sdk", "false"]
                if (rep + m) % 2:
                    arms.reverse()
                offset = (rep + case_index) % 3
                arms = arms[offset:] + arms[:offset]
                matched = [dict(id=f"{block}-{arm}", lane_id=f"m{m}-{'false' if arm == 'false' else 'omit'}",
                                block=block, arm=arm, case=case, repetition=rep + 1,
                                phase="C" if arm == "false" else "B",
                                max_posts=case_index + 1) for arm in arms]
                jobs.extend(matched)
                blocks.append({"id": block, "jobs": [job["id"] for job in matched]})
        for m in range(4):
            block = f"d-m{m}-r{rep}"
            arms = ["initial", "keep", "drop"] if (rep + m) % 2 == 0 else ["initial", "drop", "keep"]
            branch = [dict(id=f"{block}-{arm}", lane_id=f"m{m}-omit", block=block,
                           phase="D", case="continuity", repetition=rep + 1, arm=arm,
                           max_posts=1) for arm in arms]
            jobs.extend(branch)
            blocks.append({"id": block, "jobs": [job["id"] for job in branch]})
    posts = Counter()
    for job in jobs:
        posts[job["phase"]] += job["max_posts"]
    require(dict(posts) == {"B": 192, "C": 96, "D": 48}, "post_contract_mismatch")
    worst = sum(lane["budget_usd_micros"] for lane in lanes)
    require(worst == 6_909_084 and worst < BUDGET, "budget_contract_mismatch")
    return validate_plan(dict(protocol="nimagent-live-campaign/1", campaign_id="transport-550",
        version=VERSION, source_sha=source, harness_sha=source, sdk_sha=source,
        output_identity=output_identity,
        toolchain=toolchain, recipe_kit_sha256=KIT_SHA, sealed_scopes=SEALED, artifacts=artifacts,
        settings=SETTINGS, service_profile=attestation(profile), blocks=blocks, jobs=jobs, lanes=lanes,
        provider_budgets_usd_micros={"ollama": BUDGET}, theoretical_max_usd_micros=worst,
        budget_usd_micros=BUDGET, posts_by_phase=dict(posts), max_posts=sum(posts.values()),
        request_seconds=REQUEST_SECONDS))


def recipe():
    return dict(runner=RUNNER, generator=GENERATOR, budget_required=True, key_file=True,
                recipe_kit=True, providers=["ollama"], required_model_parallelism=1,
                resumable=True, parameters={"profile": "pilot"})

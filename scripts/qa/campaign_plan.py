"""Frozen, public inputs for the self-service campaign. No credential or I/O code."""
from __future__ import annotations

from decimal import Decimal, InvalidOperation
import hashlib
import json

PROTOCOL = "nimagent-live-campaign/1"
ARCHITECTURES = ("react", "review", "methods", "metacognition", "compute",
                 "finalization", "postures", "executive")
V3_HARNESS = "071823c5a174fcb5916745d8f252a9ec3ed1e7bd"
V3_SDK = "3a7d3822f786acd438c09612f8b9ea52da053cc5"
PRICE_DATE = "2026-12-12"
PROVIDER_CEILINGS = {"openai": 4000000, "ollama": 8000000}
BUDGET_REFERENCE = {
    "requested_eur": {"openai": "5.00", "ollama": "10.00"},
    "api_ceiling_usd": {"openai": "4.00", "ollama": "8.00"},
    "fx_date": "2026-12-11", "reference_usd_per_eur": "1.0820",
    "fx_source": "https://www.ecb.europa.eu/stats/exchange/eurofxref/shared/pdf/2026/12/20261211.pdf",
    "policy": "conservative API USD ceilings; allowance left for conversion/taxes; no automatic increase",
    "scope": "all models and both rounds of this comparison share the provider ceilings",
}

# Explicit operator authorization of 2026-12-13: EUR 5 available for the next
# OpenAI trials, after the operator checked their balance. This is opt-in and
# applied once per lineage; it never replaces or refunds historical debits.
BUDGET_ALLOWANCES = {
    "openai-eur5-2026-12-13": {
        "provider": "openai", "requested_eur": "5.00",
        "available_usd_micros": 5410000,
        "fx_date": "2026-12-11", "reference_usd_per_eur": "1.0820",
        "fx_source": BUDGET_REFERENCE["fx_source"],
        "scope": "new available API allowance; prior accounting remains intact",
    },
}

# Standard text-token upper rates; no cached-token discount is assumed. The
# source URLs and date are part of the frozen plan, not an inferred account rate.
MODEL_POLICIES = {
    ("openai", "gpt-4.1-mini-2025-04-14"): {
        "protocol": "openai_chat", "base_url": "https://api.openai.com/v1",
        "context_tokens_bound": 1047576,
        "input_usd_micros_per_million": 400000,
        "cached_input_usd_micros_per_million": 100000,
        "output_usd_micros_per_million": 1600000,
        "price_source": "https://developers.openai.com/api/docs/models/gpt-4.1-mini",
        "context_source": "https://developers.openai.com/api/docs/models/gpt-4.1-mini",
        "service_tier": "default", "profile": "non-reasoning instruction and tool calling",
        "announced_shutdown_date": "2027-01-14",
        "use_max_completion_tokens": False, "reasoning_effort": "",
    },
    ("openai", "gpt-5.4-mini-2026-03-17"): {
        "protocol": "openai_chat", "base_url": "https://api.openai.com/v1",
        "context_tokens_bound": 400000,
        "input_usd_micros_per_million": 750000,
        "cached_input_usd_micros_per_million": 75000,
        "output_usd_micros_per_million": 4500000,
        "price_source": "https://developers.openai.com/api/docs/models/gpt-5.4-mini",
        "context_source": "https://developers.openai.com/api/docs/models/gpt-5.4-mini",
        "service_tier": "default",
        "profile": "recent compact reasoning and coding model",
        "use_max_completion_tokens": True, "reasoning_effort": "low",
        # Chat Completions tools require this explicit profile. Requests with
        # no tools retain the separately frozen reasoning_effort above.
        "openai_tool_reasoning_effort": "none",
    },
    ("ollama", "gpt-oss:120b"): {
        "protocol": "ollama_chat", "base_url": "https://ollama.com/api",
        "context_tokens_bound": 131072,
        "input_usd_micros_per_million": 150000,
        "output_usd_micros_per_million": 600000,
        "price_source": "https://ollama.com/pricing",
        "context_source": "https://ollama.com/library/gpt-oss",
        "service_tier": "standard",
        "profile": "open-weight reasoning model, 120B total parameters",
        "use_max_completion_tokens": False, "reasoning_effort": "",
    },
    ("ollama", "deepseek-v4.1-flash:1017"): {
        "protocol": "ollama_chat", "base_url": "https://ollama.com/api",
        "context_tokens_bound": 1048576,
        "input_usd_micros_per_million": 300000,
        "output_usd_micros_per_million": 1200000,
        "price_source": "https://ollama.com/library/deepseek-v4.1-flash:1017-cloud",
        "context_source": "https://ollama.com/library/deepseek-v4.1-flash:1017-cloud",
        "service_tier": "standard", "profile": "different model family, long-context reasoning",
        "use_max_completion_tokens": False, "reasoning_effort": "",
    },
}
DEFAULT_MODELS = {"openai": ("gpt-4.1-mini-2025-04-14", "gpt-5.4-mini-2026-03-17"),
                  "ollama": ("gpt-oss:120b", "deepseek-v4.1-flash:1017")}


def sha256(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(",", ":"),
                                     allow_nan=False).encode()).hexdigest()


def dollars(value):
    """An exact, positive USD ceiling, never a float-rounded authorization."""
    try:
        amount = Decimal(str(value))
        micros = amount * 1000000
        if (not amount.is_finite() or amount <= 0 or amount > 10000 or
                micros != micros.to_integral_value()):
            raise ValueError
        return int(micros)
    except (ValueError, InvalidOperation, OverflowError):
        raise ValueError("Budget must be positive USD, at most 10000, with at most six decimals") from None


def positive_int(value, name, maximum):
    if type(value) is not int or not 1 <= value <= maximum:
        raise ValueError(name + " is outside its supported positive integer range")
    return value


def lane_policies(providers, models, provider_budgets, max_completion_tokens):
    positive_int(max_completion_tokens, "max_completion_tokens", 8192)
    if max_completion_tokens < 128:
        raise ValueError("max_completion_tokens must be at least 128")
    selected = list(providers or ("openai", "ollama"))
    if len(set(selected)) != len(selected) or not set(selected) <= set(DEFAULT_MODELS):
        raise ValueError("Providers must be unique declared providers")
    overrides = {}
    for spec in models or ():
        provider, separator, model = spec.partition(":")
        if not separator or provider not in selected:
            raise ValueError("Use --models provider:model for each chosen model")
        if model in overrides.setdefault(provider, []):
            raise ValueError("Duplicate model in the frozen panel")
        overrides[provider].append(model)
    lanes = []
    for provider in selected:
        ceiling = positive_int(provider_budgets[provider], "provider budget", 10000000000)
        for index, model in enumerate(overrides.get(provider, DEFAULT_MODELS[provider])):
            policy = MODEL_POLICIES.get((provider, model))
            if policy is None:
                raise ValueError("Model lacks a verified price/context policy; no silent model fallback")
            lanes.append(dict(policy, id=f"{provider}-{index + 1}", provider=provider, model=model,
                              price_date=PRICE_DATE, budget_usd_micros=ceiling,
                              max_completion_tokens=max_completion_tokens))
    return lanes


def build_jobs(catalogue, lanes, repetitions):
    """Counterbalance architectures and providers, holding case caps identical."""
    positive_int(repetitions, "repetitions", 20)
    if catalogue.get("experiment") == "context":
        return build_context_jobs(catalogue, lanes, repetitions)
    cases = catalogue.get("cases", [])
    if not cases or len({case["id"] for case in cases}) != len(cases):
        raise ValueError("Empty or duplicate case catalogue")
    expected_architectures = ("baseline", "reviewOnly", "cognition", "executive") if catalogue.get("version") == "v3" else ARCHITECTURES
    architectures = catalogue.get("architectures", list(expected_architectures))
    if architectures != list(expected_architectures):
        raise ValueError("The active campaign requires all eight actual SDK configurations")
    jobs = []
    for repetition in range(1, repetitions + 1):
        for case_index, case in enumerate(cases):
            offset = (case_index + repetition - 1) % len(architectures)
            order = architectures[offset:] + architectures[:offset]
            if case.get("comparable") is False:
                order = ["baseline"]
            for architecture_index, architecture in enumerate(order):
                lane_offset = (architecture_index + repetition - 1) % len(lanes)
                lane_order = lanes[lane_offset:] + lanes[:lane_offset]
                for lane in lane_order:
                    caps = case.get("caps", {})
                    max_posts = positive_int(caps.get("max_posts", case.get("max_posts", 16)), "max_posts", 128)
                    jobs.append({"id": f"{len(jobs) + 1:05d}", "lane_id": lane["id"],
                                 "case_id": case["id"], "architecture": architecture,
                                 "repetition": repetition, "round": repetition, "max_posts": max_posts,
                                 "eligible": architecture in case.get("eligible_architectures", architectures),
                                 "max_steps": positive_int(caps.get("max_steps", case.get("max_steps", 16)), "max_steps", 128),
                                 "max_tool_calls": positive_int(caps.get("max_tool_calls", case.get("max_tool_calls", 24)), "max_tool_calls", 256)})
    return jobs


def build_context_jobs(catalogue, lanes, repetitions):
    """Paired composition policies; successive questions stay in one trajectory.

    Corpus identity, model, tools and inference caps are fixed within each pair.
    Order is counterbalanced across rounds; it is not evidence of a cache hit.
    The fixture seed is held fixed across repetitions for a matched pilot.
    """
    if catalogue.get("architectures") != ["react"] or catalogue.get("composition_policies") != ["full", "composer"]:
        raise ValueError("Context comparison requires react and the full/composer pair")
    cases = catalogue.get("cases", [])
    if [case.get("id") for case in cases] != ["context-documents-16k", "context-documents-64k"]:
        raise ValueError("Context comparison requires the two fixed corpus sizes")
    if not lanes:
        raise ValueError("Context comparison requires a frozen model panel")
    jobs = []
    for repetition in range(1, repetitions + 1):
        for index, case in enumerate(cases):
            target = (16384, 65536)[index]
            if case.get("corpus_target_tokens") != target or case.get("question_count") != 3:
                raise ValueError("Context corpus size or three-question trajectory differs")
            if case.get("composer_document_limit") != 32:
                raise ValueError("Context catalogue must declare the fixed 32-document selection policy")
            for name in ("corpus_sha256", "updated_corpus_sha256", "case_hash"):
                digest = case.get(name)
                if not isinstance(digest, str) or len(digest) != 64 or any(c not in "0123456789abcdef" for c in digest):
                    raise ValueError("Context catalogue lacks a corpus fingerprint")
            limit = positive_int(case.get("context_limit_tokens", 98304), "context_limit_tokens", 98304)
            if limit < 8192:
                raise ValueError("Context limit is below the supported host window")
            lane_offset = (index + repetition - 1) % len(lanes)
            for lane_index, lane in enumerate(lanes[lane_offset:] + lanes[:lane_offset]):
                if lane["context_tokens_bound"] < limit:
                    raise ValueError("Selected provider window cannot admit this comparison")
                pair_id = f"{case['id']}.{lane['id']}.r{repetition}"
                policies = ["full", "composer"]
                # Use the lane's stable position, not its rotated execution
                # position: rotating both would cancel the policy reversal.
                if (index + lanes.index(lane) + repetition) % 2 == 0:
                    policies.reverse()
                for position, policy in enumerate(policies, 1):
                    jobs.append({"id": f"{len(jobs) + 1:05d}", "lane_id": lane["id"],
                        "case_id": case["id"], "architecture": "react", "composition_policy": policy,
                        "pair_id": pair_id, "pair_position": position,
                        "repetition": repetition, "round": repetition, "scenario_seed": 0,
                        "composer_document_limit": 32,
                        "context_limit_tokens": limit, "corpus_target_tokens": target,
                        "corpus_sha256": case["corpus_sha256"],
                        "updated_corpus_sha256": case["updated_corpus_sha256"],
                        "eligible": True,
                        "max_posts": positive_int(case.get("max_posts", 12), "max_posts", 128),
                        "max_steps": positive_int(case.get("max_steps", 4), "max_steps", 128),
                        "max_tool_calls": positive_int(case.get("max_tool_calls", 12), "max_tool_calls", 256)})
    return jobs


def freeze_inputs(*, sdk_sha, harness_sha, version, catalogue, lanes, repetitions,
                  budget_usd_micros, request_seconds, job_seconds, toolchain, binaries,
                  publication, campaign_id, provider_budgets):
    jobs = build_jobs(catalogue, lanes, repetitions)
    for lane in lanes:
        lane["max_posts"] = sum(job["max_posts"] for job in jobs if job["lane_id"] == lane["id"])
    result = {"protocol": PROTOCOL, "campaign_id": campaign_id, "version": version,
            "sdk_sha": sdk_sha, "harness_sha": harness_sha,
            "catalogue_sha256": sha256(catalogue), "oracle_version": catalogue.get("oracle_version", "unknown"),
            "catalogue": catalogue, "lanes": lanes, "jobs": jobs,
            "budget_usd_micros": budget_usd_micros, "currency": "USD",
            "provider_budgets_usd_micros": provider_budgets,
            "budget_reference": BUDGET_REFERENCE,
            "max_posts": sum(job["max_posts"] for job in jobs),
            "request_seconds": request_seconds, "job_seconds": job_seconds,
            "repetitions": repetitions, "toolchain": toolchain,
            "binaries": binaries, "publication": publication,
            "retry_policy": "none; an indeterminate physical request remains charged at its bound",
            "price_policy": "published standard text rates, full context reservation, no cache discount",
            "streaming": False}
    if catalogue.get("experiment") == "context":
        result["experiment"] = "context"
        result["experiment_version"] = catalogue.get("experiment_version", "context-comparison/1")
        result["experiment_axis"] = "selection-load"
        result["quality_policy"] = "content, format, citations and completion; no token or price gate"
        result["cache_policy"] = "observe initial/reuse/update counters; null means unreported; no guaranteed cold/warm state"
    return result

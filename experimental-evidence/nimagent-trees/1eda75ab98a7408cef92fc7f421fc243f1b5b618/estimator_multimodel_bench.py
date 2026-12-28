#!/usr/bin/env python3
"""F8 offline multi-model estimator bench.

Reads existing docs/qa records with provider-reported prompt usage, reconstructs
missing pre-send estimates offline when logged inputs allow it, and prints a
JSON summary (gap by model and content type). Zero network. Not a nimble test.
"""

from __future__ import annotations

import argparse
import json
import math
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
QA = ROOT / "docs" / "qa"

# E4 announced bounds for content-class-v2 vs gpt-4o-mini D3 mix.
ANNOUNCED_RATIO_LO = 1.2
ANNOUNCED_RATIO_HI = 1.5
ESTIMATOR_ID = "content-class-v2"


# ── content-class-v2 (Python port of src/nimagent/utils/token_estimator.nim) ─

def _looks_like_identifier(run: str) -> bool:
    if not run:
        return False
    seen_lower = False
    for i, c in enumerate(run):
        if c == "_" or c.isdigit():
            return True
        if c.islower():
            seen_lower = True
        elif c.isupper() and seen_lower and i > 0:
            return True
    return False


def _run_tokens(run: str) -> int:
    return max(1, (len(run) + 4) // 5)


def estimate_content_class_v2(text: str) -> int:
    if not text:
        return 0
    total = 0
    punct = 0
    i = 0
    n = len(text)
    while i < n:
        c = text[i]
        if c in " \t\n\r\f\v":
            i += 1
            continue
        if c in "'\"":
            quote = c
            j = i + 1
            while j < n:
                if text[j] == "\\" and j + 1 < n:
                    j += 2
                    continue
                if text[j] == quote:
                    j += 1
                    break
                j += 1
            total += _run_tokens(text[i:j])
            i = j
            continue
        if c.isdigit():
            j = i + 1
            while j < n and (text[j].isalnum() or text[j] in "._xXbBoO"):
                j += 1
            total += _run_tokens(text[i:j])
            i = j
            continue
        if c.isalpha() or c == "_":
            j = i + 1
            while j < n and (text[j].isalnum() or text[j] == "_"):
                j += 1
            run = text[i:j]
            total += _run_tokens(run)
            i = j
            continue
        punct += 1
        i += 1
    if punct > 0:
        total += max(1, (punct + 4) // 5)
    return total


def classify_content_mix(text: str) -> dict[str, int]:
    """Token contribution by content-class category (same weights as v2)."""
    buckets = {"identifier": 0, "literal": 0, "prose": 0, "punct": 0}
    if not text:
        return buckets
    punct = 0
    i = 0
    n = len(text)
    while i < n:
        c = text[i]
        if c in " \t\n\r\f\v":
            i += 1
            continue
        if c in "'\"":
            quote = c
            j = i + 1
            while j < n:
                if text[j] == "\\" and j + 1 < n:
                    j += 2
                    continue
                if text[j] == quote:
                    j += 1
                    break
                j += 1
            buckets["literal"] += _run_tokens(text[i:j])
            i = j
            continue
        if c.isdigit():
            j = i + 1
            while j < n and (text[j].isalnum() or text[j] in "._xXbBoO"):
                j += 1
            buckets["literal"] += _run_tokens(text[i:j])
            i = j
            continue
        if c.isalpha() or c == "_":
            j = i + 1
            while j < n and (text[j].isalnum() or text[j] == "_"):
                j += 1
            run = text[i:j]
            if _looks_like_identifier(run):
                buckets["identifier"] += _run_tokens(run)
            else:
                buckets["prose"] += _run_tokens(run)
            i = j
            continue
        punct += 1
        i += 1
    if punct > 0:
        buckets["punct"] += max(1, (punct + 4) // 5)
    return buckets


def gap_row(
    *,
    model: str,
    content_type: str,
    n: int,
    estimated_sum: float | None,
    reported_sum: float,
    reconstruction: str,
    source: str,
) -> dict:
    reported_mean = reported_sum / n if n else None
    estimated_mean = (estimated_sum / n) if (estimated_sum is not None and n) else None
    ratio = None
    gap_mean = None
    over_bp = None
    if estimated_mean is not None and reported_mean and reported_mean > 0:
        ratio = estimated_mean / reported_mean
        gap_mean = estimated_mean - reported_mean
        over_bp = int(round((estimated_mean - reported_mean) * 10000 / reported_mean))
    return {
        "model": model,
        "contentType": content_type,
        "n": n,
        "estimatedSum": estimated_sum,
        "estimatedMean": estimated_mean,
        "reportedSum": reported_sum,
        "reportedMean": reported_mean,
        "ratioEstOverReported": ratio,
        "gapMeanEstMinusReported": gap_mean,
        "overReportedBp": over_bp,
        "reconstruction": reconstruction,
        "source": source,
        "withinAnnouncedBounds": (
            None
            if ratio is None
            else ANNOUNCED_RATIO_LO <= ratio <= ANNOUNCED_RATIO_HI
        ),
    }


def load_json(path: Path):
    return json.loads(path.read_text())


def inventory() -> dict:
    """Classify docs/qa records; retain only real reported prompt counters."""
    examined = []
    retained = []

    def note(path: str, status: str, reason: str, **extra):
        row = {"path": path, "status": status, "reason": reason, **extra}
        examined.append(row)
        if status == "retained":
            retained.append(row)

    # d3_campaign_report.json
    d3 = load_json(QA / "d3_campaign_report.json")
    note(
        "docs/qa/d3_campaign_report.json",
        "retained",
        "aggregate provider-reported promptTokens for gpt-4o-mini (7 calls)",
        model=d3.get("model"),
        promptTokens=d3.get("usage", {}).get("promptTokens"),
        providerCalls=d3.get("providerCalls"),
        preSendEstimate="missing per-call; reconstruct offline from D3 fixture",
    )

    # ten-editions-models.csv / .json — audit-named; no prompt tokens
    note(
        "docs/qa/ten-editions-models.csv",
        "examined_not_retained",
        "has inputBytes/outputBytes per trial; no provider-reported prompt tokens",
    )
    note(
        "docs/qa/ten-editions-models.json",
        "examined_not_retained",
        "billing micros / campaign aggregates only; no prompt token counters",
    )

    # pilot relaunch
    pilot = load_json(QA / "pilot-eur1-relaunch-20261122.json")
    note(
        "docs/qa/pilot-eur1-relaunch-20261122.json",
        "retained_reported_only",
        "per-task promptTokens for gpt-5.4-mini; no logged message text for estimate reconstruction",
        model=pilot.get("model"),
        promptTokens=pilot.get("usage", {}).get("promptTokens"),
        tasks=len(pilot.get("results", [])),
    )

    # sdk local campaign
    local = load_json(QA / "sdk_local_campaign_evidence.json")
    local_rows = [
        a
        for a in local.get("attempts", [])
        if isinstance(a.get("returned_usage"), dict)
        and (
            "prompt_tokens" in a["returned_usage"]
            or "input_tokens" in a["returned_usage"]
        )
    ]
    note(
        "docs/qa/sdk_local_campaign_evidence.json",
        "retained",
        "per-attempt returned_usage.prompt_tokens + input_bytes (qwen2.5-coder:7b)",
        models=sorted({a.get("model") for a in local_rows}),
        attempts_with_usage=len(local_rows),
        preSendEstimate="missing; reconstruct via content-class-v2 on opaque ASCII of length input_bytes (labelled proxy)",
    )

    # sdk cli real evidence
    cli = load_json(QA / "sdk_cli_real_evidence.json")
    cli_rows = []
    for a in cli.get("attempts", []) + cli.get("final_closure", {}).get("final_attempts", []):
        usage = a.get("returned_usage") or {}
        if any(k in usage for k in ("prompt_tokens", "input_tokens")):
            cli_rows.append(a)
    note(
        "docs/qa/sdk_cli_real_evidence.json",
        "retained_reported_only",
        "returned_usage prompt/input tokens for llama3.2 and qwen2.5-coder:3b; no logged request body",
        models=sorted({a.get("model") for a in cli_rows if a.get("model")}),
        attempts_with_usage=len(cli_rows),
    )

    # Stub / estimate-only receipts
    for path, reason in [
        (
            "docs/qa/composition-ci.json",
            "estimatedPromptTokens on synthetic fixtures; realPosts=0; no provider-reported prompt usage",
        ),
        (
            "docs/qa/composition-fidelity-ci.json",
            "same as composition-ci (synthetic estimates only)",
        ),
        (
            "docs/qa/integrated_pilot.json",
            "scripted estimatedPromptTokensByInference; no provider-reported prompt counters",
        ),
        (
            "docs/qa/adaptation-replay.json",
            "estimatedPromptTokens only; no reported prompt usage",
        ),
        (
            "docs/qa/corrective-replay.json",
            "estimatedPromptTokens only; no reported prompt usage",
        ),
        (
            "docs/qa/runtime_composition_ci.json",
            "stub usage.reported counters on fixture runs; not a real multi-model campaign",
        ),
        (
            "docs/qa/gemini-usage-ci.json",
            "usage.reported=false in snapshots; no usable prompt totals",
        ),
        (
            "docs/qa/pilot-eur1-20261122.json",
            "reportedUsage null (401); no prompt counters",
        ),
        (
            "docs/qa/estimator_calibration.md",
            "E4 derived reconstruction already documented; not a primary source record",
        ),
        (
            "docs/qa/wave3_verification_real.json",
            "prompt_eval_count present but request bodies not logged for content-class reconstruction; model identity not bound per count in the public receipt",
        ),
    ]:
        note(path, "examined_not_retained", reason)

    return {"examined": examined, "retained": [r for r in examined if r["status"].startswith("retained")]}


def run_d3_reconstruction(helper_bin: Path | None, rebuild: bool) -> dict:
    nim_src = ROOT / "scripts" / "qa" / "estimator_multimodel_d3_reconstruct.nim"
    out_bin = helper_bin or (ROOT / "build" / "estimator_multimodel_d3_reconstruct")
    if rebuild or not out_bin.exists():
        out_bin.parent.mkdir(parents=True, exist_ok=True)
        cmd = ["nim", "c", "--path:src", f"-o:{out_bin}", str(nim_src)]
        subprocess.run(cmd, cwd=ROOT, check=True)
    proc = subprocess.run(
        [str(out_bin)],
        cwd=ROOT,
        check=True,
        capture_output=True,
        text=True,
    )
    # stdout may contain a leading log noise if tracing was left on; take JSON object.
    text = proc.stdout
    idx = text.find("{")
    if idx < 0:
        raise RuntimeError("D3 reconstruct produced no JSON")
    return json.loads(text[idx:])


def bench_d3(recon: dict) -> tuple[dict, list[dict]]:
    d3 = load_json(QA / "d3_campaign_report.json")
    reported_sum = float(d3["usage"]["promptTokens"])
    n = int(d3["providerCalls"])
    est_sum = float(recon["estimateSum"])
    row = gap_row(
        model=d3["model"],
        content_type="coder_agent_mix_messages_tools",
        n=n,
        estimated_sum=est_sum,
        reported_sum=reported_sum,
        reconstruction="offline_d3_fixture_jekInferenceStarted",
        source="docs/qa/d3_campaign_report.json",
    )
    # Content-type mix from reconstructed message previews.
    mix_totals = {"identifier": 0, "literal": 0, "prose": 0, "punct": 0}
    content_rows = []
    for mission in recon.get("missions", []):
        for sample in mission.get("contentSamples", []):
            preview = sample.get("joinedPreview") or ""
            buckets = classify_content_mix(preview)
            for k, v in buckets.items():
                mix_totals[k] += v
    mix_sum = sum(mix_totals.values()) or 1
    for kind, tokens in mix_totals.items():
        content_rows.append(
            {
                "model": d3["model"],
                "contentType": kind,
                "estimatedTokensInPreviews": tokens,
                "shareOfPreviewEstimate": round(tokens / mix_sum, 4),
                "note": "classification over reconstructed message previews (not provider-reported)",
            }
        )
    return row, content_rows


def bench_sdk_local() -> list[dict]:
    data = load_json(QA / "sdk_local_campaign_evidence.json")
    by_model: dict[str, list[dict]] = {}
    for a in data.get("attempts", []):
        usage = a.get("returned_usage") or {}
        reported = usage.get("prompt_tokens", usage.get("input_tokens"))
        if reported is None:
            continue
        model = a.get("model") or "unknown"
        by_model.setdefault(model, []).append(
            {
                "reported": int(reported),
                "input_bytes": int(a.get("input_bytes") or 0),
            }
        )
    rows = []
    for model, items in sorted(by_model.items()):
        reported_sum = sum(i["reported"] for i in items)
        # Opaque-bytes proxy: content-class-v2 on ASCII 'x' * input_bytes is wrong
        # composition; use a mixed proxy string of the same length when possible.
        est_sum = 0
        for i in items:
            nbytes = i["input_bytes"]
            if nbytes <= 0:
                continue
            # Alternate id-ish and prose-ish fragments to approximate agent wire text.
            chunk = ("tool_call_inspectRepo " * 3 + '{"path":"src/target.nim"} ')
            proxy = (chunk * ((nbytes // len(chunk)) + 1))[:nbytes]
            est_sum += estimate_content_class_v2(proxy)
        rows.append(
            gap_row(
                model=model,
                content_type="opaque_wire_bytes_proxy",
                n=len(items),
                estimated_sum=float(est_sum),
                reported_sum=float(reported_sum),
                reconstruction="content-class-v2 on length-matched mixed ASCII proxy from input_bytes",
                source="docs/qa/sdk_local_campaign_evidence.json",
            )
        )
    return rows


def bench_reported_only() -> list[dict]:
    rows = []
    pilot = load_json(QA / "pilot-eur1-relaunch-20261122.json")
    results = [r for r in pilot.get("results", []) if r.get("promptTokens")]
    if results:
        rows.append(
            gap_row(
                model=pilot["model"],
                content_type="coder_edit_campaign_aggregate",
                n=len(results),
                estimated_sum=None,
                reported_sum=float(sum(r["promptTokens"] for r in results)),
                reconstruction="not_reconstructible_no_logged_message_text",
                source="docs/qa/pilot-eur1-relaunch-20261122.json",
            )
        )

    cli = load_json(QA / "sdk_cli_real_evidence.json")
    by_model: dict[str, list[int]] = {}
    seen_ids = set()
    for a in cli.get("attempts", []) + cli.get("final_closure", {}).get("final_attempts", []):
        aid = a.get("attempt_id")
        if aid and aid in seen_ids:
            continue
        if aid:
            seen_ids.add(aid)
        usage = a.get("returned_usage") or {}
        reported = usage.get("prompt_tokens", usage.get("input_tokens"))
        if reported is None:
            continue
        model = a.get("model") or "unknown"
        by_model.setdefault(model, []).append(int(reported))
    for model, vals in sorted(by_model.items()):
        rows.append(
            gap_row(
                model=model,
                content_type="short_cli_chat",
                n=len(vals),
                estimated_sum=None,
                reported_sum=float(sum(vals)),
                reconstruction="not_reconstructible_no_logged_request_body",
                source="docs/qa/sdk_cli_real_evidence.json",
            )
        )
    return rows


def decide(model_rows: list[dict]) -> dict:
    """Bounded decision: one versioned recalibration only on documented instability."""
    measurable = [
        r
        for r in model_rows
        if r.get("ratioEstOverReported") is not None
        and r.get("reconstruction")
        and not str(r["reconstruction"]).startswith("not_reconstructible")
        # Prefer primary D3 reconstruct over opaque proxy for the instability gate.
        and r.get("contentType") == "coder_agent_mix_messages_tools"
    ]
    # Also consider non-proxy reconstructions only; opaque proxies are informational.
    unstable = []
    for r in measurable:
        ratio = r["ratioEstOverReported"]
        if ratio < ANNOUNCED_RATIO_LO or ratio > ANNOUNCED_RATIO_HI:
            unstable.append(r)
    if unstable:
        return {
            "action": "versioned_recalibration_authorized",
            "estimatorBefore": ESTIMATOR_ID,
            "reason": "reconstructible model gap exceeded announced bounds",
            "unstable": unstable,
            "announcedBounds": [ANNOUNCED_RATIO_LO, ANNOUNCED_RATIO_HI],
        }
    return {
        "action": "leave_estimator_unchanged",
        "estimator": ESTIMATOR_ID,
        "reason": (
            "no reconstructible multi-model gap exceeded announced E4 bounds "
            f"[{ANNOUNCED_RATIO_LO}×–{ANNOUNCED_RATIO_HI}×]; stability consigned"
        ),
        "measurablePrimaryRows": len(measurable),
        "announcedBounds": [ANNOUNCED_RATIO_LO, ANNOUNCED_RATIO_HI],
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--helper-bin",
        type=Path,
        default=None,
        help="path to compiled D3 reconstruct helper",
    )
    parser.add_argument(
        "--rebuild-helper",
        action="store_true",
        help="force rebuild of the Nim D3 reconstruct helper",
    )
    parser.add_argument(
        "--skip-d3-helper",
        action="store_true",
        help="skip Nim helper (use only JSON records / proxies)",
    )
    args = parser.parse_args(argv)

    inv = inventory()
    model_rows: list[dict] = []
    content_rows: list[dict] = []
    d3_recon = None
    if not args.skip_d3_helper:
        d3_recon = run_d3_reconstruction(args.helper_bin, args.rebuild_helper)
        d3_row, content_rows = bench_d3(d3_recon)
        model_rows.append(d3_row)
    model_rows.extend(bench_sdk_local())
    model_rows.extend(bench_reported_only())
    decision = decide(model_rows)

    out = {
        "lot": "F8",
        "estimatorId": ESTIMATOR_ID,
        "network": "none",
        "announcedBoundsEstOverReported": [ANNOUNCED_RATIO_LO, ANNOUNCED_RATIO_HI],
        "inventory": inv,
        "d3Reconstruction": {
            "estimateCount": None if d3_recon is None else d3_recon.get("estimateCount"),
            "estimateSum": None if d3_recon is None else d3_recon.get("estimateSum"),
            "estimateMean": None if d3_recon is None else d3_recon.get("estimateMean"),
        },
        "byModel": model_rows,
        "contentTypeMixFromD3Previews": content_rows,
        "decision": decision,
    }
    json.dump(out, sys.stdout, indent=2, sort_keys=False)
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

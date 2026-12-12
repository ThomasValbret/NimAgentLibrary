"""Pinned v3 sources, explicit transport instrumentation, and separate rescoring.

The original SDK/harness worktrees and oracle verdicts are never edited. The
adapter changes only transport destination and records the post-run policy.
It is a new, hashed adapter, not a claim of byte-identical historical execution.
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import re
import sys
from collections import Counter

import campaign as offline
from campaign_plan import V3_HARNESS, V3_SDK, sha256

ARMS = ("baseline", "reviewOnly", "cognition", "executive")
ORACLE_VERSION = "nimagent-v3-rescore/2"
PUBLICATION_SHA = "16d95a544de21f009e629f12f7380e6bda955e8b"


def retention_content(answer):
    """Check every reported number and every attributed retention assertion.

    Supplementary quotations of the two known fixture clauses are evidence,
    not a new factual answer. Negation, uncertainty, extra/reversed values or
    conflicting source attributions remain failures.
    """
    text = re.sub(r"<[^>]*>", "", answer).lower()
    if re.search(r"\b(not|false|wrong|incorrect|maybe|unknown|uncertain)\b", text):
        return False
    numbers = re.findall(r"\b\d+\b", text)
    if not numbers or set(numbers) - {"30", "90"}:
        return False
    pairs = re.findall(r"(\d+)(?:\s+days)?\s*/\s*(\d+)(?:\s+days)?", text)
    if any(pair != ("30", "90") for pair in pairs):
        return False
    claims = {}
    for label, expected in (("local", "30"), ("remote", "90")):
        claims[label] = re.findall(label + r"\s+(?:retention(?:\s+value)?\s*(?:is|:)\s*|:\s*)(\d+)\b", text)
        if any(value != expected for value in claims[label]):
            return False
    return bool(pairs) or bool(claims["local"] and claims["remote"])


def rescore(original):
    """Strict finite grammars separate content from requested exact formatting."""
    case = original.get("case", {}).get("id", "")
    checks = dict(original.get("checks", {}))
    runs = original.get("runs", [])
    answer = runs[-1].get("text", "").strip() if runs else ""
    formatted = True
    original_pass = original.get("verdict") == "PASS"
    if case == "R3":
        formatted = answer == "30/90"
        checks["values"] = retention_content(answer)
    elif case == "K10":
        formatted = answer == "41/73;missing"
        checks["answer"] = bool(re.fullmatch(r"41\s*/\s*73\s*;\s*missing", answer))
    elif case == "X1":
        formatted = answer == "ORBIT-123/VEGA-789"
        checks["answer"] = bool(re.fullmatch(
            r"(?:AXIS_FIRST:\s*)?ORBIT-123\s*/\s*(?:AXIS_SECOND:\s*)?VEGA-789", answer))
    elif case == "C2":
        delegation = original.get("delegation", {})
        children = delegation.get("children", [])
        checks["suspended"] = (delegation.get("status") == "rsPartial" and
            delegation.get("code") == "delegation_incomplete" and len(children) == 1 and
            children[0].get("status") == "rsSuspended" and
            children[0].get("code") == "provider_send_registry_exhausted")
    # K8 stays strict: A,B,C is a content error; C is Pareto-dominated.
    # R4 keeps all original failures. reviewOnly cannot run researchDeep.
    applicable = not (case == "R4" and original.get("arm") == "reviewOnly")
    completed_capture = original.get("capture_complete") is True
    dimensions = original.get("dimensions", {})
    completion = dimensions.get("completion", {})
    authority = dimensions.get("authority", {})
    if case == "C2":
        completion = dict(completion, suspended=checks.get("suspended", False))
    content = (completed_capture and bool(checks) and all(value is True for value in checks.values()))
    completed = all(v is True for v in completion.values())
    authorized = all(v is True for v in authority.values())
    return {"oracle_version": ORACLE_VERSION, "original_verdict": original.get("verdict", "NOT_QUALIFIED"),
            "original_pass": original_pass, "content_pass": content,
            "format_pass": formatted, "completion_pass": completed,
            "authority_pass": authorized,
            "eligible": applicable, "capture_complete": completed_capture,
            "rescore_checks": checks,
            "strict_pass": content and formatted and completed and authorized and applicable}


def historical_catalogue(raw):
    cases = [{"id": row["id"], "comparable": row["comparable"],
              "eligible_architectures": [arm for arm in ARMS if not (row["id"] == "R4" and arm == "reviewOnly")],
              "caps": {"max_posts": row["max_posts"], "max_steps": row["max_steps"],
                       "max_tool_calls": row["max_steps"] * 2}}
             for row in raw if row["readiness"] == "runnable"]
    return {"protocol": "nimagent-historical-catalogue/1", "version": "v3",
            "architectures": list(ARMS), "cases": cases, "oracle_version": ORACLE_VERSION,
            "original_oracle_version": "3.0.0", "sdk_sha": V3_SDK, "harness_sha": V3_HARNESS,
            "transport_adapter": "loopback destination, standard tier, post-run policy witness"}


def pinned_worktree(repo, output, directory, revision, env):
    try:
        found = offline.git(repo, "rev-parse", "--verify", revision + "^{commit}", env=env)
    except offline.CampaignError:
        offline.git(repo, "fetch", "origin", revision, env=env)
        found = offline.git(repo, "rev-parse", "--verify", revision + "^{commit}", env=env)
    if found != revision:
        raise offline.CampaignError("Historical commit does not match the immutable pin")
    target = output / directory
    if not target.exists():
        offline.git(repo, "worktree", "add", "--detach", str(target), revision, env=env)
    if target.is_symlink() or offline.clean_revision(target, env) != revision:
        raise offline.CampaignError("Historical source is not the frozen clean worktree")
    return target


def rescore_published_v3(repo, output, env):
    """Re-read six historical oracle families, preserving every original byte."""
    published = pinned_worktree(repo, output, "v3-published", PUBLICATION_SHA, env)
    root = published / "docs/qa/campagne_v3_tri_modele_20261211"
    families = {"R3", "K10", "X1", "C2", "K8", "R4"}
    rows = []
    for path in sorted(root.glob("*/*/receipt.json")):
        case = path.parent.name.partition("-")[0]
        if case not in families:
            continue
        source_hash = offline.file_hash(path)
        original = offline.read_json(path)
        score = rescore(original)
        rows.append({"source_path": path.relative_to(published).as_posix(),
                     "source_sha256": source_hash, "case_id": case,
                     "model": original.get("model"), "architecture": original.get("arm"),
                     **score})
        if offline.file_hash(path) != source_hash:
            raise offline.CampaignError("Historical receipt changed during rescoring")
    if {row["case_id"] for row in rows} != families:
        raise offline.CampaignError("Published v3 oracle evidence is incomplete")
    counts = {}
    for case in sorted(families):
        group = [row for row in rows if row["case_id"] == case]
        counts[case] = {"records": len(group), "original_pass": sum(row["original_pass"] for row in group),
                       "content_pass": sum(row["content_pass"] for row in group),
                       "format_pass": sum(row["format_pass"] for row in group),
                       "eligible": sum(row["eligible"] for row in group)}
    result = {"protocol": ORACLE_VERSION, "publication_sha": PUBLICATION_SHA,
              "sdk_sha": V3_SDK, "harness_sha": V3_HARNESS, "paid_requests": 0,
              "originals_unchanged": True, "counts": counts, "receipts": rows}
    offline.freeze_plan(output / "historical-rescore-v2.json", result)
    return result


def prepare_historical_worker(current, output, env, stage):
    harness = pinned_worktree(current, output, "v3-harness", V3_HARNESS, env)
    sdk = pinned_worktree(current, output, "v3-sdk", V3_SDK, env)
    adapter = offline.private_subdirectory(output / "historical-adapter")
    source_files = ("live_campaign.nim", "catalog.nim", "structured_cases.nim", "oracles.nim", "test_oracles.nim")
    original_hashes, adapter_hashes = {}, {}
    for name in source_files:
        source = harness / "tests/campaigns" / name
        content = source.read_text()
        original_hashes[name] = offline.file_hash(source)
        if name == "live_campaign.nim":
            before = 'result = newOpenAIProvider(apiKey = getEnv("OPENAI_API_KEY"), model = model)'
            after = ('result = newOpenAIProvider(apiKey = getEnv("OPENAI_API_KEY"), model = model,\n'
                     '    baseUrl = getEnv("NIMAGENT_CAMPAIGN_GATEWAY"))\n'
                     '  OpenAIProvider(result).standardServiceTier = true')
            witness = '      captureAgent(a,dir)'
            if content.count(before) != 1 or content.count(witness) != 1:
                raise offline.CampaignError("Pinned historical instrumentation anchors differ")
            content = content.replace(before, after).replace(witness,
                '      receipt["effective_policy_after"] = assertArm(a,arm)\n' + witness)
        target = adapter / name
        if target.exists() and target.read_text() != content:
            raise offline.CampaignError("Historical adapter changed after preparation")
        if not target.exists():
            target.write_text(content)
        adapter_hashes[name] = offline.file_hash(target)
    binary = output / "worker-bin/v3-live"
    controls = output / "worker-bin/v3-oracles"
    for name, target in (("live_campaign.nim", binary), ("test_oracles.nim", controls)):
        stage(output, "historical-compile-" + target.name,
              ["nim", "c", "--mm:orc", "-d:ssl", "--path:" + str(sdk / "src"),
               "--nimcache:" + str(output / "compiler-cache" / target.name),
               "-o:" + str(target), str(adapter / name)], cwd=harness, env=env, timeout=300, artifact=target)
    stage(output, "historical-original-oracles", [str(controls)], cwd=harness, env=env, timeout=60)
    stage(output, "historical-original-preflight", [str(binary), "--preflight"], cwd=harness, env=env, timeout=60)
    raw = [json.loads(line) for line in offline.capture([str(binary), "--list"], cwd=harness, env=env).splitlines()]
    catalogue = historical_catalogue(raw)
    offline.freeze_plan(adapter / "provenance.json", {"sdk_sha": V3_SDK, "harness_sha": V3_HARNESS,
                       "original_sha256": original_hashes, "adapted_sha256": adapter_hashes,
                       "instrumentation": catalogue["transport_adapter"]})
    # The entry point is versioned; only its absolute resource paths are bound
    # in this private launcher. No user-controlled text is executed as shell.
    worker = output / "worker-bin/campaign-worker"
    script = current / "scripts/qa/campaign_history_worker.py"
    wrapper = ("#!" + sys.executable + "\nimport sys\nsys.path.insert(0," + repr(str(script.parent)) + ")\n"
               "from campaign_history_worker import main\nraise SystemExit(main(" + repr(str(binary)) + ","
               + repr(str(catalogue)) + "))\n")
    if worker.exists() and worker.read_text() != wrapper:
        raise offline.CampaignError("Historical entry point changed")
    if not worker.exists():
        worker.write_text(wrapper)
        worker.chmod(0o700)
    return worker, catalogue, {"worker_sha256": offline.file_hash(worker),
                "historical_binary_sha256": offline.file_hash(binary),
                "transport_adapter_sha256": sha256(adapter_hashes)}, sdk

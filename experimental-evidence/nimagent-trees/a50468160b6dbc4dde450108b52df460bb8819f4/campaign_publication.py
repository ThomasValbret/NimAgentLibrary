"""Allowlisted, resumable Git publication for the human campaign operator.

No provider request is made here. Public files are projections, never copies of
private logs, prompts, HTTP bodies or workspaces. The caller holds its campaign
lock and records every temporary resource in owner.json before creating it.
Only the three disposable roots named in CLEANUP_ROOTS can be removed here;
SDK worktrees and all durable evidence stay with their owning lifecycle.
"""

from collections import Counter
from collections.abc import Mapping
from contextlib import contextmanager
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shutil
import signal
import stat
import subprocess
import tempfile
from urllib.parse import urlsplit
import uuid

from campaign_credentials import sanitized_environment


PROTOCOL = "nimagent-campaign-publication/1"
OWNER_PROTOCOL = "nimagent-live-campaign/1"
CLEANUP_ROOTS = frozenset(("scratch", "compiler-cache", "worker-bin"))
MAX_BYTES = 16 * 1024 * 1024
MAX_RECORDS = 10000
GIT_TIMEOUT = 60
_ID = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.:+/@-]{0,255}\Z")
_CAMPAIGN = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,95}\Z")
_HASH = re.compile(r"[0-9a-f]{40}(?:[0-9a-f]{24})?\Z")
WORKER_CHECKS = frozenset((
    "answer_format_applicable", "code_hidden_tests", "code_oracle_available", "code_unchanged_files",
    "research_controlled_sources", "research_correct_values", "research_local_acquired",
    "research_remote_acquired", "research_searched", "memory_answer_current", "memory_current_context",
    "memory_distinct_processes", "memory_old_source_invalidated", "memory_revision_changed", "memory_scope_isolated",
    "procedure_candidate_hidden", "procedure_heldout_verified", "procedure_negative_scope", "procedure_promoted",
    "procedure_reopened", "procedure_reused", "procedure_training_verified", "resume_checkpoint_completed",
    "resume_controlled_stop", "resume_distinct_processes", "resume_durable_budgets", "resume_effect_confirmed",
    "resume_same_session", "resume_single_effect", "resume_value_verified", "resume_source_read", "resume_receipt_read",
))
_SECRET_PATTERNS = tuple(re.compile(pattern, re.I) for pattern in (
    r"\bsk-(?:proj-|svcacct-)?[A-Za-z0-9_-]{16,}",
    r"\bgh[pousr]_[A-Za-z0-9]{20,}",
    r"\bgithub_pat_[A-Za-z0-9_]{20,}",
    r"\bAKIA[0-9A-Z]{16}\b",
    r"-----BEGIN (?:[A-Z ]+ )?PRIVATE KEY-----",
    r"\bBearer\s+\S+",
    r"\b(?:[A-Z_]*API_KEY|access_token|client_secret|password)\s*[:=]\s*[^\s,}]+",
    r"https?://[^\s/@:]+:[^\s/@]+@",
))


class PublicationError(ValueError):
    """An operator error that never embeds payloads, key values or Git output."""


def _encoded(value):
    try:
        data = (json.dumps(value, indent=2, sort_keys=True, allow_nan=False) + "\n").encode()
    except (TypeError, ValueError):
        raise PublicationError("Publication input must be finite JSON data") from None
    if len(data) > MAX_BYTES:
        raise PublicationError("Publication data exceeds the size limit")
    return data


def _digest(value):
    try:
        data = json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False).encode()
    except (TypeError, ValueError):
        raise PublicationError("Publication input must be finite JSON data") from None
    if len(data) > MAX_BYTES:
        raise PublicationError("Publication input exceeds the size limit")
    return hashlib.sha256(data).hexdigest()


def _hash(data):
    return hashlib.sha256(data).hexdigest()


def _object(value):
    if not isinstance(value, Mapping) or any(not isinstance(key, str) for key in value):
        raise PublicationError("Publication record must be an object with string keys")
    return value


def _list(value):
    if not isinstance(value, (list, tuple)) or len(value) > MAX_RECORDS:
        raise PublicationError("Publication records must be a bounded list")
    return value


def _simple(value, fields, *, numbers=(), booleans=(), hashes=(), identifiers=(), nullable=()):
    value = _object(value)
    result = {}
    for key in sorted(set(fields) & value.keys()):
        item = value[key]
        if item is None and key in nullable:
            result[key] = None
            continue
        if key in numbers:
            if item is not None and (isinstance(item, bool) or not isinstance(item, (int, float))
                                     or not math.isfinite(item) or item < 0):
                raise PublicationError("Invalid numeric publication field")
        elif key in booleans:
            if not isinstance(item, bool):
                raise PublicationError("Invalid boolean publication field")
        elif not isinstance(item, str) or len(item) > 4096:
            raise PublicationError("Invalid textual publication field")
        elif key in hashes and not _HASH.fullmatch(item):
            raise PublicationError("Invalid publication fingerprint")
        elif key in identifiers and not _ID.fullmatch(item):
            raise PublicationError("Invalid publication identifier")
        result[key] = item
    return result


def _identifiers(values):
    result = []
    for value in _list(values):
        if not isinstance(value, str) or not _ID.fullmatch(value):
            raise PublicationError("Invalid publication identifier list")
        result.append(value)
    return result


from harness_graph_evidence import configuration_graph

def _configuration(value):
    booleans = {"cognition", "review", "metacognition", "compute", "computeRegistered",
                "finalization", "postures", "executable_procedures", "polymorphism", "compute_registered"}
    result = _simple(value, booleans | {"model"}, booleans=booleans, identifiers={"model"})
    if "methods" in value:
        result["methods"] = _identifiers(value["methods"])
    graph = configuration_graph(value)
    if graph is not None: result["harness_graph"] = graph
    return result


def _public_plan(plan):
    numbers = {"budget_usd_micros", "max_posts", "repetitions", "timeout_seconds", "request_seconds", "job_seconds"}
    hashes = {"sdk_sha", "harness_sha", "operator_sha", "catalogue_sha256", "preflight_summary_sha256"}
    fields = numbers | hashes | {"protocol", "campaign_id", "version", "oracle_version", "currency",
                                "retry_policy", "price_policy", "streaming", "experiment", "experiment_version",
                                "experiment_axis", "quality_policy", "cache_policy"}
    result = _simple(plan, fields, numbers=numbers, hashes=hashes,
                     booleans={"streaming"}, identifiers={"protocol", "campaign_id", "version", "oracle_version", "currency"})
    for key in ("protocol", "campaign_id", "sdk_sha", "harness_sha"):
        if key not in result:
            raise PublicationError("Publication plan is missing its frozen identity")
    if not _CAMPAIGN.fullmatch(result["campaign_id"]):
        raise PublicationError("Invalid campaign publication path")
    if "toolchain" in plan:
        result["toolchain"] = _simple(plan["toolchain"],
            {"nim", "nimble", "python", "system", "machine", "platform"})
    if "provider_budgets_usd_micros" in plan:
        result["provider_budgets_usd_micros"] = _simple(plan["provider_budgets_usd_micros"],
            {"openai", "ollama"}, numbers={"openai", "ollama"})
    if "provider_budget_carryover_usd_micros" in plan:
        result["provider_budget_carryover_usd_micros"] = _simple(plan["provider_budget_carryover_usd_micros"],
            {"openai", "ollama"}, numbers={"openai", "ollama"})
    if "budget_lineage" in plan:
        lineage = plan["budget_lineage"]
        lineage_hashes = {"source_plan_sha256", "source_summary_sha256", "source_attempts_sha256"}
        lineage_numbers = {"source_attempts", "unresolved_attempts"}
        result["budget_lineage"] = _simple(lineage,
            lineage_hashes | lineage_numbers | {"source_campaign_id", "policy"}, hashes=lineage_hashes,
            numbers=lineage_numbers, identifiers={"source_campaign_id"})
        if "applied_budget_allowances" in lineage:
            result["budget_lineage"]["applied_budget_allowances"] = _identifiers(lineage["applied_budget_allowances"])
        if "budget_allowance" in lineage:
            allowance_numbers = {"available_usd_micros", "previous_ceiling_usd_micros", "revised_ceiling_usd_micros"}
            result["budget_lineage"]["budget_allowance"] = _simple(lineage["budget_allowance"],
                allowance_numbers | {"id", "provider", "requested_eur", "fx_date", "reference_usd_per_eur", "fx_source", "scope"},
                numbers=allowance_numbers, identifiers={"id", "provider"})
    if plan.get("experiment") == "context":
        catalogue = _object(plan.get("catalogue", {}))
        case_numbers = {"corpus_target_tokens", "estimated_tokens", "source_bytes", "updated_source_bytes",
                        "document_count", "question_count", "context_limit_tokens", "composer_document_limit",
                        "max_posts", "max_steps", "max_tool_calls", "max_completion_tokens", "request_seconds", "processes"}
        case_hashes = {"case_hash", "corpus_sha256", "updated_corpus_sha256"}
        result["context_cases"] = [_simple(case, case_numbers | case_hashes | {"id", "token_estimate_method"},
            numbers=case_numbers, hashes=case_hashes, identifiers={"id"}) for case in _list(catalogue.get("cases", []))]
    if "binaries" in plan:
        names = {"worker_sha256", "historical_binary_sha256", "transport_adapter_sha256"}
        result["binaries"] = _simple(plan["binaries"], names, hashes=names)
    if "budget_reference" in plan:
        reference = _object(plan["budget_reference"])
        result["budget_reference"] = _simple(reference,
            {"fx_date", "reference_usd_per_eur", "fx_source", "policy", "scope"})
        for key in ("requested_eur", "api_ceiling_usd"):
            if key in reference:
                result["budget_reference"][key] = _simple(reference[key], {"openai", "ollama"})
    lane_numbers = {"context_tokens_bound", "max_completion_tokens", "budget_usd_micros",
                    "max_posts", "input_usd_micros_per_million", "output_usd_micros_per_million",
                    "cached_input_usd_micros_per_million"}
    result["lanes"] = []
    for lane in _list(plan.get("lanes", [])):
        clean = _simple(lane, lane_numbers | {"id", "provider", "protocol", "base_url", "model", "model_digest", "digest_reported",
                        "price_source", "context_source", "price_date", "service_tier", "profile", "announced_shutdown_date",
                        "use_max_completion_tokens", "reasoning_effort", "openai_tool_reasoning_effort"},
                        numbers=lane_numbers, booleans={"digest_reported", "use_max_completion_tokens"},
                        identifiers={"id", "provider", "protocol", "model"},
                        nullable={"model_digest", "reasoning_effort", "service_tier"})
        if "base_url" in clean:
            url = urlsplit(clean["base_url"])
            if url.scheme not in ("http", "https") or not url.hostname or url.username or url.password or url.query or url.fragment:
                raise PublicationError("Provider endpoint cannot be published safely")
        result["lanes"].append(clean)
    job_numbers = {"repetition", "round", "max_posts", "max_steps", "max_tool_calls", "pair_position",
                   "scenario_seed", "context_limit_tokens", "corpus_target_tokens", "composer_document_limit"}
    job_ids = {"id", "lane_id", "case_id", "architecture", "composition_policy", "pair_id"}
    job_hashes = {"corpus_sha256", "updated_corpus_sha256"}
    result["jobs"] = [_simple(job, job_numbers | job_ids | job_hashes | {"eligible"},
        numbers=job_numbers, booleans={"eligible"}, identifiers=job_ids, hashes=job_hashes)
        for job in _list(plan.get("jobs", []))]
    ids = [job.get("id") for job in result["jobs"]]
    if None in ids or len(ids) != len(set(ids)):
        raise PublicationError("Publication plan has missing or duplicate jobs")
    return result


def _context_checks(value):
    numbers = {"corpus_target_tokens", "context_limit_tokens", "question_count", "completed_questions",
               "composer_document_limit"}
    hashes = {"initial_corpus_sha256", "updated_corpus_sha256"}
    booleans = {"quality_success", "citations_pass"}
    result = _simple(value, numbers | hashes | booleans | {"composition_policy"},
                     numbers=numbers, hashes=hashes, booleans=booleans, identifiers={"composition_policy"})
    if "steps" in value:
        flags = {"content_pass", "format_pass", "citations_pass", "completion_pass"}
        counts = {"matched_facts", "total_facts"}
        names = {"stage", "question_id", "failure_code"}
        result["steps"] = [_simple(row, flags | counts | names, numbers=counts, booleans=flags,
            identifiers={"stage", "question_id"}) for row in _list(value["steps"])]
    return result


def _context_metrics(value):
    result = {}
    if "calls" in value:
        counts = {"index", "input_tokens", "output_tokens", "cached_prompt_tokens", "reasoning_tokens", "reported_total_tokens"}
        names = {"stage", "status", "manifest_id"}
        result["calls"] = []
        for row in _list(value["calls"]):
            # Legacy task inferences may not use a decision-context manifest.
            # Absence stays null rather than blocking publication after a run.
            normalized = dict(row)
            if normalized.get("manifest_id") == "":
                normalized["manifest_id"] = None
            result["calls"].append(_simple(normalized, counts | names, numbers=counts, identifiers=names,
                nullable={"manifest_id"}))
    if "context_manifests" in value:
        counts = {"step", "context_limit_tokens", "usable_input_tokens", "reserved_output_tokens", "estimated_prompt_tokens",
                  "fixed_overhead_tokens", "tool_schema_tokens", "source_tokens", "stable_prefix_bytes",
                  "omitted_fragments_count", "selected_tool_count", "selected_turn_count", "omitted_turn_count",
                  "recalled_read_fragments", "refreshed_read_fragments", "linked_reference_fragments"}
        hashes = {"stable_prefix_sha256", "tool_schema_sha256"}
        names = {"manifest_id", "stage", "budget_failure_code"}
        manifests = []
        for row in _list(value["context_manifests"]):
            clean = _simple(row, counts | hashes | names, numbers=counts, hashes=hashes,
                identifiers={"manifest_id", "stage"})
            fragment_numbers = {"start_line", "end_line", "total_lines", "estimated_tokens"}
            fragment_hashes = {"fragment_id_sha256", "revision_sha256"}
            flags = {"complete_source", "complete_lines"}
            clean["included_fragments"] = [_simple(fragment, fragment_numbers | fragment_hashes | flags,
                numbers=fragment_numbers, hashes=fragment_hashes, booleans=flags)
                for fragment in _list(row.get("included_fragments", []))]
            manifests.append(clean)
        result["context_manifests"] = manifests
    return result


def _public_receipts(receipts, jobs):
    if isinstance(receipts, Mapping):
        receipts = list(receipts.values())
    booleans = {"content_pass", "format_pass", "completion_pass", "authority_pass", "financial_indeterminate"}
    numbers = {"elapsed_seconds", "repetition", "round", "pair_position", "corpus_target_tokens"}
    hashes = {"receipt_sha256", "original_receipt_sha256", "result_sha256",
              "log_sha256", "private_evidence_sha256"}
    fields = booleans | numbers | hashes | {"id", "job_id", "case_id", "architecture", "status", "failure_class",
        "lane_id", "oracle_version", "original_oracle_version", "original_verdict", "pair_id", "composition_policy"}
    metric_numbers = {"provider_posts", "inferences", "tool_calls", "input_tokens", "output_tokens",
                      "reported_total_tokens", "derived_total_tokens", "elapsed_ms", "processes",
                      "cached_prompt_tokens", "reasoning_tokens"}
    result = []
    for receipt in _list(receipts):
        clean = _simple(receipt, fields, numbers=numbers, booleans=booleans,
            hashes=hashes, identifiers=fields - booleans - hashes - numbers,
            nullable={"private_evidence_sha256"})
        if not clean.get("id") or clean.get("job_id") not in jobs or not clean.get("status"):
            raise PublicationError("Receipt does not identify a frozen job")
        for key in ("configured_before", "configured_after"):
            if key in receipt:
                clean[key] = [_configuration(value) for value in _list(receipt[key])]
        if "effective_configuration" in receipt:
            clean["effective_configuration"] = (_configuration(receipt["effective_configuration"])
                if receipt["effective_configuration"] is not None else None)
        if "metrics" in receipt:
            metric_flags = {"usage_complete", "cached_usage_complete", "reasoning_usage_complete", "auxiliary_usage_unattributed"}
            clean["metrics"] = _simple(receipt["metrics"], metric_numbers | metric_flags,
                numbers=metric_numbers, booleans=metric_flags)
            clean["metrics"].update(_context_metrics(receipt["metrics"]))
        if "checks" in receipt:
            clean["checks"] = _simple(receipt["checks"], WORKER_CHECKS, booleans=WORKER_CHECKS)
            if "composition_policy" in receipt["checks"]:
                clean["checks"].update(_context_checks(receipt["checks"]))
        result.append(clean)
    if len({receipt["id"] for receipt in result}) != len(result):
        raise PublicationError("Duplicate public receipt identity")
    return sorted(result, key=lambda receipt: receipt["id"])


def _public_budget(budget, campaign_id, plan_sha256):
    budget = _object(budget)
    summary = _object(budget.get("summary", {}))
    numbers = {"budget_usd_micros", "max_posts", "reserved_posts", "accounted_usd_micros", "remaining_usd_micros",
               "carryover_usd_micros", "current_campaign_usd_micros"}
    fields = numbers | {"protocol", "campaign_id", "plan_sha256", "authorization_sha256", "cleanup_allowed"}
    result = {"summary": _simple(summary, fields, numbers=numbers, booleans={"cleanup_allowed"},
        hashes={"plan_sha256", "authorization_sha256"}, identifiers={"protocol", "campaign_id"}), "attempts": []}
    if result["summary"].get("campaign_id") != campaign_id or result["summary"].get("plan_sha256") != plan_sha256:
        raise PublicationError("Budget identity differs from the frozen campaign")
    statuses = {"reserved", "settled", "unknown", "auth_failed"}
    if "counts" in summary:
        result["summary"]["counts"] = _simple(summary["counts"], statuses, numbers=statuses)
    if "unresolved_attempt_ids" in summary:
        result["summary"]["unresolved_attempt_ids"] = _identifiers(summary["unresolved_attempt_ids"])
    if "lanes" in summary:
        result["summary"]["lanes"] = [_simple(lane, numbers | {"lane_id", "auth_failed", "configuration_rejected"},
            numbers=numbers, booleans={"auth_failed", "configuration_rejected"}, identifiers={"lane_id"}) for lane in _list(summary["lanes"])]
    if "providers" in summary:
        provider_numbers = numbers - {"max_posts"}
        result["summary"]["providers"] = [_simple(provider, provider_numbers | {"provider", "auth_failed"},
            numbers=provider_numbers, booleans={"auth_failed"}, identifiers={"provider"})
            for provider in _list(summary["providers"])]
    attempt_numbers = {"ordinal", "reserved_usd_micros", "charged_usd_micros", "accounted_usd_micros",
                       "http_status", "prompt_tokens", "completion_tokens", "total_tokens", "cached_prompt_tokens",
                       "reasoning_tokens", "estimated_usd_micros"}
    diagnostics = {"provider_error_type", "provider_error_code", "provider_error_param"}
    attempt_fields = attempt_numbers | {"attempt_id", "job_id", "lane_id", "request_sha256", "status",
                                      "response_id", "usage_reported", "reason"} | diagnostics
    for attempt in _list(budget.get("attempts", [])):
        result["attempts"].append(_simple(attempt, attempt_fields, numbers=attempt_numbers,
            booleans={"usage_reported"}, hashes={"request_sha256"},
            identifiers={"attempt_id", "job_id", "lane_id", "status", "response_id", "reason"} | diagnostics,
            nullable={"response_id", "reason"} | diagnostics))
    return result


def _scan(value, secrets=()):
    if isinstance(secrets, Mapping):
        secrets = secrets.values()
    if isinstance(secrets, str):
        raise PublicationError("Secret scanning requires a sequence, not one string")
    actual = tuple(secrets)
    if any(not isinstance(item, str) or not item for item in actual):
        raise PublicationError("Secret scanning received an invalid value")
    def visit(item):
        if isinstance(item, str):
            if any(secret in item for secret in actual) or any(pattern.search(item) for pattern in _SECRET_PATTERNS):
                raise PublicationError("Publication refused: credential material detected")
        elif isinstance(item, Mapping):
            for key, child in item.items():
                visit(key)
                visit(child)
        elif isinstance(item, (list, tuple)):
            for child in item:
                visit(child)
    visit(value)
    return len(actual)


def _directory(path, *, create=False):
    path = Path(path).absolute()
    if any(part.is_symlink() for part in (path, *path.parents)):
        raise PublicationError("Refusing a symlink publication directory or ancestor")
    try:
        if create:
            path.mkdir(mode=0o700, exist_ok=True)
        info = path.stat()
    except OSError:
        raise PublicationError("Publication directory cannot be opened safely") from None
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise PublicationError("Publication directories must be private and operator-owned")
    return path


def _read(path):
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        try:
            info = os.fstat(fd)
            if not stat.S_ISREG(info.st_mode) or info.st_size > MAX_BYTES:
                raise PublicationError("Missing or unsafe publication file")
            with os.fdopen(fd, "rb", closefd=False) as stream:
                data = stream.read(MAX_BYTES + 1)
            if len(data) > MAX_BYTES:
                raise PublicationError("Publication file exceeds the size limit")
            return data
        finally:
            os.close(fd)
    except OSError:
        raise PublicationError("Publication file cannot be read safely") from None


def _read_json(path):
    try:
        return _object(json.loads(_read(path)))
    except (UnicodeError, ValueError) as error:
        if isinstance(error, PublicationError):
            raise
        raise PublicationError("Malformed publication record") from None


def _atomic(path, value):
    if path.is_symlink():
        raise PublicationError("Refusing a symlink publication record")
    data = _encoded(value)
    fd, temporary = tempfile.mkstemp(prefix=".record-", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
        directory = os.open(path.parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(directory)
        finally:
            os.close(directory)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def _owner(output, campaign_id=None):
    output = _directory(output)
    owner = _read_json(output / "owner.json")
    if owner.get("protocol") != OWNER_PROTOCOL or not _CAMPAIGN.fullmatch(str(owner.get("campaign_id", ""))):
        raise PublicationError("Missing live campaign ownership identity")
    if campaign_id is not None and owner["campaign_id"] != campaign_id:
        raise PublicationError("Publication belongs to another campaign")
    return output, owner


@contextmanager
def _lock(output):
    import fcntl
    directory = _directory(output / "publication", create=True)
    fd = os.open(directory / ".lock", os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    try:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise PublicationError("Another process owns publication") from None
        yield directory
    finally:
        os.close(fd)


def prepare_public_bundle(output, plan, receipts, budget, secrets):
    """Freeze an allowlisted bundle; return a JSON-serializable private handle.

    Unknown fields are omitted at every level. Credentials are checked against
    decoded public strings before JSON escaping, then generic patterns are also
    checked on resume. A changed bundle requires a new campaign identity.
    """
    public_plan = _public_plan(plan)
    campaign_id = public_plan["campaign_id"]
    output, owner = _owner(output, campaign_id)
    if owner.get("sdk_sha") != public_plan["sdk_sha"]:
        raise PublicationError("Publication SDK differs from campaign ownership")
    plan_sha = _digest(plan)
    public_receipts = _public_receipts(receipts, {job["id"] for job in public_plan["jobs"]})
    public_budget = _public_budget(budget, campaign_id, plan_sha)
    summary = public_budget["summary"]
    indeterminate = (summary.get("cleanup_allowed") is not True
        or bool(summary.get("unresolved_attempt_ids"))
        or any(summary.get("counts", {}).get(status, 0) for status in ("reserved", "unknown", "auth_failed"))
        or any(attempt.get("status") != "settled" for attempt in public_budget["attempts"])
        or any(receipt["status"] in {"reserved", "running", "unknown", "indeterminate", "interrupted"}
               for receipt in public_receipts))
    complete = {receipt["job_id"] for receipt in public_receipts} == {job["id"] for job in public_plan["jobs"]}
    files = {"plan.json": public_plan, "receipts.json": {"receipts": public_receipts},
             "budget.json": public_budget, "report.json": {
                 "protocol": PROTOCOL, "campaign_id": campaign_id, "source_plan_sha256": plan_sha,
                 "expected_jobs": len(public_plan["jobs"]), "recorded_receipts": len(public_receipts),
                 "counts": dict(sorted(Counter(receipt["status"] for receipt in public_receipts).items())),
                 "complete": complete, "indeterminate": indeterminate}}
    if public_plan.get("experiment") == "context":
        from campaign_context_report import context_report
        files["context-comparison.json"] = context_report(public_plan, public_receipts, public_budget)
        inherited_unknown = public_plan.get("budget_lineage", {}).get("unresolved_attempts", 0)
        files["report.json"]["inherited_unresolved_attempts"] = inherited_unknown
        files["report.json"]["financial_indeterminate_any_campaign"] = indeterminate or inherited_unknown > 0
        files["report.json"]["indeterminate_scope"] = "current campaign; inherited holds remain separately identified"
    preflight_path = output / "preflight.json"
    if preflight_path.exists() or preflight_path.is_symlink():
        hashes = {"plan_sha256", "offline_summary_sha256", "oracle_binary_sha256",
                  "historical_offline_summary_sha256", "historical_rescore_sha256"}
        preflight = _simple(_read_json(preflight_path), hashes | {"oracles_passed", "paid_requests"},
            hashes=hashes, booleans={"oracles_passed"}, numbers={"paid_requests"},
            nullable={"oracle_binary_sha256", "historical_offline_summary_sha256", "historical_rescore_sha256"})
        if (preflight.get("plan_sha256") != plan_sha or preflight.get("paid_requests") != 0
            or "oracles_passed" not in preflight or "offline_summary_sha256" not in preflight):
            raise PublicationError("Preflight attestation differs from the frozen zero-paid gate")
        files["preflight.json"] = preflight
    scanned = _scan(files, secrets)
    hashes = {name: _hash(_encoded(value)) for name, value in files.items()}
    manifest = {"protocol": PROTOCOL, "campaign_id": campaign_id, "source_plan_sha256": plan_sha,
                "files": hashes, "complete": complete, "indeterminate": indeterminate}
    files["manifest.json"] = manifest
    _scan(manifest, secrets)
    with _lock(output) as publication:
        directory = _directory(publication / "bundle", create=True)
        if any(path.name not in files for path in directory.iterdir()):
            raise PublicationError("Unexpected file in immutable public bundle")
        for name, value in files.items():
            path = directory / name
            if path.exists() or path.is_symlink():
                if _read(path) != _encoded(value):
                    raise PublicationError("Campaign bundle changed; use a new campaign identity")
            else:
                _atomic(path, value)
        handle = {"protocol": PROTOCOL, "output": str(output), "bundle_dir": str(directory),
                  "campaign_id": campaign_id, "source_plan_sha256": plan_sha,
                  "manifest_sha256": _hash(_encoded(manifest)),
                  "files": {name: _hash(_encoded(value)) for name, value in files.items()},
                  "complete": complete, "indeterminate": indeterminate}
        # Secret count is private provenance, never the secret values themselves.
        _atomic(publication / "scan.json", {"protocol": PROTOCOL, "manifest_sha256": handle["manifest_sha256"],
                                            "actual_values_checked": scanned, "generic_patterns_checked": True})
        _atomic(publication / "bundle.json", handle)
    return handle


def _load_bundle(bundle):
    bundle = _object(bundle)
    output, _ = _owner(bundle.get("output", ""), bundle.get("campaign_id"))
    publication = _directory(output / "publication")
    if _read_json(publication / "bundle.json") != bundle:
        raise PublicationError("Publication handle does not match its durable record")
    directory = _directory(publication / "bundle")
    if str(directory) != bundle.get("bundle_dir"):
        raise PublicationError("Bundle directory differs from its owned location")
    expected = {"plan.json", "receipts.json", "budget.json", "report.json", "manifest.json"}
    if "preflight.json" in bundle.get("files", {}):
        expected.add("preflight.json")
    if "context-comparison.json" in bundle.get("files", {}):
        expected.add("context-comparison.json")
    if set(bundle.get("files", {})) != expected or {path.name for path in directory.iterdir()} != expected:
        raise PublicationError("Public bundle file inventory changed")
    data = {name: _read(directory / name) for name in sorted(expected)}
    if any(_hash(content) != bundle["files"][name] for name, content in data.items()):
        raise PublicationError("Public bundle fingerprint changed")
    if _hash(data["manifest.json"]) != bundle.get("manifest_sha256"):
        raise PublicationError("Public manifest fingerprint changed")
    manifest = _read_json(directory / "manifest.json")
    if (any(manifest.get(key) != bundle.get(key) for key in
            ("protocol", "campaign_id", "source_plan_sha256", "complete", "indeterminate"))
        or manifest.get("files") != {name: fingerprint for name, fingerprint in bundle["files"].items()
                                     if name != "manifest.json"}):
        raise PublicationError("Public manifest and private handle disagree")
    scan = _read_json(publication / "scan.json")
    checked = scan.get("actual_values_checked")
    if (scan.get("protocol") != PROTOCOL or scan.get("manifest_sha256") != bundle["manifest_sha256"]
        or scan.get("generic_patterns_checked") is not True
        or isinstance(checked, bool) or not isinstance(checked, int) or checked < 0):
        raise PublicationError("Missing or inconsistent prior credential-scan attestation")
    for content in data.values():
        try:
            _scan(json.loads(content))
        except (UnicodeError, json.JSONDecodeError):
            raise PublicationError("Malformed public bundle") from None
    return output, publication, data


def load_public_bundle(output):
    """Revalidate the prepared bytes and scan attestation without loading keys.

    This is the publish-only entry point. Fingerprints detect changes, not a
    deliberate forgery by an operator who can rewrite every local record.
    """
    output, _ = _owner(output)
    with _lock(output) as publication:
        bundle = _read_json(publication / "bundle.json")
        _load_bundle(bundle)
        return bundle


def _git(repo, args, *, git_dir=None, data=None, allowed=(0,), env_extra=None):
    env = sanitized_environment()
    env.update(GIT_AUTHOR_NAME="NimAgent campaign", GIT_AUTHOR_EMAIL="campaign@nimagent.invalid",
               GIT_COMMITTER_NAME="NimAgent campaign", GIT_COMMITTER_EMAIL="campaign@nimagent.invalid")
    if env_extra:
        env.update(env_extra)
    argv = ["git", "-c", "core.hooksPath=/dev/null", "-c", "protocol.ext.allow=never",
            "-c", "commit.gpgsign=false", "-c", "core.fsmonitor=false", "-c", "gc.auto=0",
            "-c", "maintenance.auto=false"]
    if git_dir is not None:
        argv.append("--git-dir=" + str(git_dir))
    argv.extend(args)
    process = None
    try:
        process = subprocess.Popen(argv, cwd=repo, env=env, stdin=subprocess.PIPE,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True)
        stdout, _ = process.communicate(data, timeout=GIT_TIMEOUT)
    except (subprocess.TimeoutExpired, KeyboardInterrupt):
        if process is not None:
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            process.communicate()
        raise PublicationError("Git publication interrupted or exceeded its deadline") from None
    except OSError:
        raise PublicationError("Git publication process could not start") from None
    if process.returncode not in allowed or len(stdout) > MAX_BYTES:
        raise PublicationError("Git publication command failed; evidence retained")
    return process.returncode, stdout


def _branch(repo, branch):
    if not isinstance(branch, str) or not branch.startswith("qa/") or branch.endswith("/"):
        raise PublicationError("Publication requires an explicit qa/ results branch")
    _git(repo, ["check-ref-format", "refs/heads/" + branch])
    return "refs/heads/" + branch


def _remote(repo, remote):
    if not isinstance(remote, str) or not remote or remote.startswith("-") or any(c in remote for c in "\r\n\x00"):
        raise PublicationError("Invalid publication remote")
    if _CAMPAIGN.fullmatch(remote):
        _, value = _git(repo, ["remote", "get-url", remote])
        remote = value.decode().strip()
    if remote.startswith("ext::"):
        raise PublicationError("External-command remotes are not supported")
    if "://" in remote:
        parsed = urlsplit(remote)
        if parsed.scheme not in {"https", "ssh", "file"} or parsed.password or parsed.query or parsed.fragment:
            raise PublicationError("Publication remote cannot contain credentials or query data")
        if parsed.scheme == "https" and parsed.username:
            raise PublicationError("Publication remote cannot embed credentials")
    _scan(remote)
    return remote


def _repository(repo, publication):
    repo = Path(repo).resolve()
    _git(repo, ["rev-parse", "--git-dir"])
    git_dir = publication / "repository.git"
    if not git_dir.exists():
        git_dir.mkdir(mode=0o700)
        _git(repo, ["init", "--bare", "--template=", str(git_dir)])
    _directory(git_dir)
    return repo, git_dir


def _remote_head(repo, git_dir, remote, ref):
    code, raw = _git(repo, ["ls-remote", "--exit-code", "--heads", "--", remote, ref],
                     git_dir=git_dir, allowed=(0, 2))
    if code == 2:
        return None
    lines = raw.decode().strip().splitlines()
    if len(lines) != 1:
        raise PublicationError("Ambiguous remote publication ref")
    parts = lines[0].split()
    if len(parts) != 2 or parts[1] != ref or not _HASH.fullmatch(parts[0]):
        raise PublicationError("Invalid remote publication identity")
    commit = parts[0]
    _git(repo, ["fetch", "--no-tags", "--no-recurse-submodules", "--no-write-fetch-head", "--", remote, commit], git_dir=git_dir)
    return commit


def _tree_files(repo, git_dir, commit, prefix):
    _, raw = _git(repo, ["ls-tree", "-r", "-z", commit, "--", prefix], git_dir=git_dir)
    result = {}
    for entry in raw.split(b"\x00"):
        if not entry:
            continue
        try:
            metadata, name = entry.split(b"\t", 1)
            mode, kind, oid = metadata.decode().split()
            name = name.decode()
        except (ValueError, UnicodeError):
            raise PublicationError("Invalid remote campaign tree") from None
        if mode != "100644" or kind != "blob" or not name.startswith(prefix):
            raise PublicationError("Remote campaign contains an unexpected file type")
        result[name[len(prefix):]] = oid
    return result


def _verify_remote(repo, git_dir, remote, ref, bundle, data):
    head = _remote_head(repo, git_dir, remote, ref)
    if head is None:
        raise PublicationError("Remote publication branch is missing")
    prefix = "campaigns/" + bundle["campaign_id"] + "/"
    found = _tree_files(repo, git_dir, head, prefix)
    if set(found) != set(data):
        raise PublicationError("Remote campaign inventory differs from the bundle")
    for name, oid in found.items():
        _, size = _git(repo, ["cat-file", "-s", oid], git_dir=git_dir)
        if int(size) != len(data[name]):
            raise PublicationError("Remote campaign blob size differs")
        _, content = _git(repo, ["cat-file", "blob", oid], git_dir=git_dir)
        if content != data[name] or _hash(content) != bundle["files"][name]:
            raise PublicationError("Remote campaign blob differs")
    _, raw = _git(repo, ["ls-remote", "--exit-code", "--heads", "--", remote, ref], git_dir=git_dir)
    if raw.decode().strip() != head + "\t" + ref:
        raise PublicationError("Remote branch changed during verification; resume publication")
    return head


def publish_bundle(bundle, repo, remote="origin", branch="qa/live-campaigns"):
    """Publish immutable campaign files without checking out or changing main.

    The private object database uses the operator's HOME for configured Git
    authentication, with no inherited model keys. All Git effects target the
    explicit results ref. An existing identical bundle is verified, not replayed.
    """
    output, _ = _owner(bundle.get("output", ""), bundle.get("campaign_id"))
    with _lock(output) as publication:
        _, _, data = _load_bundle(bundle)
        repo, git_dir = _repository(repo, publication)
        ref = _branch(repo, branch)
        remote_url = _remote(repo, remote)
        head = _remote_head(repo, git_dir, remote_url, ref)
        prefix = "campaigns/" + bundle["campaign_id"] + "/"
        blobs = {}
        for name, content in data.items():
            _, oid = _git(repo, ["hash-object", "-w", "--stdin"], git_dir=git_dir, data=content)
            blobs[name] = oid.decode().strip()
        existing = _tree_files(repo, git_dir, head, prefix) if head else {}
        if existing and existing != blobs:
            raise PublicationError("Remote campaign identity already contains different evidence")
        if not existing:
            index = publication / ("index-" + uuid.uuid4().hex)
            env = {"GIT_INDEX_FILE": str(index)}
            try:
                _git(repo, ["read-tree", head] if head else ["read-tree", "--empty"], git_dir=git_dir, env_extra=env)
                for name, oid in blobs.items():
                    _git(repo, ["update-index", "--add", "--cacheinfo", "100644," + oid + "," + prefix + name],
                         git_dir=git_dir, env_extra=env)
                _, tree = _git(repo, ["write-tree"], git_dir=git_dir, env_extra=env)
                args = ["commit-tree", tree.decode().strip()]
                if head:
                    args += ["-p", head]
                _, commit = _git(repo, args, git_dir=git_dir,
                    data=("Publish campaign " + bundle["campaign_id"] + "\n").encode())
                commit = commit.decode().strip()
                _atomic(publication / "pending.json", {"protocol": PROTOCOL, "campaign_id": bundle["campaign_id"],
                    "manifest_sha256": bundle["manifest_sha256"], "branch": branch, "remote": remote_url, "commit": commit})
                _git(repo, ["push", "--porcelain", "--", remote_url, commit + ":" + ref], git_dir=git_dir)
            finally:
                for path in (index, Path(str(index) + ".lock")):
                    if path.exists():
                        path.unlink()
        verified = _verify_remote(repo, git_dir, remote_url, ref, bundle, data)
        receipt = {"protocol": PROTOCOL, "campaign_id": bundle["campaign_id"], "verified": True,
                   "source_plan_sha256": bundle["source_plan_sha256"], "manifest_sha256": bundle["manifest_sha256"],
                   "files": bundle["files"], "repository": str(repo), "remote": remote_url,
                   "branch": branch, "remote_commit": verified, "complete": bundle["complete"],
                   "indeterminate": bundle["indeterminate"]}
        _atomic(publication / "receipt.json", receipt)
        return receipt


def _cleanup_target(path):
    if path.is_symlink():
        raise PublicationError("Cleanup refuses symlink resources")
    if not path.exists():
        return
    info = path.stat()
    if not (stat.S_ISDIR(info.st_mode) or stat.S_ISREG(info.st_mode)):
        raise PublicationError("Cleanup refuses nonregular resources")
    if path.is_dir():
        for root, directories, files in os.walk(path, followlinks=False):
            for name in directories + files:
                child = Path(root) / name
                if child.is_symlink() or not (child.is_file() or child.is_dir()):
                    raise PublicationError("Cleanup refuses symlink or special descendants")


def cleanup_owned(output, ownedpaths, publication):
    """Remove only registered disposable roots after fresh remote verification.

    This function preserves owner/plan, all receipts, logs, ledger and bundle.
    Unknown, reserved and rejected-auth attempts retain every temporary resource.
    The caller must keep the campaign quiescent under its own lifecycle lock.
    """
    publication = _object(publication)
    output, owner = _owner(output, publication.get("campaign_id"))
    with _lock(output) as directory:
        if _read_json(directory / "receipt.json") != publication or publication.get("verified") is not True:
            raise PublicationError("Cleanup requires a matching verified publication receipt")
        bundle = _read_json(directory / "bundle.json")
        _, _, data = _load_bundle(bundle)
        if bundle.get("indeterminate") is not False or publication.get("indeterminate") is not False:
            raise PublicationError("Indeterminate attempts forbid cleanup")
        if bundle.get("complete") is not True or publication.get("complete") is not True:
            raise PublicationError("Incomplete campaign evidence forbids cleanup")
        names = _list(ownedpaths)
        registered = _list(owner.get("owned_paths", []))
        if any(not isinstance(name, str) or name not in CLEANUP_ROOTS or name not in registered for name in names):
            raise PublicationError("Cleanup path is not a registered disposable campaign root")
        if len(set(names)) != len(names):
            raise PublicationError("Cleanup paths must be unique")
        targets = [output / name for name in names]
        for target in targets:
            _cleanup_target(target)
        repo, git_dir = _repository(publication["repository"], directory)
        ref = _branch(repo, publication["branch"])
        remote = _remote(repo, publication["remote"])
        verified = _verify_remote(repo, git_dir, remote, ref, bundle, data)
        _git(repo, ["merge-base", "--is-ancestor", publication["remote_commit"], verified], git_dir=git_dir)
        record = {"protocol": PROTOCOL, "campaign_id": bundle["campaign_id"], "remote_commit": verified,
                  "manifest_sha256": bundle["manifest_sha256"], "owned_paths": names, "complete": False}
        _atomic(directory / "cleanup.json", record)
        for target in targets:
            if target.is_dir():
                shutil.rmtree(target)
            elif target.exists():
                target.unlink()
        record["complete"] = True
        _atomic(directory / "cleanup.json", record)
        return record

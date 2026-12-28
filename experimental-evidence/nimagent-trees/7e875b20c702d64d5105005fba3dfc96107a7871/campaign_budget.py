"""Private, durable admission for physical provider POSTs; no provider payloads."""
from __future__ import annotations

from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import re
import sqlite3
import stat

PROTOCOL = "nimagent-campaign-budget/1"
MAX_INTEGER = (1 << 63) - 1
UNRESOLVED = {"reserved", "unknown", "auth_failed"}
CONFIGURATION_HTTP_STATUSES = frozenset({400, 404, 422})
# Provider text is untrusted and may contain a prompt, credential, or URL. Only
# known vocabulary is retained; in particular, an error message is never stored.
PROVIDER_ERROR_VALUES = {
    "type": frozenset({"invalid_request_error", "invalid_request", "validation_error",
                       "not_found_error", "authentication_error", "permission_error",
                       "rate_limit_error", "insufficient_quota", "server_error", "api_error"}),
    "code": frozenset({"unsupported_parameter", "unsupported_value", "invalid_value",
                       "invalid_type", "invalid_request", "invalid_request_error",
                       "missing_required_parameter", "unknown_parameter", "model_not_found",
                       "model_not_available", "invalid_api_key", "account_deactivated",
                       "insufficient_quota", "rate_limit_exceeded", "context_length_exceeded",
                       "invalid_model", "unauthorized", "forbidden"}),
    "param": frozenset({"model", "messages", "tools", "tool_choice", "parallel_tool_calls",
                        "reasoning_effort", "max_tokens", "max_completion_tokens",
                        "temperature", "top_p", "presence_penalty", "frequency_penalty",
                        "stop", "seed", "stream", "response_format", "service_tier",
                        "verbosity", "n", "store", "options", "num_predict", "num_ctx", "think"}),
}
_DETAIL_COLUMNS = {
    "cached_prompt_tokens": "INTEGER", "reasoning_tokens": "INTEGER",
    "estimated_usd_micros": "INTEGER", "provider_error_type": "TEXT",
    "provider_error_code": "TEXT", "provider_error_param": "TEXT",
}
_ID = re.compile(r"[A-Za-z0-9][A-Za-z0-9._:/-]{0,255}\Z")
_HASH = re.compile(r"[0-9a-f]{64}\Z")
_ENDPOINTS = {("openai", "openai_chat"): "https://api.openai.com/v1",
              ("ollama", "ollama_chat"): "https://ollama.com/api"}


class BudgetError(ValueError):
    """Fixed, nonsecret refusal code; safe to report without request contents."""


def canonical(value):
    try:
        return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False)
    except (TypeError, ValueError):
        raise BudgetError("invalid_plan_json") from None


def _integer(value, *, positive=False):
    if type(value) is not int or not (int(positive) <= value <= MAX_INTEGER):
        raise BudgetError("invalid_integer_bound")
    return value


def _identifier(value):
    if not isinstance(value, str) or not _ID.fullmatch(value):
        raise BudgetError("invalid_identity")
    return value


def cost(lane, prompt, completion):
    """Same conservative integer rounding as comparison/rolling_budget.py."""
    value = (prompt * lane["input_usd_micros_per_million"] +
             completion * lane["output_usd_micros_per_million"] + 999999) // 1000000
    return _integer(value)


def sanitized_provider_error(value):
    """Fixed vocabulary only, including when called without the HTTP gateway."""
    if not isinstance(value, dict):
        value = {}
    return {name: item if isinstance(item := value.get(name), str) and item in allowed else None
            for name, allowed in PROVIDER_ERROR_VALUES.items()}


def _detail_tokens(usage, group, name, maximum):
    details = usage.get(group)
    if details is None:
        return None
    if not isinstance(details, dict):
        raise BudgetError("invalid_usage_details")
    value = details.get(name)
    if value is None:
        return None
    if type(value) is not int or not 0 <= value <= maximum:
        raise BudgetError("invalid_usage_details")
    return value


def estimated_cost(lane, prompt, completion, cached):
    """Usage/rate estimate, never an invoice or an admission-budget refund.

    A cache-aware amount needs both a reported cache count and a price frozen in
    the lane. An absent count or absent price must not silently mean zero.
    """
    cache_rate = lane.get("cached_input_usd_micros_per_million")
    if cached is None or cache_rate is None:
        return None
    value = ((prompt - cached) * lane["input_usd_micros_per_million"] +
             cached * cache_rate + completion * lane["output_usd_micros_per_million"] + 999999) // 1000000
    return _integer(value)


def validate_lane(lane):
    if not isinstance(lane, dict):
        raise BudgetError("invalid_lane")
    _identifier(lane.get("id"))
    _identifier(lane.get("model"))
    if _ENDPOINTS.get((lane.get("provider"), lane.get("protocol"))) != lane.get("base_url"):
        raise BudgetError("unapproved_provider_endpoint")
    if lane["protocol"] == "openai_chat":
        if type(lane.get("use_max_completion_tokens")) is not bool or lane.get("service_tier") != "default":
            raise BudgetError("missing_effective_provider_profile")
        if lane.get("reasoning_effort") not in (None, "", "none", "minimal", "low", "medium", "high", "xhigh"):
            raise BudgetError("invalid_reasoning_profile")
        if lane.get("openai_tool_reasoning_effort") not in (None, "", "none", "minimal", "low", "medium", "high"):
            raise BudgetError("invalid_tool_reasoning_profile")
    elif lane.get("reasoning_effort") not in (None, "", "none"):
        raise BudgetError("invalid_reasoning_profile")
    elif lane.get("openai_tool_reasoning_effort") not in (None, ""):
        raise BudgetError("invalid_tool_reasoning_profile")
    for key in ("context_tokens_bound", "max_completion_tokens",
                "input_usd_micros_per_million", "output_usd_micros_per_million"):
        _integer(lane.get(key), positive=True)
    for key in ("max_posts", "budget_usd_micros"):
        _integer(lane.get(key))
    if lane.get("cached_input_usd_micros_per_million") is not None:
        cache_rate = _integer(lane["cached_input_usd_micros_per_million"])
        if cache_rate > lane["input_usd_micros_per_million"]:
            raise BudgetError("invalid_cached_input_rate")
    if lane["max_completion_tokens"] > lane["context_tokens_bound"]:
        raise BudgetError("inconsistent_token_bounds")
    cost(lane, lane["context_tokens_bound"], lane["max_completion_tokens"])


def validate_plan(plan):
    if not isinstance(plan, dict):
        raise BudgetError("invalid_plan")
    frozen = json.loads(canonical(plan))
    for key in ("protocol", "campaign_id", "version"):
        _identifier(frozen.get(key))
    for key in ("sdk_sha", "harness_sha"):
        value = frozen.get(key)
        if not isinstance(value, str) or not re.fullmatch(r"[0-9a-f]{40}", value):
            raise BudgetError("invalid_source_revision")
    for key in ("budget_usd_micros", "max_posts"):
        _integer(frozen.get(key))
    if not isinstance(frozen.get("lanes"), list) or not frozen["lanes"]:
        raise BudgetError("missing_lanes")
    lanes = {}
    for lane in frozen["lanes"]:
        validate_lane(lane)
        if lane["id"] in lanes:
            raise BudgetError("duplicate_lane")
        lanes[lane["id"]] = lane
    provider_caps = frozen.get("provider_budgets_usd_micros")
    if not isinstance(provider_caps, dict) or set(provider_caps) - {"openai", "ollama"}:
        raise BudgetError("missing_provider_budgets")
    if any(lane["provider"] not in provider_caps for lane in lanes.values()):
        raise BudgetError("missing_provider_budget")
    for cap in provider_caps.values():
        _integer(cap)
    carryover = frozen.get("provider_budget_carryover_usd_micros", {})
    if not isinstance(carryover, dict) or set(carryover) - set(provider_caps):
        raise BudgetError("invalid_provider_budget_carryover")
    for debit in carryover.values():
        _integer(debit)
    _integer(sum(carryover.values()))
    if not isinstance(frozen.get("jobs"), list) or not frozen["jobs"]:
        raise BudgetError("missing_jobs")
    jobs = set()
    for job in frozen["jobs"]:
        if not isinstance(job, dict):
            raise BudgetError("invalid_job")
        _identifier(job.get("id"))
        if job["id"] in jobs or job.get("lane_id") not in lanes:
            raise BudgetError("duplicate_or_unknown_job")
        _integer(job.get("max_posts"))
        jobs.add(job["id"])
    return frozen


class Ledger:
    """Open only after the runner has durably saved matching authorization.

    A physical request is identified by the frozen job and its ordinal. Existing
    reservations never permit another send. Unknown outcomes keep their full
    reservation, and further requests in that job are refused.
    """

    def __init__(self, path, plan, authorization_sha256):
        if os.name != "posix":
            raise BudgetError("ledger_requires_posix")
        self.plan = validate_plan(plan)
        if not isinstance(authorization_sha256, str) or not _HASH.fullmatch(authorization_sha256):
            raise BudgetError("invalid_authorization_identity")
        self.plan_sha256 = hashlib.sha256(canonical(self.plan).encode()).hexdigest()
        self.authorization_sha256 = authorization_sha256
        self.lanes = {row["id"]: row for row in self.plan["lanes"]}
        self.jobs = {row["id"]: row for row in self.plan["jobs"]}
        self._provider_carryover = {provider: self.plan.get("provider_budget_carryover_usd_micros", {}).get(provider, 0)
                                   for provider in self.plan["provider_budgets_usd_micros"]}
        self._carryover = sum(self._provider_carryover.values())
        self.path = Path(path)
        if self.path.parent.is_symlink():
            raise BudgetError("unsafe_ledger_directory")
        self.path.parent.mkdir(parents=True, mode=0o700, exist_ok=True)
        info = self.path.parent.stat()
        if info.st_mode & 0o077 or info.st_uid != os.geteuid():
            raise BudgetError("ledger_directory_not_private")
        try:
            fd = os.open(self.path, os.O_CREAT | os.O_EXCL | os.O_RDWR | os.O_NOFOLLOW, 0o600)
        except FileExistsError:
            try:
                fd = os.open(self.path, os.O_RDWR | os.O_NOFOLLOW | os.O_NONBLOCK)
            except OSError:
                raise BudgetError("unsafe_ledger_file") from None
        try:
            info = os.fstat(fd)
            if not stat.S_ISREG(info.st_mode) or info.st_mode & 0o077 or info.st_uid != os.geteuid():
                raise BudgetError("ledger_file_not_private")
            self._inode = (info.st_dev, info.st_ino)
        finally:
            os.close(fd)
        identity = canonical({"protocol": PROTOCOL, "campaign_id": self.plan["campaign_id"],
                              "plan_sha256": self.plan_sha256,
                              "authorization_sha256": authorization_sha256})
        with self._transaction() as db:
            db.execute("CREATE TABLE IF NOT EXISTS metadata (singleton INTEGER PRIMARY KEY CHECK(singleton=1), identity TEXT NOT NULL)")
            old = db.execute("SELECT identity FROM metadata WHERE singleton=1").fetchone()
            if old is not None and old[0] != identity:
                raise BudgetError("ledger_plan_or_authorization_changed")
            db.execute("INSERT OR IGNORE INTO metadata VALUES(1,?)", (identity,))
            db.execute("""CREATE TABLE IF NOT EXISTS attempts (
                attempt_id TEXT PRIMARY KEY, job_id TEXT NOT NULL, lane_id TEXT NOT NULL,
                ordinal INTEGER NOT NULL, request_sha256 TEXT NOT NULL,
                status TEXT NOT NULL, reserved_usd_micros INTEGER NOT NULL,
                charged_usd_micros INTEGER, http_status INTEGER, response_id TEXT UNIQUE,
                prompt_tokens INTEGER, completion_tokens INTEGER, total_tokens INTEGER,
                usage_reported INTEGER NOT NULL DEFAULT 0, reason TEXT NOT NULL,
                UNIQUE(job_id,ordinal))""")
            # Old plans keep their identity and all original row values. New
            # nullable columns add evidence only for subsequently finished POSTs.
            columns = {row[1] for row in db.execute("PRAGMA table_info(attempts)")}
            for name, sql_type in _DETAIL_COLUMNS.items():
                if name not in columns:
                    db.execute(f"ALTER TABLE attempts ADD COLUMN {name} {sql_type}")
        directory = os.open(self.path.parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(directory)
        finally:
            os.close(directory)

    @contextmanager
    def _transaction(self, *, write=True):
        # Admission, performance snapshots and receipt reads do not need a
        # reserved writer lock. Keep reserve/finish/close atomic and durable.
        if self.path.is_symlink():
            raise BudgetError("unsafe_ledger_file")
        info = self.path.stat()
        if (info.st_dev, info.st_ino) != self._inode or info.st_mode & 0o077:
            raise BudgetError("ledger_file_changed")
        db = sqlite3.connect(self.path, timeout=5)
        db.row_factory = sqlite3.Row
        try:
            if write:
                db.execute("PRAGMA synchronous=FULL")
                db.execute("PRAGMA journal_mode=DELETE")
                db.execute("BEGIN IMMEDIATE")
            else:
                db.execute("PRAGMA query_only=ON")
                db.execute("BEGIN")
            yield db
            db.commit()
        except sqlite3.Error:
            db.rollback()
            raise BudgetError("ledger_storage_error") from None
        except BaseException:
            db.rollback()
            raise
        finally:
            db.close()

    def _job(self, job_id):
        if job_id not in self.jobs:
            raise BudgetError("unknown_job")
        return self.jobs[job_id]

    @staticmethod
    def _rows(db):
        return [dict(row) for row in db.execute("SELECT * FROM attempts ORDER BY rowid")]

    def reserve(self, job_id, ordinal, request_sha256):
        job = self._job(job_id)
        lane = self.lanes[job["lane_id"]]
        _integer(ordinal, positive=True)
        if not isinstance(request_sha256, str) or not _HASH.fullmatch(request_sha256):
            raise BudgetError("invalid_request_identity")
        hold = cost(lane, lane["context_tokens_bound"], lane["max_completion_tokens"])
        attempt_id = hashlib.sha256((self.plan_sha256 + "\0" + job_id + "\0" + str(ordinal)).encode()).hexdigest()
        with self._transaction() as db:
            rows = self._rows(db)
            job_rows = [r for r in rows if r["job_id"] == job_id]
            lane_rows = [r for r in rows if r["lane_id"] == lane["id"]]
            provider_rows = [r for r in rows if self.lanes[r["lane_id"]]["provider"] == lane["provider"]]
            if any(r["ordinal"] == ordinal for r in job_rows):
                raise BudgetError("attempt_already_reserved")
            if any(r["status"] == "auth_failed" for r in provider_rows):
                raise BudgetError("provider_credentials_rejected")
            if any(r["http_status"] in CONFIGURATION_HTTP_STATUSES for r in lane_rows):
                raise BudgetError("lane_configuration_rejected")
            if any(r["status"] in UNRESOLVED for r in job_rows):
                raise BudgetError("job_has_unknown_attempt")
            if ordinal != len(job_rows) + 1:
                raise BudgetError("attempt_ordinal_gap")
            if (len(rows) >= self.plan["max_posts"] or len(lane_rows) >= lane["max_posts"]
                    or len(job_rows) >= job["max_posts"]):
                raise BudgetError("post_limit_exhausted")
            spent = lambda rs: sum(r["charged_usd_micros"] if r["charged_usd_micros"] is not None else r["reserved_usd_micros"] for r in rs)
            if (self._carryover + spent(rows) + hold > self.plan["budget_usd_micros"]
                    or spent(lane_rows) + hold > lane["budget_usd_micros"]
                    or self._provider_carryover[lane["provider"]] + spent(provider_rows) + hold > self.plan["provider_budgets_usd_micros"][lane["provider"]]):
                raise BudgetError("cost_limit_exhausted")
            db.execute("""INSERT INTO attempts
                (attempt_id,job_id,lane_id,ordinal,request_sha256,status,reserved_usd_micros,reason)
                VALUES(?,?,?,?,?,'reserved',?,'reserved_before_post')""",
                (attempt_id, job_id, lane["id"], ordinal, request_sha256, hold))
        return {"attempt_id": attempt_id, "job_id": job_id, "lane_id": lane["id"],
                "ordinal": ordinal, "reserved_usd_micros": hold}

    def admission(self, job_id):
        """Advisory prelaunch check; reserve() still decides atomically per POST."""
        try:
            job = self._job(job_id)
            lane = self.lanes[job["lane_id"]]
            rows = self.attempts()
            if any(row["job_id"] == job_id for row in rows):
                return {"allowed": False, "reason": "job_already_started"}
            lane_rows = [r for r in rows if r["lane_id"] == lane["id"]]
            provider_rows = [r for r in rows if self.lanes[r["lane_id"]]["provider"] == lane["provider"]]
            if any(row["status"] == "auth_failed" for row in provider_rows):
                return {"allowed": False, "reason": "provider_credentials_rejected"}
            if any(row["http_status"] in CONFIGURATION_HTTP_STATUSES for row in lane_rows):
                return {"allowed": False, "reason": "lane_configuration_rejected"}
            if len(rows) >= self.plan["max_posts"] or len(lane_rows) >= lane["max_posts"] or job["max_posts"] == 0:
                return {"allowed": False, "reason": "post_limit_exhausted"}
            hold = cost(lane, lane["context_tokens_bound"], lane["max_completion_tokens"])
            spent = lambda rs: sum(r["accounted_usd_micros"] for r in rs)
            if (self._carryover + spent(rows) + hold > self.plan["budget_usd_micros"]
                    or spent(lane_rows) + hold > lane["budget_usd_micros"]
                    or self._provider_carryover[lane["provider"]] + spent(provider_rows) + hold > self.plan["provider_budgets_usd_micros"][lane["provider"]]):
                return {"allowed": False, "reason": "cost_limit_exhausted"}
            return {"allowed": True, "reason": "within_frozen_limits"}
        except BudgetError:
            return {"allowed": False, "reason": "invalid_budget_state"}

    def close_job(self, job_id):
        """Call after owned worker/gateway termination; never refund uncertainty."""
        self._job(job_id)
        with self._transaction() as db:
            db.execute("UPDATE attempts SET status='unknown',reason='job_closed_without_outcome' WHERE job_id=? AND status='reserved'", (job_id,))
        return [row for row in self.attempts() if row["job_id"] == job_id]

    def finish(self, attempt_id, *, http_status=None, usage=None, response_id=None, reason="response", provider_error=None):
        if http_status is not None and (type(http_status) is not int or not 100 <= http_status <= 599):
            raise BudgetError("invalid_http_status")
        if reason not in {"response", "transport_unknown", "http_error", "invalid_usage", "invalid_response", "secret_in_response"}:
            raise BudgetError("invalid_outcome_reason")
        diagnostic = sanitized_provider_error(provider_error if http_status is not None and not 200 <= http_status < 300 else None)
        with self._transaction() as db:
            row = db.execute("SELECT * FROM attempts WHERE attempt_id=?", (attempt_id,)).fetchone()
            if row is None:
                raise BudgetError("unknown_attempt")
            lane = self.lanes[row["lane_id"]]
            status, charged, p, c, total, reported = "unknown", None, None, None, None, 0
            cached = reasoning = estimated = None
            valid_usage = isinstance(usage, dict) and all(type(usage.get(k)) is int for k in ("prompt_tokens", "completion_tokens", "total_tokens"))
            if valid_usage:
                p, c, total = (usage[k] for k in ("prompt_tokens", "completion_tokens", "total_tokens"))
                valid_usage = 0 <= p <= lane["context_tokens_bound"] and 0 <= c <= lane["max_completion_tokens"] and total == p + c
                if valid_usage:
                    try:
                        cached = _detail_tokens(usage, "prompt_tokens_details", "cached_tokens", p)
                        reasoning = _detail_tokens(usage, "completion_tokens_details", "reasoning_tokens", c)
                    except BudgetError:
                        valid_usage = False
            if response_id is not None and (not isinstance(response_id, str) or not _ID.fullmatch(response_id)):
                response_id, valid_usage, reason = None, False, "invalid_response"
            if http_status in (401, 403):
                status, reason = "auth_failed", "credentials_rejected"
            elif http_status is not None and 200 <= http_status < 300 and valid_usage and reason == "response":
                charged = cost(lane, p, c)
                if charged > row["reserved_usd_micros"]:
                    raise BudgetError("usage_exceeds_reservation")
                estimated = estimated_cost(lane, p, c, cached)
                status, reported, reason = "settled", 1, "usage_reported"
            elif reason == "response":
                reason = "invalid_usage"
            if not reported:
                p = c = total = cached = reasoning = estimated = None
            if response_id is not None:
                duplicate = db.execute("SELECT attempt_id FROM attempts WHERE response_id=?", (response_id,)).fetchone()
                if duplicate is not None and duplicate[0] != attempt_id:
                    status, charged, p, c, total, reported, response_id, reason = "unknown", None, None, None, None, 0, None, "duplicate_response_id"
                    cached = reasoning = estimated = None
            values = (status, charged, http_status, response_id, p, c, total, reported, reason,
                      cached, reasoning, estimated, diagnostic["type"], diagnostic["code"], diagnostic["param"])
            columns = ("status", "charged_usd_micros", "http_status", "response_id", "prompt_tokens", "completion_tokens", "total_tokens", "usage_reported", "reason",
                       "cached_prompt_tokens", "reasoning_tokens", "estimated_usd_micros", "provider_error_type", "provider_error_code", "provider_error_param")
            if row["status"] != "reserved":
                if tuple(row[k] for k in columns) != values:
                    raise BudgetError("conflicting_attempt_outcome")
            else:
                db.execute("""UPDATE attempts SET status=?,charged_usd_micros=?,http_status=?,response_id=?,
                    prompt_tokens=?,completion_tokens=?,total_tokens=?,usage_reported=?,reason=?,
                    cached_prompt_tokens=?,reasoning_tokens=?,estimated_usd_micros=?,
                    provider_error_type=?,provider_error_code=?,provider_error_param=? WHERE attempt_id=?""", (*values, attempt_id))
        return next(r for r in self.attempts() if r["attempt_id"] == attempt_id)

    @staticmethod
    def _public(row):
        row = dict(row)
        row["usage_reported"] = bool(row["usage_reported"])
        row["accounted_usd_micros"] = row["charged_usd_micros"] if row["charged_usd_micros"] is not None else row["reserved_usd_micros"]
        return row

    def attempts(self):
        with self._transaction(write=False) as db:
            return [self._public(row) for row in self._rows(db)]

    def job_attempts(self, job_id):
        """Return only a known mission's durable physical receipts in ledger order."""
        self._job(job_id)
        with self._transaction(write=False) as db:
            return [self._public(dict(row)) for row in db.execute(
                "SELECT * FROM attempts WHERE job_id = ? ORDER BY rowid", (job_id,))]

    def summary(self):
        rows = self.attempts()
        counts = {name: sum(row["status"] == name for row in rows) for name in ("reserved", "settled", "unknown", "auth_failed")}
        current_accounted = sum(row["accounted_usd_micros"] for row in rows)
        accounted = self._carryover + current_accounted
        unresolved = [row["attempt_id"] for row in rows if row["status"] in UNRESOLVED]
        providers = []
        for provider, cap in self.plan["provider_budgets_usd_micros"].items():
            current = [row for row in rows if self.lanes[row["lane_id"]]["provider"] == provider]
            current_spent = sum(row["accounted_usd_micros"] for row in current)
            carryover = self._provider_carryover[provider]
            spent = carryover + current_spent
            providers.append({"provider": provider, "budget_usd_micros": cap,
                              "reserved_posts": len(current), "accounted_usd_micros": spent,
                              "carryover_usd_micros": carryover, "current_campaign_usd_micros": current_spent,
                              "remaining_usd_micros": cap - spent,
                              "auth_failed": any(row["status"] == "auth_failed" for row in current)})
        lanes = []
        for lane in self.lanes.values():
            current = [row for row in rows if row["lane_id"] == lane["id"]]
            spent = sum(row["accounted_usd_micros"] for row in current)
            lanes.append({"lane_id": lane["id"], "budget_usd_micros": lane["budget_usd_micros"],
                          "max_posts": lane["max_posts"], "reserved_posts": len(current),
                          "accounted_usd_micros": spent, "remaining_usd_micros": lane["budget_usd_micros"] - spent,
                          "configuration_rejected": any(row["http_status"] in CONFIGURATION_HTTP_STATUSES for row in current),
                          "auth_failed": next(row["auth_failed"] for row in providers if row["provider"] == lane["provider"])})
        return {"protocol": PROTOCOL, "campaign_id": self.plan["campaign_id"],
                "plan_sha256": self.plan_sha256, "authorization_sha256": self.authorization_sha256,
                "budget_usd_micros": self.plan["budget_usd_micros"], "max_posts": self.plan["max_posts"],
                "reserved_posts": len(rows), "accounted_usd_micros": accounted,
                "carryover_usd_micros": self._carryover, "current_campaign_usd_micros": current_accounted,
                "remaining_usd_micros": self.plan["budget_usd_micros"] - accounted,
                "counts": counts, "unresolved_attempt_ids": unresolved,
                "cleanup_allowed": not unresolved, "lanes": lanes, "providers": providers}

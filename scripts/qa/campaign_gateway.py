"""Per-job loopback gateway: the SDK worker never receives a provider credential.

Production upstreams are fixed HTTPS endpoints. The private transport injection
exists for zero-cost tests; it is not read from plans, environment or CLI flags.
"""
from __future__ import annotations

from contextlib import contextmanager
import hashlib
import http.client
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import math
import queue
import re
import select
import secrets
import socket
import ssl
import threading
import time
from urllib.parse import quote, urlsplit

from campaign_budget import (BudgetError, CONFIGURATION_HTTP_STATUSES, canonical,
                             sanitized_provider_error, validate_lane)

MAX_BODY_BYTES = 16 * 1024 * 1024
_OPENAI_FIELDS = {"model", "messages", "tools", "tool_choice", "parallel_tool_calls",
                  "temperature", "top_p", "presence_penalty", "frequency_penalty",
                  "stop", "seed", "max_completion_tokens", "max_tokens", "stream", "response_format",
                  "reasoning_effort", "service_tier", "verbosity", "n", "store"}
_OLLAMA_FIELDS = {"model", "messages", "tools", "options", "stream", "format", "keep_alive", "think"}


class GatewayError(ValueError):
    pass


def _timeout(value):
    if type(value) not in (int, float) or not math.isfinite(value) or not 0 < value <= 300:
        raise GatewayError("invalid_timeout")
    return value


def _key(value):
    if not isinstance(value, str) or not value or len(value) > 8192 or any(c.isspace() for c in value):
        raise GatewayError("invalid_credential")
    return value


def _contains(value, key):
    if isinstance(value, str):
        return key in value
    if isinstance(value, dict):
        return any(key in k or _contains(v, key) for k, v in value.items())
    if isinstance(value, list):
        return any(_contains(v, key) for v in value)
    return False


def _decode(data):
    if not isinstance(data, bytes) or len(data) > MAX_BODY_BYTES:
        raise GatewayError("invalid_response")
    def unique(pairs):
        result = {}
        for key, value in pairs:
            if key in result:
                raise GatewayError("duplicate_json_field")
            result[key] = value
        return result
    try:
        value = json.loads(data, object_pairs_hook=unique,
                           parse_constant=lambda _: (_ for _ in ()).throw(GatewayError("invalid_json_number")))
    except (ValueError, UnicodeError, RecursionError):
        raise GatewayError("invalid_json") from None
    if not isinstance(value, dict):
        raise GatewayError("invalid_json_object")
    return value


def _https_request(method, url, headers, body, timeout_seconds):
    """One TLS connection, no proxy/redirect/retry, with a whole-call deadline.

    DNS may outlive the deadline in its daemon thread, but the expiration gate
    prevents a later POST. A timed-out connection is closed, never reopened.
    """
    parsed = urlsplit(url)
    if parsed.scheme != "https" or parsed.hostname not in {"api.openai.com", "ollama.com"} or parsed.port is not None or parsed.username or parsed.password or parsed.query or parsed.fragment:
        raise GatewayError("unapproved_provider_endpoint")
    connection = http.client.HTTPSConnection(parsed.hostname, timeout=timeout_seconds,
                                               context=ssl.create_default_context())
    expired = threading.Event()
    result = queue.Queue(maxsize=1)
    def close():
        expired.set()
        sock = connection.sock
        if sock is not None:
            try:
                sock.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
        connection.close()
    def execute():
        try:
            connection.connect()
            connection.auto_open = 0
            if expired.is_set():
                raise TimeoutError()
            connection.request(method, parsed.path, body=body, headers=headers)
            response = connection.getresponse()
            content = response.read(MAX_BODY_BYTES + 1)
            if len(content) > MAX_BODY_BYTES:
                raise GatewayError("response_too_large")
            result.put((response.status, content))
        except Exception:
            result.put(None)
        finally:
            connection.close()
    worker = threading.Thread(target=execute, daemon=True)
    worker.start()
    try:
        value = result.get(timeout=timeout_seconds)
        if value is None:
            raise GatewayError("transport_unknown")
        return value
    except queue.Empty:
        raise GatewayError("transport_unknown") from None
    finally:
        close()


def _request(method, url, body, api_key, timeout_seconds, transport):
    headers = {"Authorization": "Bearer " + api_key, "Content-Type": "application/json"}
    status, content = (transport or _https_request)(method, url, headers, body, timeout_seconds)
    if type(status) is not int or not 100 <= status <= 599 or not isinstance(content, bytes) or len(content) > MAX_BODY_BYTES:
        raise GatewayError("invalid_response")
    return status, content


def preflight_availability(lane, api_key, timeout_seconds=30, _transport=None):
    """Read availability metadata only; never perform inference or return bodies."""
    validate_lane(lane)
    _key(api_key)
    _timeout(timeout_seconds)
    report = {"available": False, "reason": "transport_unknown", "model": lane["model"],
              "provider": lane["provider"], "http_status": None,
              "network_requests": 1, "inference_requests": 0,
              "model_digest": None, "digest_reported": False, "digest_format": None}
    suffix = "/models/" + quote(lane["model"], safe="") if lane["protocol"] == "openai_chat" else "/tags"
    try:
        status, content = _request("GET", lane["base_url"] + suffix, None, api_key, timeout_seconds, _transport)
        report["http_status"] = status
        if status in (401, 403):
            report["reason"] = "credentials_rejected"
            return report
        if status != 200:
            report["reason"] = "model_not_found" if status == 404 else "availability_http_error"
            return report
        data = _decode(content)
        if _contains(data, api_key):
            raise GatewayError("secret_in_response")
        if lane["protocol"] == "openai_chat":
            found = data.get("id") == lane["model"]
        else:
            models = data.get("models")
            if not isinstance(models, list):
                raise GatewayError("invalid_response")
            matches = [row for row in models if isinstance(row, dict) and (row.get("name") == lane["model"] or row.get("model") == lane["model"])]
            if len(matches) > 1:
                raise GatewayError("ambiguous_model_metadata")
            found = len(matches) == 1
            if found and matches[0].get("digest") not in (None, ""):
                digest = matches[0]["digest"]
                # The direct cloud catalogue reports a 12-hex identifier;
                # local Ollama metadata commonly reports a full SHA-256.
                # Retain exactly the reported identity and its strength. A
                # short catalogue marker is not a full content hash.
                if isinstance(digest, str) and re.fullmatch(r"[0-9a-f]{12}", digest):
                    report["digest_format"] = "catalogue_id_12"
                elif isinstance(digest, str) and re.fullmatch(r"(?:sha256:)?[0-9a-f]{64}", digest):
                    report["digest_format"] = "sha256"
                else:
                    raise GatewayError("invalid_model_digest")
                report["model_digest"] = digest.removeprefix("sha256:")
                report["digest_reported"] = True
        report.update(available=found, reason="available" if found else "model_not_found")
    except GatewayError as error:
        # Surface only fixed diagnostics, never exception or response contents.
        reason = str(error) if str(error) in {"invalid_model_digest", "ambiguous_model_metadata"} else "availability_unverified"
        report.update(available=False, reason=reason, model_digest=None, digest_reported=False, digest_format=None)
    except Exception:
        report.update(available=False, reason="availability_unverified", model_digest=None, digest_reported=False, digest_format=None)
    return report


def _validate_request(lane, data):
    allowed = _OPENAI_FIELDS if lane["protocol"] == "openai_chat" else _OLLAMA_FIELDS
    if set(data) - allowed or data.get("model") != lane["model"] or data.get("stream", False) is not False:
        raise GatewayError("request_outside_frozen_policy")
    messages = data.get("messages")
    if not isinstance(messages, list) or not messages:
        raise GatewayError("invalid_messages")
    for message in messages:
        if not isinstance(message, dict) or set(message) - {"role", "content", "name", "tool_call_id", "tool_calls", "thinking", "tool_name"}:
            raise GatewayError("nontext_message")
        if message.get("role") not in {"system", "developer", "user", "assistant", "tool"}:
            raise GatewayError("invalid_message_role")
        content = message.get("content")
        if isinstance(content, list):
            if lane["protocol"] != "openai_chat" or not all(isinstance(part, dict) and set(part) == {"type", "text"} and part["type"] == "text" and isinstance(part["text"], str) for part in content):
                raise GatewayError("nontext_message")
        elif content is not None and not isinstance(content, str):
            raise GatewayError("nontext_message")
    if "tools" in data and (not isinstance(data["tools"], list) or not all(isinstance(tool, dict) and tool.get("type") == "function" and isinstance(tool.get("function"), dict) for tool in data["tools"])):
        raise GatewayError("hosted_tools_not_allowed")
    data["stream"] = False
    if lane["protocol"] == "openai_chat":
        cap_field = "max_completion_tokens" if lane["use_max_completion_tokens"] else "max_tokens"
        other_cap = "max_tokens" if lane["use_max_completion_tokens"] else "max_completion_tokens"
        cap = data.get(cap_field)
        if other_cap in data:
            raise GatewayError("request_outside_frozen_policy")
        if type(cap) is not int or not 0 < cap <= lane["max_completion_tokens"]:
            raise GatewayError("completion_limit_missing_or_exceeded")
        effort = lane.get("reasoning_effort")
        tool_effort = lane.get("openai_tool_reasoning_effort")
        if data.get("tools") and tool_effort not in (None, ""):
            effort = tool_effort
        if (effort in (None, "") and "reasoning_effort" in data) or (effort not in (None, "") and data.get("reasoning_effort") != effort):
            raise GatewayError("reasoning_profile_mismatch")
        if data.get("service_tier", "default") != "default" or data.get("n", 1) != 1 or type(data.get("n", 1)) is not int or data.get("store", False) is not False:
            raise GatewayError("request_outside_frozen_policy")
        data["service_tier"] = "default"
    else:
        options = data.get("options")
        if not isinstance(options, dict) or set(options) - {"num_predict", "num_ctx", "temperature", "top_p", "top_k", "seed", "stop", "repeat_penalty"}:
            raise GatewayError("invalid_ollama_options")
        cap = options.get("num_predict")
        if type(cap) is not int or not 0 < cap <= lane["max_completion_tokens"]:
            raise GatewayError("completion_limit_missing_or_exceeded")
        context = options.get("num_ctx", lane["context_tokens_bound"])
        if type(context) is not int or not 0 < context <= lane["context_tokens_bound"]:
            raise GatewayError("context_limit_exceeded")
        options["num_ctx"] = context
        if lane.get("reasoning_effort") == "none":
            if data.get("think") is not False:
                raise GatewayError("reasoning_profile_mismatch")
        elif "think" in data:
            raise GatewayError("reasoning_profile_mismatch")
    return data


def _usage(lane, response):
    if response.get("model") != lane["model"] or "error" in response:
        raise GatewayError("invalid_response")
    if lane["protocol"] == "openai_chat":
        if response.get("service_tier", "default") != "default":
            raise GatewayError("invalid_response")
        return response.get("usage"), response.get("id")
    if response.get("done") is not True:
        raise GatewayError("invalid_response")
    p, c = response.get("prompt_eval_count"), response.get("eval_count")
    if type(p) is not int or type(c) is not int:
        return None, None
    return {"prompt_tokens": p, "completion_tokens": c, "total_tokens": p + c}, None


def _provider_error(response_bytes, api_key):
    """Keep a few fixed diagnostics; never forward a provider's error body."""
    try:
        response = _decode(response_bytes)
        if _contains(response, api_key):
            return sanitized_provider_error(None)
        return sanitized_provider_error(response.get("error"))
    except Exception:
        return sanitized_provider_error(None)


def _field_shape(message, field):
    if field not in message:
        return {"type": "absent"}
    value = message[field]
    if type(value) is str:
        # Count bytes without accepting a malformed surrogate as a payload.
        return {"type": "string", "bytes": len(value.encode("utf-8", errors="surrogatepass"))}
    return {"type": {type(None): "null", bool: "boolean", int: "integer"}.get(type(value), "other")}


def _ollama_response_metadata(response, model):
    message = response.get("message")
    if type(message) is not dict:
        message = {}
    calls = message.get("tool_calls")
    done = response.get("done")
    reason = response.get("done_reason")
    known_reasons = ("stop", "length", "max_tokens", "model_context_window_exceeded", "tool_calls")
    if type(reason) is str:
        reason = reason.strip().lower()
    counters = {}
    for key in ("prompt_eval_count", "eval_count"):
        counters[key] = {"type": _field_shape(response, key)["type"]}
        if type(response.get(key)) is int and response[key] >= 0:
            counters[key]["value"] = response[key]
    return {
        "done": done if type(done) is bool else None,
        "finish": reason if reason in known_reasons else ("absent" if "done_reason" not in response else "other"),
        "model_matches": response.get("model") == model if type(response.get("model")) is str else None,
        "tool_calls": len(calls) if type(calls) is list else 0,
        "fields": {key: _field_shape(message, key) for key in ("content", "thinking", "reasoning_content")},
        "counters": counters,
    }


class Gateway:
    """One fresh job, one local capability token, one credential-owning host."""

    def __init__(self, ledger, lane, job_id, api_key, *, timeout_seconds=60, _transport=None, transport_observer=None, validated_request=None):
        validate_lane(lane)
        self.ledger = ledger
        job = ledger._job(job_id)
        if job["lane_id"] != lane["id"] or canonical(lane) != canonical(ledger.lanes[lane["id"]]):
            raise GatewayError("lane_or_job_mismatch")
        self.lane = json.loads(canonical(lane))
        self.job_id = job_id
        self._api_key = _key(api_key)
        self._timeout_seconds = _timeout(timeout_seconds)
        self._transport = _transport
        self._validated_request = validated_request
        self._transport_observer = transport_observer if lane["protocol"] == "ollama_chat" else None
        self.token = "nimagent-local-" + secrets.token_urlsafe(32)
        self.endpoint = None
        self.last_failure = None
        self.operator_guard = None
        self.inference_pool = None
        self.cancelled = threading.Event()
        self.performance = {key: [] for key in ("ledger_reserve_ms", "provider_ms", "ledger_finish_ms")}
        self._ordinal = 0
        self._server = self._thread = None

    def _observe_transport(self, stage, **fields):
        if self._transport_observer is None:
            return
        try:
            self._transport_observer({"stage": stage, **fields})
        except Exception:
            pass  # An observer cannot veto a request or change its verdict.

    @property
    def receipts(self):
        if hasattr(self.ledger, "job_attempts"):
            return self.ledger.job_attempts(self.job_id)
        return [row for row in self.ledger.attempts() if row["job_id"] == self.job_id]

    def timed(self, name, operation, *args, **kwargs):
        started = time.monotonic_ns()
        try:
            return operation(*args, **kwargs)
        finally:
            self.performance[name].append((time.monotonic_ns() - started) / 1_000_000)

    @contextmanager
    def inference_lease(self, client_closed):
        if self.inference_pool is None:
            yield lambda: None
            return
        def cancelled():
            return (self.cancelled.is_set() or client_closed() or
                    (self.operator_guard is not None and self.operator_guard()))
        began = time.monotonic_ns()
        try:
            lease = self.inference_pool.acquire(cancelled)
        finally:
            self.performance.setdefault("inference_queue_ms", []).append((time.monotonic_ns()-began)/1_000_000)
        try:
            yield lease.release
        finally:
            lease.release()

    def __enter__(self):
        if self.receipts or self._server is not None:
            raise GatewayError("job_already_started")
        owner = self
        class Server(HTTPServer):
            def get_request(self):
                request, address = super().get_request()
                # Bound inactivity before BaseHTTPRequestHandler reads even the
                # request line; do_POST is too late for a silent local client.
                request.settimeout(5)
                return request, address
            def handle_error(self, request, client_address):
                pass
        class Handler(BaseHTTPRequestHandler):
            def log_message(self, format, *args):
                pass
            def _reply(self, status, data):
                self.send_response(status)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(data)))
                self.send_header("Connection", "close")
                self.end_headers()
                self.wfile.write(data)
            def _error(self, status, code, *, provider_error=None, provider_http_status=None):
                error = {"code": code, "message": "Campaign request refused"}
                if provider_http_status is not None:
                    error["provider_http_status"] = provider_http_status
                    error["provider_error"] = sanitized_provider_error(provider_error)
                self._reply(status, json.dumps({"error": error}).encode())
            def do_GET(self):
                self._error(405, "post_only")
            def do_POST(self):
                self.connection.settimeout(5)
                expected_path = "/v1/chat/completions" if owner.lane["protocol"] == "openai_chat" else "/api/chat"
                if self.path != expected_path:
                    self._error(404, "unknown_route")
                    return
                if self.headers.get_all("Authorization") != ["Bearer " + owner.token]:
                    self._error(401, "local_capability_required")
                    return
                lengths = self.headers.get_all("Content-Length", [])
                if self.headers.get_all("Transfer-Encoding") or len(lengths) != 1 or not lengths[0].isascii() or not lengths[0].isdigit() or not 0 < int(lengths[0]) <= MAX_BODY_BYTES:
                    self._error(400, "invalid_body_length")
                    return
                try:
                    raw = self.rfile.read(int(lengths[0]))
                    if len(raw) != int(lengths[0]):
                        raise GatewayError("incomplete_request")
                    data = _validate_request(owner.lane, _decode(raw))
                    body = canonical(data).encode()
                    # Optional synthetic-experiment contract, invoked before any
                    # reservation or POST. Receives canonical bytes, never logs them.
                    if owner._validated_request is not None:
                        owner._validated_request(body)
                except Exception:
                    owner.last_failure = "invalid_request"
                    owner._observe_transport("not_sent", reason="request_outside_frozen_policy")
                    self._error(400, "request_outside_frozen_policy")
                    return
                if owner._transport_observer is not None:
                    owner._observe_transport("validated", think="omitted" if "think" not in data else data["think"],
                                             stream=data["stream"], messages=len(data["messages"]),
                                             tools=len(data.get("tools", [])), num_ctx=data["options"]["num_ctx"],
                                             num_predict=data["options"]["num_predict"])
                if owner.operator_guard is not None and owner.operator_guard():
                    owner.last_failure = "operator_excluded"
                    self._error(409, "operator_excluded")
                    return
                # Keep the standalone historical metadata adapter importable
                # without the newer on-demand lease helper.
                if owner.inference_pool is None:
                    self._forward(body, lambda: None)
                    return
                from campaign_resources import ResourceUnavailable
                def client_closed():
                    # Detect a caller that abandoned its local non-streaming
                    # request while waiting for a shared lease. Never consume
                    # more request bytes or send a delayed paid request.
                    try:
                        return bool(select.select([self.connection],[],[],0)[0] and
                                    self.connection.recv(1,socket.MSG_PEEK | socket.MSG_DONTWAIT) == b"")
                    except BlockingIOError:
                        return False
                    except OSError:
                        return True
                try:
                    with owner.inference_lease(client_closed) as release:
                        if owner.operator_guard is not None and owner.operator_guard():
                            owner.last_failure = "operator_excluded"
                            self._error(409,"operator_excluded")
                            return
                        if owner.inference_pool is not None and (client_closed() or owner.cancelled.is_set()):
                            return
                        self._forward(body,release)
                except ResourceUnavailable:
                    owner.last_failure = ("operator_excluded" if owner.operator_guard is not None and owner.operator_guard()
                                          else "inference_resource_wait")
                    self._error(503,"inference_resource_wait")

            def _forward(self, body, release):
                try:
                    next_ordinal = owner._ordinal + 1
                    reservation = owner.timed("ledger_reserve_ms", owner.ledger.reserve,
                        owner.job_id, next_ordinal, hashlib.sha256(body).hexdigest())
                    owner._ordinal = next_ordinal
                except BudgetError as refusal:
                    owner._observe_transport("not_sent", reason="reservation_refused")
                    if str(refusal) == "lane_configuration_rejected":
                        owner.last_failure = "configuration"
                        self._error(409, "lane_configuration_rejected")
                    elif str(refusal) == "provider_credentials_rejected":
                        owner.last_failure = "auth"
                        self._error(401, "provider_credentials_rejected")
                    else:
                        owner.last_failure = "budget"
                        self._error(429, "campaign_budget_refused")
                    return
                attempt_id = reservation["attempt_id"]
                status = None
                reason = "transport_unknown"
                owner._observe_transport("post_attempt", ordinal=next_ordinal)
                try:
                    suffix = "/chat/completions" if owner.lane["protocol"] == "openai_chat" else "/chat"
                    status, response_bytes = owner.timed("provider_ms", _request, "POST", owner.lane["base_url"] + suffix, body,
                        owner._api_key, owner._timeout_seconds, owner._transport)
                    release()
                    if not 200 <= status < 300:
                        reason = "http_error"
                        diagnostic = _provider_error(response_bytes, owner._api_key)
                        configuration = status in CONFIGURATION_HTTP_STATUSES
                        owner._observe_transport("settlement", ordinal=next_ordinal, settled=False)
                        owner.last_failure = "auth" if status in (401, 403) else "configuration" if configuration else "transport"
                        owner.timed("ledger_finish_ms", owner.ledger.finish, attempt_id, http_status=status, reason=reason, provider_error=diagnostic)
                        self._error(status if configuration or status in (401, 403) else 502,
                                    "provider_configuration_rejected" if configuration else "provider_request_rejected",
                                    provider_error=diagnostic, provider_http_status=status)
                        return
                    reason = "invalid_response"
                    response = _decode(response_bytes)
                    if _contains(response, owner._api_key):
                        reason = "secret_in_response"
                        raise GatewayError(reason)
                    if owner._transport_observer is not None:
                        owner._observe_transport("response", ordinal=next_ordinal, http_status=status,
                                                 **_ollama_response_metadata(response, owner.lane["model"]))
                    usage, response_id = _usage(owner.lane, response)
                    receipt = owner.timed("ledger_finish_ms", owner.ledger.finish, attempt_id, http_status=status, usage=usage, response_id=response_id)
                    owner._observe_transport("settlement", ordinal=next_ordinal,
                                             settled=receipt["status"] == "settled")
                    if receipt["status"] != "settled":
                        owner.last_failure = "usage"
                        self._error(502, "provider_usage_unverified")
                        return
                    self._reply(status, response_bytes)
                except (BrokenPipeError, ConnectionResetError):
                    # The complete provider receipt, if available, is already durable.
                    return
                except Exception:
                    release()
                    owner._observe_transport("settlement", ordinal=next_ordinal, settled=False)
                    owner.last_failure = "transport" if reason == "transport_unknown" else "invalid_response"
                    try:
                        if next(row for row in owner.receipts if row["attempt_id"] == attempt_id)["status"] == "reserved":
                            owner.timed("ledger_finish_ms", owner.ledger.finish, attempt_id, http_status=status, reason=reason)
                    except Exception:
                        pass  # The original reserved row remains consumed if storage fails.
                    self._error(502, "provider_outcome_unknown")
        self._server = Server(("127.0.0.1", 0), Handler)
        port = self._server.server_address[1]
        self.endpoint = f"http://127.0.0.1:{port}" + ("/v1" if self.lane["protocol"] == "openai_chat" else "/api")
        self._thread = threading.Thread(target=self._server.serve_forever, kwargs={"poll_interval": 0.05}, daemon=True)
        self._thread.start()
        return self

    def __exit__(self, exc_type, exc_value, traceback):
        self.cancelled.set()
        if self._server is not None:
            self._server.shutdown()
            self._server.server_close()
            self._thread.join(timeout=self._timeout_seconds + 6)
        self._api_key = ""

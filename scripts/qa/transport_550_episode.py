"""A bounded fixture oracle and payload-free receipts for transport 550."""
from __future__ import annotations

import copy
import hashlib
import http.client
import json
import subprocess
from urllib.parse import urlsplit

from campaign_budget import canonical
from campaign_credentials import sanitized_environment
from campaign_gateway import Gateway
from campaign_plan import sha256
from transport_550_plan import CONTEXT, OUTPUT, REQUEST_SECONDS

LOOKUP = [{"type": "function", "function": {"name": "lookup",
    "description": "Return the synthetic value associated with a key.",
    "parameters": {"type": "object", "properties": {"key": {"type": "string", "enum": ["a", "b"]}},
                   "required": ["key"], "additionalProperties": False}}}]
PROMPTS = {
    "direct": "Reply only OK.",
    "single": "Call lookup once with key a. After its result, reply only with its decimal value.",
    "chain": "Call lookup with key a. After its result, call lookup with key b. Then reply only with the sum of the two decimal values.",
}
ANSWERS = {"direct": "OK", "single": "17", "chain": "46"}
KEYS = {"direct": (), "single": ("a",), "chain": ("a", "b")}
TRUNCATED = {"length", "max_tokens", "model_context_window_exceeded"}
FINISH = TRUNCATED | {"stop", "tool_calls"}
TERMINAL = {"passed", "failed", "blocked", "indeterminate", "incompatible", "not_run"}
LEDGER_FIELDS = ("ordinal", "status", "http_status", "reason", "reserved_usd_micros",
                 "charged_usd_micros", "accounted_usd_micros", "prompt_tokens",
                 "completion_tokens", "total_tokens", "cached_prompt_tokens", "reasoning_tokens")


def message_for(case):
    return [{"role": "user", "content": PROMPTS[case]}]


def body_for(lane, history, tools):
    body = {"model": lane["model"], "stream": False, "messages": history,
            "options": {"num_ctx": CONTEXT, "num_predict": OUTPUT, "temperature": 0.0}}
    if lane["reasoning_effort"] == "none":
        body["think"] = False
    if tools:
        body["tools"] = tools
    return body


def typed_equal(left, right):
    """JSON booleans differ from numbers; signed ints differ from floats."""
    return canonical(left) == canonical(right)


def post_native(endpoint, token, body):
    target = urlsplit(endpoint)
    if target.scheme != "http" or target.hostname != "127.0.0.1" or target.path != "/api":
        raise ValueError("nonloopback_gateway")
    connection = http.client.HTTPConnection(target.hostname, target.port, timeout=REQUEST_SECONDS + 1)
    try:
        connection.request("POST", "/api/chat", body=canonical(body).encode(),
                           headers={"Authorization": "Bearer " + token, "Content-Type": "application/json"})
        response = connection.getresponse()
        if response.status != 200:
            return None
        return json.loads(response.read(4 * 1024 * 1024 + 1))
    finally:
        connection.close()


def sdk_turn(worker, gateway, history, tools, observe):
    data = dict(endpoint=gateway.endpoint, model=gateway.lane["model"], token=gateway.token,
                noThinking=gateway.lane["reasoning_effort"] == "none", history=history,
                tools=tools, observe=observe)
    proc = subprocess.run([str(worker)], input=canonical(data).encode(), stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL, env=sanitized_environment(),
                          timeout=REQUEST_SECONDS + 5, check=False)
    if proc.returncode or len(proc.stdout) > 4 * 1024 * 1024:
        return None
    return json.loads(proc.stdout)


def projected_calls(raw_calls, history, *, synthesize):
    if type(raw_calls) is not list:
        raise ValueError("invalid_calls")
    assigned = set()
    for call in raw_calls:
        if type(call) is not dict or call.get("type", "function") != "function":
            raise ValueError("invalid_call")
        identifier = call.get("id")
        if type(identifier) is str and identifier:
            if identifier in assigned:
                raise ValueError("duplicate_call")
            assigned.add(identifier)
    reserved = assigned | {c["id"] for m in history for c in m.get("tool_calls", []) if "id" in c}
    reserved |= {m["tool_call_id"] for m in history if m.get("tool_call_id")}
    result = []
    for rank, call in enumerate(raw_calls, 1):
        wire = call.get("function")
        fn = wire if type(wire) is dict else call
        arguments = fn.get("arguments")
        if isinstance(arguments, str):
            arguments = json.loads(arguments)
        if type(arguments) is not dict:
            raise ValueError("invalid_arguments")
        identifier = call.get("id", "")
        if type(identifier) is not str:
            identifier = ""
        if synthesize and not identifier:
            stem = identifier = f"ollama_tc_{rank}"
            suffix = 1
            while identifier in reserved:
                identifier = f"{stem}_{suffix}"
                suffix += 1
            reserved.add(identifier)
        value = {"function": {"name": fn.get("name", ""), "arguments": arguments}}
        if identifier:
            value["id"] = identifier
        if synthesize or "type" in call:
            value["type"] = "function"
        result.append(value)
    return result


def normalized_finish(value):
    return value.strip().lower() if type(value) is str else ""


def native_reply(raw, history, *, synthesize):
    message = raw.get("message")
    if type(message) is not dict or message.get("role", "assistant") != "assistant":
        raise ValueError("invalid_assistant")
    finish = normalized_finish(raw.get("done_reason"))
    content = message.get("content")
    return dict(content=content if type(content) is str else "", finish=finish,
                calls=[] if finish in TRUNCATED else projected_calls(
                    message.get("tool_calls", []), history, synthesize=synthesize))


def observations(reply, key, answer):
    """Apply the only fixture effect, after the entire decision is validated."""
    finish = normalized_finish(reply.get("finish"))
    if finish in TRUNCATED:
        return "truncated", None
    calls = reply["calls"]
    if key is None:
        return ("expected_answer" if finish == "stop" and not calls and
                reply["content"].strip() == answer else "wrong_answer"), None
    if finish not in {"stop", "tool_calls"} or len(calls) != 1:
        return "wrong_tool_turn", None
    function = calls[0]["function"]
    if function.get("name") != "lookup" or function.get("arguments") != {"key": key}:
        return "wrong_tool_call", None
    tool = {"role": "tool", "content": "17" if key == "a" else "29", "tool_name": "lookup"}
    if calls[0].get("id"):
        tool["tool_call_id"] = calls[0]["id"]
    return "expected_tool", tool


# Keep the loader strict and the serialized schema small. Field types and finish
# values are allowlisted at the campaign boundary, even for an SDK child.
SDK_STAGES = {"otsRequest", "otsAttempt", "otsResponse"}
SDK_FIELDS = {
    "otsRequest": ("messageCount", "toolCount", "contextLimit", "predictionLimit", "stream", "think"),
    "otsAttempt": ("retry", "httpStatus", "phase"),
    "otsResponse": ("native", "done", "modelMatches", "finish", "content", "thinking", "reasoningContent",
                    "toolCalls", "suppliedIds", "fieldInput", "fieldOutput", "input", "output", "derivedTotal"),
}
SDK_ENUMS = {"otDefault", "otFalse", "ofrAbsent", "ofrStop", "ofrLength", "ofrMaxTokens",
             "ofrContextWindow", "ofrToolCalls", "ofrOther", "apReserved", "apNotSent",
             "apResponse", "apIndeterminate", "ofAbsent", "ofNull", "ofBoolean",
             "ofInteger", "ofString", "ofOther"}


def safe_scalar(value, names):
    if value is None or type(value) is bool or (type(value) is int and 0 <= value <= 2**63 - 1):
        return value
    return value if type(value) is str and value in names else None


def safe_sdk(events):
    result = []
    for event in events[:8]:
        stage = event.get("kind")
        if stage not in SDK_STAGES:
            continue
        row = {"stage": stage}
        for key in SDK_FIELDS[stage]:
            value = event.get(key)
            if key in {"content", "thinking", "reasoningContent"} and type(value) is dict:
                row[key] = {k: safe_scalar(value.get(k), SDK_ENUMS) for k in ("kind", "bytes")}
            else:
                row[key] = safe_scalar(value, SDK_ENUMS)
        result.append(row)
    return result


def ledger_rows(rows):
    return [{field: row[field] for field in LEDGER_FIELDS} for row in rows]


class Episode:
    """One ledger job. The fixture sequence is finite, with no autonomous work."""
    def __init__(self, ledger, lane, job, key, worker, *, transport=None, observe=True):
        self.ledger, self.lane, self.job = ledger, lane, job
        self.worker, self.observe = worker, observe
        self.events, self.frames, self.bodies = [], [], []
        self.expected, self.equal = None, None
        self.gateway = Gateway(ledger, lane, job["id"], key, timeout_seconds=REQUEST_SECONDS,
                               _transport=transport, transport_observer=self.events.append if observe else None,
                               validated_request=self.check_request)

    def check_request(self, encoded):
        self.equal = self.expected is not None and typed_equal(json.loads(encoded), self.expected)
        if not self.equal:
            raise ValueError("wire_contract_mismatch")
        if self.job["phase"] == "B":
            # Equality for interactive histories, held only until the block report.
            self.bodies.append(hashlib.sha256(encoded).digest())

    def turn(self, history, tools):
        self.expected = body_for(self.lane, history, tools)
        self.equal = None
        before = len(self.events)
        raw, response, error, sdk = None, None, None, []
        try:
            if self.job["arm"] in {"sdk", "false"}:
                reply = sdk_turn(self.worker, self.gateway, history, tools, self.observe)
                if reply is not None:
                    sdk = safe_sdk(reply.get("telemetry", []))
                    same_send = len({event.get("sendId") for event in reply.get("telemetry", [])}) == 1
                    if sdk and not same_send:
                        raise ValueError("uncorrelated_sdk_turn")
                    if reply.get("ok") is True:
                        response = reply
            else:
                raw = post_native(self.gateway.endpoint, self.gateway.token, self.expected)
                if raw is not None:
                    response = native_reply(raw, history, synthesize=self.job["phase"] != "D")
        except (ValueError, KeyError, TypeError, OSError, http.client.HTTPException, subprocess.SubprocessError):
            error = "client_or_decode"
        finally:
            self.expected = None
        events = self.events[before:]
        attempts = [e["ordinal"] for e in events if e["stage"] == "post_attempt"]
        self.frames.append(dict(turn=len(self.frames) + 1, structural_parity=self.equal,
                                post_ordinals=attempts, schema_sha256=sha256(tools) if tools else None,
                                gateway=events, sdk=sdk))
        if response is None:
            rows = self.gateway.receipts
            last = rows[-1] if rows else None
            if self.equal is False:
                error = "wire_contract_mismatch"
            elif self.gateway.last_failure == "configuration":
                error = "configuration_rejected"
            elif last and last["status"] in {"reserved", "unknown"}:
                error = "provider_outcome_unknown"
            elif self.gateway.last_failure:
                error = "gateway_refused"
            else:
                error = error or "client_or_decode"
        return response, raw, error

    def receipt(self, result, effects):
        rows = self.ledger.close_job(self.job["id"])
        status, layer, reason = result
        return dict(job=self.job["id"], status=status, layer=layer,
                    reason=reason, effects=effects, turns=self.frames, attempts=ledger_rows(rows))


def error_result(error):
    if error == "provider_outcome_unknown":
        return "indeterminate", "host", error
    if error == "configuration_rejected":
        return "incompatible", "host", error
    if error == "gateway_refused":
        return "blocked", "host", error
    return "failed", "client", error


def interactive(episode):
    case = episode.job["case"]
    history, effects = message_for(case), 0
    tools = None if case == "direct" else LOOKUP
    with episode.gateway:
        for key in (*KEYS[case], None):
            reply, _, error = episode.turn(history, tools)
            if error:
                return error_result(error), effects
            verdict, tool = observations(reply, key, ANSWERS[case])
            if tool is not None:
                effects += 1
                history.extend([{"role": "assistant", "content": reply["content"], "tool_calls": reply["calls"]}, tool])
            else:
                status = "passed" if verdict == "expected_answer" else "failed"
                return (status, "model", verdict), effects
    raise AssertionError("bounded_fixture_did_not_return")


def initial(episode):
    history = message_for("single")
    with episode.gateway:
        reply, raw, error = episode.turn(history, LOOKUP)
    if error:
        return error_result(error), 0, None
    verdict, tool = observations(reply, "a", ANSWERS["single"])
    if tool is None:
        return ("failed", "model", verdict), 0, None
    # Preserve the common response as received at the native boundary. Both
    # continuations share these exact tool calls, including any omitted ID.
    message = raw["message"]
    assistant = {key: copy.deepcopy(message[key]) for key in ("content", "tool_calls") if key in message}
    assistant["role"] = "assistant"
    thinking = message.get("thinking")
    if type(thinking) is str and thinking:
        assistant["thinking"] = thinking
    return ("passed", "model", verdict), 1, [*history, assistant, tool]


def continuation(episode, initial_history):
    history = copy.deepcopy(initial_history)
    if episode.job["arm"] == "drop":
        history[1].pop("thinking", None)
    with episode.gateway:
        reply, _, error = episode.turn(history, LOOKUP)
    if error:
        return error_result(error), 0
    verdict, _ = observations(reply, None, ANSWERS["single"])
    return ("passed" if verdict == "expected_answer" else "failed", "model", verdict), 0

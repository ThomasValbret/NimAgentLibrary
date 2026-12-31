"""Synthetic provider injected by preparation. No sockets or real credentials."""
import json

from transport_550_episode import ANSWERS, KEYS, PROMPTS
from transport_550_plan import ALIASES, CONTEXT, OUTPUT
from campaign_catalogue import MODELS

REASON_SENTINEL = "fictional-reasoning-550-never-store"
KEY_SENTINEL = "fictional-transport-key-550-only"
ARG_SENTINEL = "fictional-argument-550-never-store"


def replay_call(key, supplied_id=None):
    call = {"function": {"name": "lookup", "arguments": {"key": key}}}
    if supplied_id is not None:
        call["id"] = supplied_id
    return call


def replay_response(model, *calls, content=""):
    message = {"role": "assistant", "content": content}
    if calls:
        message["tool_calls"] = calls
    return json.dumps(dict(model=model, done=True, done_reason="stop",
                           prompt_eval_count=101, eval_count=7, message=message)).encode()


class OllamaReplay:
    """Serve prerecorded fixture bytes by ordinal through the injected gateway transport."""

    def __init__(self, responses):
        self.responses = tuple(responses)
        self.requests = []

    def __call__(self, method, url, headers, body, timeout):
        assert method == "POST" and url == "https://ollama.com/api/chat"
        assert headers["Authorization"] == "Bearer " + KEY_SENTINEL
        self.requests.append(body)
        assert len(self.requests) <= len(self.responses), "unexpected extra replay request"
        return 200, self.responses[len(self.requests) - 1]


def profile():
    return {model: dict(input_rate=MODELS[model]["input_usd_micros_per_million"],
                        output_rate=MODELS[model]["output_usd_micros_per_million"], context=CONTEXT,
                        output=OUTPUT, omit=True, thinking=True, digest=None, **{"false": True})
            for model in ALIASES}


def available():
    return {model: dict(available=True, model=model, model_digest=None, digest_format=None)
            for model in ALIASES}


def simulated(method, url, headers, body, timeout):
    value = json.loads(body)
    assert method == "POST" and url == "https://ollama.com/api/chat"
    assert headers["Authorization"] == "Bearer " + KEY_SENTINEL
    history = value["messages"]
    fixture = next(k for k, prompt in PROMPTS.items() if history[0]["content"] == prompt)
    results = [m for m in history if m["role"] == "tool"]
    assert [r["content"] for r in results] == ["17", "29"][:len(results)]
    for index, result in enumerate(results):
        assert result["tool_name"] == "lookup"
        previous = [m for m in history if m["role"] == "assistant"][index]["tool_calls"][0]
        assert result.get("tool_call_id") == previous.get("id")
    reply = {"role": "assistant", "content": ANSWERS[fixture], "thinking": REASON_SENTINEL}
    if len(results) < len(KEYS[fixture]):
        reply.update(content="", tool_calls=[{"function": {"name": "lookup",
                     "arguments": {"key": KEYS[fixture][len(results)]}}}])
    return 200, json.dumps(dict(model=value["model"], done=True, done_reason="stop",
                               prompt_eval_count=CONTEXT, eval_count=OUTPUT, message=reply)).encode()

"""C08a synthetic comparison. All HTTP sockets are loopback-only."""
from contextlib import contextmanager, nullcontext
import copy
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

from test_campaign_gateway import FAKE_KEY, Gateway, Ledger, Upstream, sample_plan

ROOT = Path(__file__).resolve().parents[1]
MODEL = "fixture:latest"
MARKER = "c08a-fixture-reason"
CALL_TEXT = "visible fixture"
BINARY = ROOT / "build/tests/ollama-transport-probe"


def native_request():
    # Independent reference, derived from the native JSON contract.
    return {"model": MODEL, "stream": False,
            # Temperature is a real-valued option; integer limits remain integers.
            "options": {"num_ctx": 768, "num_predict": 100, "temperature": 0.0},
            "messages": [{"role": "user", "content": "fixture question"}]}


def native_response(**overrides):
    result = {"model": MODEL, "done": True, "done_reason": "stop",
              "prompt_eval_count": 101, "eval_count": 7,
              "message": {"role": "assistant", "content": CALL_TEXT}}
    result.update(overrides)
    return result


def call(key, call_id=None):
    value = {"function": {"name": "lookup", "arguments": {"key": key}}}
    if call_id is not None:
        value["id"] = call_id
    return value


def call_response(*calls, reason="stop", content=""):
    return native_response(done_reason=reason,
                           message={"role": "assistant", "content": content,
                                    "tool_calls": list(calls)})


def compare(expected, received):
    # Return structural differences without copying values into diagnostics.
    # Python equates True with 1 (and False with 0), including in nested
    # containers. The wire contract distinguishes JSON booleans and counters.
    if type(expected) is not type(received):
        return "type"
    if isinstance(expected, dict):
        differences = {}
        for key in expected.keys() | received.keys():
            if key not in expected or key not in received:
                differences[key] = "presence"
            elif (difference := compare(expected[key], received[key])) != {}:
                differences[key] = difference
        return differences
    if isinstance(expected, list):
        if len(expected) != len(received):
            return "length"
        return {i: difference for i, (a, b) in enumerate(zip(expected, received))
                if (difference := compare(a, b)) != {}}
    return "value" if expected != received else {}


@unittest.skipUnless(os.name == "posix", "Synthetic gateway uses the POSIX ledger")
class OllamaTransportQualification(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if not BINARY.is_file():
            raise AssertionError("Build build/tests/ollama-transport-probe before qualification")

    @contextmanager
    def route(self, responses, via_gateway=False, effort=None, gateway_observation=True):
        upstream = Upstream()
        try:
            def set_response():
                index = len(upstream.calls) - 1
                upstream.reply = (200, responses[index]) if index < len(responses) else (400, {})
            upstream.before = set_response
            with tempfile.TemporaryDirectory(prefix="c08a-") as directory:
                plan = sample_plan()
                lane = plan["lanes"][1]
                lane["reasoning_effort"] = effort
                ledger = Ledger(Path(directory) / "fixture.sqlite", plan, "e" * 64)
                seen = []
                gateway = Gateway(ledger, lane, "ol-one", FAKE_KEY, _transport=upstream.transport,
                                  transport_observer=seen.append if gateway_observation else None)
                with (gateway if via_gateway else nullcontext()):
                    url = gateway.endpoint if via_gateway else (
                        f"http://127.0.0.1:{upstream.server.server_address[1]}")
                    token = gateway.token if via_gateway else FAKE_KEY
                    yield upstream, ledger, seen, url, token
        finally:
            upstream.close()

    def native(self, route, request):
        from urllib.parse import urlsplit
        _, _, _, url, token = route
        endpoint = urlsplit(url)
        return self.http_native(endpoint, (endpoint.path or "/api") + "/chat", token, request)

    @staticmethod
    def http_native(endpoint, path, token, request):
        import http.client
        connection = http.client.HTTPConnection(endpoint.hostname, endpoint.port, timeout=3)
        try:
            connection.request("POST", path, json.dumps(request).encode(),
                               {"Authorization": f"Bearer {token}", "Content-Type": "application/json"})
            response = connection.getresponse()
            return response.status, response.read()
        finally:
            connection.close()

    def sdk(self, route, **probe):
        _, _, _, url, token = route
        completed = subprocess.run([str(BINARY), url, token],
                                   input=json.dumps(probe), text=True, capture_output=True,
                                   cwd=ROOT, timeout=15, check=True)
        self.assertNotIn(MARKER, completed.stdout + completed.stderr)
        return json.loads(completed.stdout)

    def bodies(self, route):
        calls = route[0].calls
        self.assertTrue(all(method == "POST" and path == "/api/chat" for method, path, _, _ in calls))
        return [json.loads(body) for _, _, _, body in calls]

    def test_A0_wire_parity_observer_neutrality_and_mutation_controls(self):
        for repeat in range(3):
            for via_gateway in (False, True):
                with self.subTest(repeat=repeat, gateway=via_gateway):
                    with self.route([native_response()], via_gateway) as reference_route:
                        status, reply = self.native(reference_route, native_request())
                        self.assertEqual(status, 200)
                        response = json.loads(reply)
                        expected = self.bodies(reference_route)
                    summaries = []
                    for observe, throws in ((False, False), (True, False), (True, True)):
                        with self.route([native_response()], via_gateway,
                                        gateway_observation=observe) as route:
                            result = self.sdk(route, observe=observe, observerThrows=throws)
                            self.assertEqual(compare(expected, self.bodies(route)), {})
                            self.assertEqual(len(expected), 1)
                            events = result.pop("metadata")
                            self.assertEqual(len(events), (3 if observe else 0))
                            if observe:
                                self.assertEqual(len({event["sendId"] for event in events}), 1)
                                self.assertEqual([event["kind"] for event in events],
                                                 ["otsRequest", "otsAttempt", "otsResponse"])
                                self.assertEqual(events[-1]["finish"], "ofrStop")
                                self.assertEqual(events[-1]["derivedTotal"], 108)
                            if via_gateway and observe:
                                self.assertEqual([event["stage"] for event in route[2]],
                                                 ["validated", "post_attempt", "response", "settlement"])
                            summaries.append(result)
                    self.assertEqual(summaries, [summaries[0]] * 3)
                    parsed = summaries[0]["replies"][0]
                    self.assertEqual(parsed["finish"], response["done_reason"])
                    self.assertEqual(parsed["content"], response["message"]["content"])
                    self.assertEqual(parsed["usage"], {"input": 101, "output": 7, "derived_total": 108,
                                                       "total": None, "cache": None, "reasoning": None})
                    self.assertEqual(parsed["calls"], [])
                    mutated = copy.deepcopy(response)
                    mutated["eval_count"] += 1
                    self.assertEqual(compare(response, response), {})
                    self.assertEqual(compare(response, mutated), {"eval_count": "value"})

    def test_comparator_distinguishes_nested_json_types_and_absence(self):
        self.assertEqual(compare({"think": False}, {"think": 0}), {"think": "type"})
        self.assertEqual(compare({"counts": [1]}, {"counts": [True]}), {"counts": {0: "type"}})
        self.assertEqual(compare({"count": 1}, {"count": 1.0}), {"count": "type"})
        self.assertEqual(compare({}, {"thinking": None}), {"thinking": "presence"})
        self.assertEqual(compare({"calls": []}, {"calls": [{}]}), {"calls": "length"})
        self.assertEqual(compare({"count": 0, "think": False}, {"think": False, "count": 0}), {})

    def test_A1_think_wire_types_and_frozen_gateway(self):
        absent = object()
        cells = [("otDefault", absent), ("otFalse", False), ("otTrue", True),
                 ("otLow", "low"), ("otMedium", "medium"), ("otHigh", "high")]
        for repeat in range(3):
            for setting, value in cells:
                for gateway, effort in ((False, None), (True, None), (True, "none")):
                    with self.subTest(repeat=repeat, setting=setting, gateway=gateway, effort=effort):
                        body = native_request()
                        if value is not absent:
                            body["think"] = value
                        accepted = not gateway or (value is absent if effort is None else value is False)
                        with self.route([native_response()], gateway, effort) as native_route:
                            native_status, _ = self.native(native_route, body)
                            self.assertEqual(native_status, 200 if accepted else 400)
                            expected = self.bodies(native_route)
                        with self.route([native_response()], gateway, effort) as route:
                            result = self.sdk(route, think=setting, observe=True)
                            self.assertEqual(bool(result.get("rejected")), not accepted)
                            self.assertEqual(compare(expected, self.bodies(route)), {})
                            if not accepted:
                                self.assertEqual(route[1].attempts(), [])
                                self.assertEqual(route[2][0]["stage"], "not_sent")
                            else:
                                self.assertEqual(len(expected), 1)
                                actual = expected[0].get("think", absent)
                                self.assertEqual(type(actual), type(value))
                                self.assertEqual(actual, value)
            with self.route([native_response()], True, "none") as route:
                result = self.sdk(route, effortNone=True)
                self.assertIn("replies", result)
                self.assertIs(self.bodies(route)[0]["think"], False)
            with self.route([native_response()]) as route:
                self.assertTrue(self.sdk(route, effortNone=True, think="otTrue")["rejected"])
                self.assertEqual(self.bodies(route), [])

    def test_A2_opaque_reasoning_presence_and_no_replay(self):
        for repeat in range(3):
            for key, metadata in (("thinking", "thinking"), ("reasoning_content", "reasoningContent")):
                for value in (None, "", MARKER.ljust(64, "x")):
                    for via_gateway in (False, True):
                        with self.subTest(repeat=repeat, key=key, present=value is not None, gateway=via_gateway):
                            response = call_response(call("a"), content=CALL_TEXT)
                            if value is not None:
                                response["message"][key] = value
                            with self.route([response, native_response()], via_gateway) as route:
                                result = self.sdk(route, turns=2, observe=True)
                                self.assertEqual(result["replies"][0]["content"], CALL_TEXT)
                                frame = next(e for e in result["metadata"] if e["kind"] == "otsResponse")
                                self.assertEqual(frame[metadata]["kind"], "ofAbsent" if value is None else "ofString")
                                self.assertEqual(frame[metadata]["bytes"], len(value or ""))
                                for body in self.bodies(route):
                                    self.assertNotIn(key, set().union(*(m.keys() for m in body["messages"])))
                                if via_gateway:
                                    gateway_frame = next(e for e in route[2] if e["stage"] == "response")
                                    self.assertEqual(gateway_frame["fields"][key]["type"],
                                                     "absent" if value is None else "string")
                                    self.assertNotIn(MARKER, json.dumps(route[2]))
                            with self.route([response, native_response()], via_gateway) as route:
                                result = self.sdk(route, mode="agent")
                                self.assertEqual(result["effects"], ["a"])
                                self.assertFalse(result["reason_leak"])

    def test_A2_opaque_reference_forwarding_capability_of_the_gateway(self):
        for repeat in range(3):
            for key in ("thinking", "reasoning_content"):
                for via_gateway in (False, True):
                    with self.subTest(repeat=repeat, field=key, gateway=via_gateway):
                        # Synthetic research control only. Keep the opaque input in process.
                        fixture = MARKER.ljust(64, "x")
                        response = call_response(call("a", "fixture-id"))
                        response["message"][key] = fixture
                        with self.route([response, native_response()], via_gateway) as route:
                            body = native_request()
                            status, raw = self.native(route, body)
                            self.assertEqual(status, 200)
                            assistant = json.loads(raw)["message"]
                            self.assertTrue(assistant[key] == fixture)
                            body["messages"].extend([assistant, {"role": "tool", "content": "observed-a",
                                "tool_call_id": "fixture-id", "tool_name": "lookup"}])
                            second_status, _ = self.native(route, body)
                            blocked = via_gateway and key == "reasoning_content"
                            self.assertEqual(second_status, 400 if blocked else 200)
                            requests = self.bodies(route)
                            self.assertEqual(len(requests), 1 if blocked else 2)
                            if not blocked:
                                self.assertTrue(requests[-1]["messages"][1][key] == fixture)
                            self.assertNotIn(MARKER, json.dumps(route[2]))

    def test_A3_multiple_calls_associations_and_identifier_mutation(self):
        for repeat in range(3):
            for via_gateway in (False, True):
                for permutation in (False, True):
                    with self.subTest(repeat=repeat, gateway=via_gateway, permuted=permutation):
                        responses = [call_response(call("a"), call("b", "ollama_tc_1")),
                                     call_response(call("c")), native_response()]
                        expected_ids = ["ollama_tc_1_1", "ollama_tc_1", "ollama_tc_1_2"]
                        with self.route(responses, via_gateway) as route:
                            sdk = self.sdk(route, turns=3, permuted=permutation, observe=True)
                            expected_bytes = self.bodies(route)
                            self.assertEqual([c["id"] for r in sdk["replies"] for c in r["calls"]], expected_ids)
                        with self.route(responses, via_gateway) as independent:
                            body = native_request()
                            for current, ids in zip(responses, (expected_ids[:2], expected_ids[2:], [])):
                                status, raw = self.native(independent, body)
                                self.assertEqual(status, 200)
                                self.assertEqual(compare(current, json.loads(raw)), {})
                                if not ids:
                                    continue
                                wire_calls = [{"type": "function", "id": id_,
                                               "function": call_["function"]}
                                              for id_, call_ in zip(ids, current["message"]["tool_calls"])]
                                body["messages"].append({"role": "assistant", "content": "", "tool_calls": wire_calls})
                                ordered = reversed(wire_calls) if permutation else wire_calls
                                body["messages"].extend(
                                    {"role": "tool", "content": "observed-" + c["function"]["arguments"]["key"],
                                     "tool_name": "lookup", "tool_call_id": c["id"]} for c in ordered)
                            self.assertEqual(compare(expected_bytes, self.bodies(independent)), {})
                        altered = copy.deepcopy(expected_bytes[-1])
                        altered["messages"][-1]["tool_call_id"] = expected_ids[0]
                        self.assertEqual(compare(expected_bytes[-1], altered),
                                         {"messages": {len(altered["messages"])-1: {"tool_call_id": "value"}}})
                with self.route([call_response(call("a"), call("b")), native_response()], via_gateway) as route:
                    both = self.sdk(route, mode="agent")
                    self.assertEqual(both["state"], "rsCompleted")
                    self.assertEqual(both["effects"], ["a", "b"])
                    history = self.bodies(route)[1]["messages"]
                    assistant = next(m for m in history if m.get("tool_calls"))
                    results = [m for m in history if m["role"] == "tool"]
                    self.assertEqual([m["tool_call_id"] for m in results],
                                     [c["id"] for c in assistant["tool_calls"]])
                    self.assertEqual(len({m["tool_call_id"] for m in results}), 2)
                with self.route([call_response(call("a", "duplicate"), call("b", "duplicate"))], via_gateway) as route:
                    refused = self.sdk(route, mode="agent")
                    self.assertEqual(refused["effects"], [])
                    self.assertEqual(refused["requests"], 0)
                    self.assertEqual(refused["code"], "provider_error")

    def test_A4_truncation_and_recovery_before_dispatch(self):
        reasons = ("stop", "length", "max_tokens", "model_context_window_exceeded")
        for repeat in range(3):
            for via_gateway in (False, True):
                for reason in reasons:
                    for calls, content in (((), CALL_TEXT), ((call("a"),), ""), ((call("a"),), CALL_TEXT)):
                        with self.subTest(repeat=repeat, gateway=via_gateway, reason=reason, calls=bool(calls), text=bool(content)):
                            with self.route([call_response(*calls, reason=reason, content=content),
                                             native_response()], via_gateway) as route:
                                result = self.sdk(route, mode="agent", observe=True)
                                if reason == "stop":
                                    self.assertEqual(result["state"], "rsCompleted")
                                    self.assertEqual(result["effects"], ["a"] if calls else [])
                                else:
                                    self.assertEqual(result["state"], "rsPartial")
                                    self.assertEqual(result["code"], "output_truncated")
                                    self.assertEqual(result["requests"], 0)
                                    self.assertEqual(result["effects"], [])
                                    self.assertEqual(len(self.bodies(route)), 1)
                replies = [call_response(call("prior")), call_response(call("fixture-truncated-call"), reason="length"),
                           call_response(call("fresh")), native_response()]
                with self.route(replies, via_gateway) as route:
                    result = self.sdk(route, mode="agent", retries=1)
                    self.assertEqual(result["state"], "rsCompleted")
                    self.assertEqual(result["effects"], ["prior", "fresh"])
                    self.assertEqual(result["requests"], 2)
                    self.assertNotIn("fixture-truncated-call", json.dumps(self.bodies(route)[2:]))

    def test_A5_counter_presence_nonterminal_and_model_mismatch(self):
        absent = object()
        for repeat in range(3):
            for field, values in (("eval_count", (0, absent, None, "7", True, -1)),
                                  ("prompt_eval_count", (0, absent, None, "101", False, -1)),
                                  ("done", (False,)),
                                  ("model", ("fixture:other",))):
                for value in values:
                    with self.subTest(repeat=repeat, field=field, shape=type(value).__name__):
                        response = native_response()
                        if value is absent:
                            del response[field]
                        else:
                            response[field] = value
                        with self.route([response]) as route:
                            result = self.sdk(route, observe=True)
                            if field == "done":
                                self.assertTrue(result["rejected"])
                            else:
                                usage = result["replies"][0]["usage"]
                                if field in ("eval_count", "prompt_eval_count"):
                                    self.assertEqual(usage["output" if field == "eval_count" else "input"],
                                                     value if type(value) is int and value >= 0 else None)
                                self.assertIsNone(usage["total"])
                        for sdk in (False, True):
                            with self.route([response], True) as route:
                                if sdk:
                                    accepted = "replies" in self.sdk(route)
                                else:
                                    accepted = self.native(route, native_request())[0] == 200
                                self.assertEqual(accepted, type(value) is int and value >= 0)
                                self.assertEqual(len(self.bodies(route)), 1)
                                self.assertEqual(route[1].attempts()[0]["status"],
                                                 "settled" if accepted else "unknown")
                                self.assertEqual(route[2][-1]["settled"], accepted)

    def test_A6_report_turn_refuses_same_call_without_effect(self):
        for repeat in range(3):
            for via_gateway in (False, True):
                for reserve in (False, True):
                    with self.subTest(repeat=repeat, gateway=via_gateway, reserve=reserve):
                        replies = [call_response(call("prior")), call_response(call("final")), native_response()]
                        with self.route(replies, via_gateway) as route:
                            result = self.sdk(route, mode="agent", reserve=reserve, steps=2 if reserve else 3)
                            if reserve:
                                self.assertEqual(result["code"], "finalization_tool_call_refused")
                                self.assertEqual(result["state"], "rsSuspended")
                                self.assertEqual(result["effects"], ["prior"])
                                self.assertEqual(result["requests"], 1)
                                self.assertNotIn("tools", self.bodies(route)[1])
                            else:
                                self.assertEqual(result["state"], "rsCompleted")
                                self.assertEqual(result["effects"], ["prior", "final"])
                                self.assertIn("tools", self.bodies(route)[1])

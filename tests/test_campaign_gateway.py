"""Real loopback HTTP, injected fake upstream only; zero provider requests."""
import copy
import http.client
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import os
from pathlib import Path
import socket
import ssl
import sys
import tempfile
import threading
import unittest
from unittest.mock import patch
from urllib.parse import urlsplit

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts/qa"))
from campaign_budget import Ledger
from campaign_gateway import Gateway, GatewayError, _https_request, preflight_availability
from test_campaign_budget import sample_plan

FAKE_KEY = "fictional-provider-key-only-for-tests"


class Upstream:
    def __init__(self):
        self.calls = []
        self.routes = []
        self.reply = (200, {"model": "fixture-model", "id": "fixture-response-1", "service_tier": "default",
                            "choices": [{"message": {"role": "assistant", "content": "fixture answer"}}],
                            "usage": {"prompt_tokens": 10, "completion_tokens": 4, "total_tokens": 14}})
        self.before = None
        owner = self
        class Handler(BaseHTTPRequestHandler):
            def log_message(self, format, *args):
                pass
            def do_GET(self):
                self.respond()
            def do_POST(self):
                self.respond()
            def respond(self):
                data = self.rfile.read(int(self.headers.get("Content-Length", 0)))
                owner.calls.append((self.command, self.path, dict(self.headers), data))
                if owner.before:
                    owner.before()
                status, result = owner.reply
                raw = result if isinstance(result, bytes) else json.dumps(result).encode()
                self.send_response(status)
                self.send_header("Content-Length", str(len(raw)))
                self.send_header("Location", "https://unapproved.invalid/redirect")
                self.end_headers()
                self.wfile.write(raw)
        self.server = HTTPServer(("127.0.0.1", 0), Handler)
        self.thread = threading.Thread(target=self.server.serve_forever, kwargs={"poll_interval": 0.02}, daemon=True)
        self.thread.start()

    def transport(self, method, url, headers, body, timeout_seconds):
        self.routes.append(url)
        client = http.client.HTTPConnection("127.0.0.1", self.server.server_address[1], timeout=timeout_seconds)
        try:
            client.request(method, urlsplit(url).path, body=body, headers=headers)
            response = client.getresponse()
            return response.status, response.read()
        finally:
            client.close()

    def close(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=2)


@unittest.skipUnless(os.name == "posix", "The campaign gateway uses the POSIX ledger")
class GatewayTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="nimagent-gateway-test-")
        self.addCleanup(self.temporary.cleanup)
        self.plan = sample_plan()
        self.ledger = Ledger(Path(self.temporary.name)/"budget.sqlite", self.plan, "c"*64)
        self.upstream = Upstream()
        self.addCleanup(self.upstream.close)

    def request(self, gateway, data, *, path=None, token=None):
        target = urlsplit(gateway.endpoint)
        client = http.client.HTTPConnection(target.hostname, target.port, timeout=5)
        try:
            client.request("POST", path or target.path + ("/chat/completions" if target.path == "/v1" else "/chat"),
                           body=json.dumps(data).encode(), headers={"Authorization": "Bearer " + (token or gateway.token), "Content-Type": "application/json"})
            response = client.getresponse()
            return response.status, response.read()
        finally:
            client.close()

    def body(self):
        return {"model": "fixture-model", "messages": [{"role": "user", "content": "fixture question"}],
                "max_completion_tokens": 100, "stream": False}

    def gateway(self, lane=0, job="oa-one", transport=None):
        return Gateway(self.ledger, self.plan["lanes"][lane], job, FAKE_KEY,
                       timeout_seconds=2, _transport=transport or self.upstream.transport)

    def test_inference_lease_refusal_does_not_reserve_or_send(self):
        from campaign_resources import ResourceUnavailable
        from campaign_live import classify_transport
        class FullPool:
            def acquire(self, cancelled):
                raise ResourceUnavailable("inference_resource_wait")
        with self.gateway() as gateway:
            gateway.inference_pool = FullPool()
            self.assertEqual(self.request(gateway, self.body())[0], 503)
            self.assertEqual(gateway.last_failure, "inference_resource_wait")
            self.assertEqual(len(gateway.performance["inference_queue_ms"]), 1)
            record = {"status": "failed"}
            classify_transport(record, [], gateway.last_failure)
            self.assertEqual(record["status"], "blocked")
        self.assertEqual(self.ledger.attempts(), [])
        self.assertEqual(self.upstream.calls, [])

    def test_shared_lease_across_two_active_gateways(self):
        from concurrent.futures import ThreadPoolExecutor
        from campaign_resources import ResourceUnavailable
        import time
        lock = threading.Semaphore(1)
        entered = threading.Event()
        release_first = threading.Event()
        active = []
        class Pool:
            def acquire(self, cancelled):
                if not lock.acquire(timeout=3):
                    raise ResourceUnavailable("inference_resource_wait")
                class Lease:
                    held = True
                    def release(self):
                        if self.held:
                            self.held = False
                            lock.release()
                return Lease()
        def transport(method, url, headers, body, timeout_seconds):
            active.append(1)
            try:
                self.assertEqual(len(active), 1)
                if not entered.is_set():
                    entered.set()
                    self.assertTrue(release_first.wait(2))
                return self.upstream.transport(method,url,headers,body,timeout_seconds)
            finally:
                active.pop()
        pool = Pool()
        with self.gateway(transport=transport) as one, self.gateway(job="oa-two", transport=transport) as two:
            one.inference_pool = two.inference_pool = pool
            with ThreadPoolExecutor(max_workers=2) as executor:
                first = executor.submit(self.request, one, self.body())
                self.assertTrue(entered.wait(2))
                second = executor.submit(self.request, two, self.body())
                time.sleep(.1)
                try:
                    self.assertEqual(len(self.ledger.attempts()), 1)
                    self.assertFalse(second.done())
                finally:
                    release_first.set()
                self.assertEqual(first.result(timeout=3)[0], 200)
                # Same upstream response ID may cause a usage refusal; both POSTs
                # must have occurred under an exclusive lease.
                second.result(timeout=3)
                self.assertEqual(len(self.upstream.calls), 2)
                self.assertEqual(len(two.performance["inference_queue_ms"]), 1)
        self.assertTrue(lock.acquire(blocking=False))
        lock.release()

    def test_post_reservation_is_durable_before_upstream_and_key_stays_host_side(self):
        def verify_reservation():
            reopened = Ledger(self.ledger.path, self.plan, "c"*64)
            self.assertEqual(reopened.attempts()[0]["status"], "reserved")
            self.assertEqual(reopened.summary()["accounted_usd_micros"], 1200)
        self.upstream.before = verify_reservation
        with self.gateway() as gateway:
            self.assertTrue(gateway.token.startswith("nimagent-local-"))
            self.assertNotEqual(gateway.token, FAKE_KEY)
            status, data = self.request(gateway, self.body())
            self.assertEqual(status, 200)
            self.assertNotIn(FAKE_KEY.encode(), data)
            self.assertEqual(gateway.receipts[0]["status"], "settled")
        method, path, headers, data = self.upstream.calls[0]
        self.assertEqual((method, path), ("POST", "/v1/chat/completions"))
        self.assertEqual(headers["Authorization"], "Bearer " + FAKE_KEY)
        self.assertEqual(json.loads(data)["service_tier"], "default")
        self.assertEqual(self.upstream.routes, ["https://api.openai.com/v1/chat/completions"])
        self.assertNotIn(FAKE_KEY, json.dumps(self.ledger.attempts()))
        self.assertEqual(self.ledger.summary()["accounted_usd_micros"], 18)

    def test_request_refusals_never_reserve_or_contact_upstream(self):
        variants = [dict(self.body(), model="other"), dict(self.body(), stream=True),
                    dict(self.body(), max_completion_tokens=101), dict(self.body(), max_completion_tokens=True),
                    dict(self.body(), tools=[{"type": "web_search"}]), dict(self.body(), n=2),
                    dict(self.body(), reasoning_effort="high"), dict(self.body(), service_tier="priority"),
                    dict(self.body(), messages=[{"role": "user", "content": [{"type": "image_url", "image_url": "private"}]}])]
        with self.gateway() as gateway:
            for body in variants:
                self.assertEqual(self.request(gateway, body)[0], 400)
            self.assertEqual(self.request(gateway, self.body(), token=FAKE_KEY)[0], 401)
            self.assertEqual(self.request(gateway, self.body(), path="/other")[0], 404)
        self.assertEqual(self.upstream.calls, [])
        self.assertEqual(self.ledger.attempts(), [])

    def test_operator_exclusion_after_first_settlement_never_contacts_upstream_again(self):
        from campaign_control import Control
        control = Control(Path(self.temporary.name), self.plan, enable=True)
        with self.gateway() as gateway:
            gateway.operator_guard = lambda: control.excluded(gateway.job_id)
            self.assertEqual(self.request(gateway, self.body())[0],200)
            control.exclude([gateway.job_id])
            self.assertEqual(self.request(gateway, self.body())[0],409)
            self.assertEqual(gateway.last_failure,"operator_excluded")
            self.assertEqual({name:len(samples) for name,samples in gateway.performance.items()},
                             {"ledger_reserve_ms":1,"provider_ms":1,"ledger_finish_ms":1})
        self.assertEqual(len(self.upstream.calls),1)
        self.assertEqual(len(self.ledger.attempts()),1)
        self.assertEqual(self.ledger.attempts()[0]["status"],"settled")

    def test_native_ollama_usage_and_options(self):
        self.upstream.reply = (200, {"model": "fixture:latest", "done": True,
                                    "message": {"role": "assistant", "content": "fixture"},
                                    "prompt_eval_count": 11, "eval_count": 3})
        body = {"model": "fixture:latest", "messages": [{"role": "user", "content": "fixture"}],
                "stream": False, "options": {"num_predict": 100}}
        with self.gateway(lane=1, job="ol-one") as gateway:
            self.assertEqual(self.request(gateway, body)[0], 200)
        self.assertEqual(self.ledger.attempts()[0]["charged_usd_micros"], 17)
        self.assertIsNone(self.ledger.attempts()[0]["cached_prompt_tokens"])
        self.assertIsNone(self.ledger.attempts()[0]["reasoning_tokens"])
        self.assertEqual(self.upstream.calls[0][1], "/api/chat")
        self.assertEqual(json.loads(self.upstream.calls[0][3])["options"]["num_ctx"], 1000)

    def test_explicit_reasoning_and_token_field_cannot_be_changed(self):
        plan = copy.deepcopy(self.plan)
        plan["lanes"][0].update(use_max_completion_tokens=False, reasoning_effort="low")
        with tempfile.TemporaryDirectory() as root:
            ledger = Ledger(Path(root)/"budget", plan, "c"*64)
            with Gateway(ledger, plan["lanes"][0], "oa-one", FAKE_KEY, _transport=self.upstream.transport) as gateway:
                self.assertEqual(self.request(gateway, self.body())[0], 400)
                request = self.body()
                request["max_tokens"] = request.pop("max_completion_tokens")
                request["reasoning_effort"] = "high"
                self.assertEqual(self.request(gateway, request)[0], 400)
                request["reasoning_effort"] = "low"
                self.assertEqual(self.request(gateway, request)[0], 200)
        self.assertEqual(len(self.upstream.calls), 1)
        forwarded = json.loads(self.upstream.calls[0][3])
        self.assertEqual(forwarded["max_tokens"], 100)
        self.assertEqual(forwarded["reasoning_effort"], "low")
        self.assertNotIn("max_completion_tokens", forwarded)

    def test_explicit_tool_reasoning_override_applies_only_with_nonempty_tools(self):
        plan = copy.deepcopy(self.plan)
        plan["lanes"][0].update(reasoning_effort="low", openai_tool_reasoning_effort="none")
        tool = {"type": "function", "function": {"name": "fixture_tool", "parameters": {"type": "object"}}}
        with tempfile.TemporaryDirectory() as root:
            ledger = Ledger(Path(root)/"budget", plan, "c"*64)
            with Gateway(ledger, plan["lanes"][0], "oa-one", FAKE_KEY, _transport=self.upstream.transport) as gateway:
                request = dict(self.body(), reasoning_effort="low")
                self.assertEqual(self.request(gateway, request)[0], 200)
                request["tools"] = [tool]
                self.assertEqual(self.request(gateway, request)[0], 400)
                request["reasoning_effort"] = "none"
                self.upstream.reply[1]["id"] = "fixture-response-2"
                self.assertEqual(self.request(gateway, request)[0], 200)
                request["tools"] = []
                self.assertEqual(self.request(gateway, request)[0], 400)
                request["reasoning_effort"] = "low"
                self.upstream.reply[1]["id"] = "fixture-response-3"
                self.assertEqual(self.request(gateway, request)[0], 200)
        self.assertEqual([json.loads(call[3])["reasoning_effort"] for call in self.upstream.calls],
                         ["low", "none", "low"])

    def test_legacy_reasoning_profile_with_tools_does_not_change_implicitly(self):
        plan = copy.deepcopy(self.plan)
        plan["lanes"][0]["reasoning_effort"] = "low"
        tool = {"type": "function", "function": {"name": "fixture_tool", "parameters": {"type": "object"}}}
        with tempfile.TemporaryDirectory() as root:
            ledger = Ledger(Path(root)/"budget", plan, "c"*64)
            with Gateway(ledger, plan["lanes"][0], "oa-one", FAKE_KEY, _transport=self.upstream.transport) as gateway:
                request = dict(self.body(), reasoning_effort="none", tools=[tool])
                self.assertEqual(self.request(gateway, request)[0], 400)
                request["reasoning_effort"] = "low"
                self.assertEqual(self.request(gateway, request)[0], 200)
        self.assertEqual(json.loads(self.upstream.calls[0][3])["reasoning_effort"], "low")

    def test_provider_cache_and_reasoning_are_retained_without_a_budget_discount(self):
        plan = copy.deepcopy(self.plan)
        plan["lanes"][0]["cached_input_usd_micros_per_million"] = 250000
        self.upstream.reply[1]["usage"].update(prompt_tokens_details={"cached_tokens": 8},
                                             completion_tokens_details={"reasoning_tokens": 3})
        with tempfile.TemporaryDirectory() as root:
            ledger = Ledger(Path(root)/"budget", plan, "c"*64)
            with Gateway(ledger, plan["lanes"][0], "oa-one", FAKE_KEY, _transport=self.upstream.transport) as gateway:
                status, body = self.request(gateway, self.body())
                self.assertEqual(status, 200)
                self.assertEqual(json.loads(body)["usage"]["prompt_tokens_details"]["cached_tokens"], 8)
            row = ledger.attempts()[0]
            self.assertEqual(row["cached_prompt_tokens"], 8)
            self.assertEqual(row["reasoning_tokens"], 3)
            self.assertEqual(row["estimated_usd_micros"], 12)
            self.assertEqual(row["accounted_usd_micros"], 18)

    def test_invalid_cached_tokens_are_not_published_or_refunded(self):
        self.upstream.reply[1]["usage"]["prompt_tokens_details"] = {"cached_tokens": 11}
        with self.gateway() as gateway:
            self.assertEqual(self.request(gateway, self.body())[0], 502)
            self.assertEqual(gateway.last_failure, "usage")
        row = self.ledger.attempts()[0]
        self.assertEqual(row["status"], "unknown")
        self.assertIsNone(row["cached_prompt_tokens"])
        self.assertEqual(row["accounted_usd_micros"], 1200)

    def test_ollama_thinking_profile_is_explicit(self):
        plan = copy.deepcopy(self.plan)
        plan["lanes"][1]["reasoning_effort"] = "none"
        self.upstream.reply = (200, {"model": "fixture:latest", "done": True,
                                    "prompt_eval_count": 11, "eval_count": 3,
                                    "message": {"role": "assistant", "content": "fixture"}})
        with tempfile.TemporaryDirectory() as root:
            ledger = Ledger(Path(root)/"budget", plan, "c"*64)
            with Gateway(ledger, plan["lanes"][1], "ol-one", FAKE_KEY, _transport=self.upstream.transport) as gateway:
                request = {"model": "fixture:latest", "messages": [{"role": "user", "content": "fixture"}],
                           "options": {"num_predict": 100}, "think": True}
                self.assertEqual(self.request(gateway, request)[0], 400)
                request["think"] = False
                self.assertEqual(self.request(gateway, request)[0], 200)
        self.assertEqual(len(self.upstream.calls), 1)

    def test_redirect_is_not_followed_and_unknown_is_not_replayed(self):
        self.upstream.reply = (302, {"location": "https://unapproved.invalid"})
        with self.gateway() as gateway:
            self.assertEqual(self.request(gateway, self.body())[0], 502)
            self.assertEqual(self.request(gateway, self.body())[0], 429)
        self.assertEqual(len(self.upstream.calls), 1)
        self.assertEqual(self.ledger.attempts()[0]["status"], "unknown")
        self.assertEqual(self.ledger.summary()["accounted_usd_micros"], 1200)
        with self.assertRaisesRegex(GatewayError, "already_started"):
            with self.gateway():
                self.fail("Reopened job emitted a request")

    def test_auth_failure_with_echoed_key_is_recorded_without_echoing_it(self):
        self.upstream.reply = (401, {"error": FAKE_KEY})
        with self.gateway() as gateway:
            status, body = self.request(gateway, self.body())
            self.assertEqual(status, 401)
            self.assertNotIn(FAKE_KEY.encode(), body)
            self.assertEqual(gateway.last_failure, "auth")
        self.assertEqual(self.ledger.attempts()[0]["status"], "auth_failed")
        self.assertFalse(self.ledger.admission("oa-two")["allowed"])

    def test_bad_provider_parameter_stops_lane_and_other_lanes_still_run(self):
        plan = copy.deepcopy(self.plan)
        plan["lanes"].append(dict(plan["lanes"][0], id="oa-other", model="fixture-other"))
        plan["jobs"].append(dict(plan["jobs"][0], id="oa-other-job", lane_id="oa-other"))
        self.upstream.reply = (400, {"error": {"type": "invalid_request_error", "code": "unsupported_parameter",
                                               "param": "reasoning_effort", "message": "Never forward a private prompt"}})
        with tempfile.TemporaryDirectory() as root:
            ledger = Ledger(Path(root)/"budget", plan, "c"*64)
            with Gateway(ledger, plan["lanes"][0], "oa-one", FAKE_KEY, _transport=self.upstream.transport) as gateway:
                status, body = self.request(gateway, self.body())
                self.assertEqual(status, 400)
                self.assertEqual(gateway.last_failure, "configuration")
                error = json.loads(body)["error"]
                self.assertEqual(error["code"], "provider_configuration_rejected")
                self.assertEqual(error["provider_http_status"], 400)
                self.assertEqual(error["provider_error"], {"type": "invalid_request_error",
                                                         "code": "unsupported_parameter", "param": "reasoning_effort"})
                self.assertNotIn(b"private prompt", body)
                self.assertEqual(self.request(gateway, self.body())[0], 409)
            with Gateway(ledger, plan["lanes"][0], "oa-two", FAKE_KEY, _transport=self.upstream.transport) as gateway:
                self.assertEqual(self.request(gateway, self.body())[0], 409)
                self.assertEqual(gateway.last_failure, "configuration")
            self.assertEqual(len(self.upstream.calls), 1)
            self.upstream.reply = (200, {"model": "fixture-other", "id": "fixture-other-response", "service_tier": "default",
                                        "choices": [{"message": {"role": "assistant", "content": "fixture answer"}}],
                                        "usage": {"prompt_tokens": 10, "completion_tokens": 4, "total_tokens": 14}})
            with Gateway(ledger, plan["lanes"][2], "oa-other-job", FAKE_KEY, _transport=self.upstream.transport) as gateway:
                self.assertEqual(self.request(gateway, dict(self.body(), model="fixture-other"))[0], 200)
            self.upstream.reply = (200, {"model": "fixture:latest", "done": True,
                                        "message": {"role": "assistant", "content": "fixture"},
                                        "prompt_eval_count": 11, "eval_count": 3})
            with Gateway(ledger, plan["lanes"][1], "ol-one", FAKE_KEY, _transport=self.upstream.transport) as gateway:
                request = {"model": "fixture:latest", "messages": [{"role": "user", "content": "fixture"}],
                           "options": {"num_predict": 100}, "stream": False}
                self.assertEqual(self.request(gateway, request)[0], 200)
            self.assertEqual(len(self.upstream.calls), 3)
            self.assertEqual(ledger.attempts()[0]["accounted_usd_micros"], 1200)
            self.assertEqual(ledger.summary()["accounted_usd_micros"], 1200 + 18 + 17)
            self.assertFalse(ledger.summary()["cleanup_allowed"])

    def test_malformed_or_secret_provider_errors_keep_status_without_body(self):
        cases = [(404, b"not JSON: private error"),
                 (422, {"error": {"type": "invalid_request_error", "code": "unsupported_value",
                                  "param": "reasoning_effort", "message": FAKE_KEY}}),
                 (400, {"error": {"type": "private error", "code": "https://private.invalid/?key=secret",
                                  "param": ["reasoning_effort"]}})]
        for status, response in cases:
            with self.subTest(status=status), tempfile.TemporaryDirectory() as root:
                self.upstream.reply = (status, response)
                ledger = Ledger(Path(root)/"budget", self.plan, "c"*64)
                with Gateway(ledger, self.plan["lanes"][0], "oa-one", FAKE_KEY, _transport=self.upstream.transport) as gateway:
                    result_status, body = self.request(gateway, self.body())
                    self.assertEqual(result_status, status)
                    self.assertEqual(gateway.last_failure, "configuration")
                    error = json.loads(body)["error"]
                    self.assertEqual(error["provider_error"], {"type": None, "code": None, "param": None})
                    self.assertNotIn(FAKE_KEY.encode(), body)
                    self.assertNotIn(b"private", body)
                self.assertEqual(ledger.attempts()[0]["http_status"], status)
                self.assertEqual(ledger.attempts()[0]["accounted_usd_micros"], 1200)
                self.assertIsNone(ledger.attempts()[0]["provider_error_code"])

    def test_missing_usage_and_secret_in_success_are_never_published_to_worker(self):
        for secret in (False, True):
            with tempfile.TemporaryDirectory() as root:
                ledger = Ledger(Path(root)/"budget", self.plan, "c"*64)
                response = {"model": "fixture-model", "id": "response", "choices": [{"message": {"content": FAKE_KEY if secret else "fixture"}}]}
                if secret:
                    response["usage"] = {"prompt_tokens": 1, "completion_tokens": 1, "total_tokens": 2}
                self.upstream.reply = (200, response)
                with Gateway(ledger, self.plan["lanes"][0], "oa-one", FAKE_KEY, _transport=self.upstream.transport) as gateway:
                    status, body = self.request(gateway, self.body())
                    self.assertEqual(status, 502)
                    self.assertNotIn(FAKE_KEY.encode(), body)
                self.assertEqual(ledger.attempts()[0]["status"], "unknown")
                self.assertEqual(ledger.summary()["accounted_usd_micros"], 1200)

    def test_transport_timeout_keeps_reservation(self):
        def timeout(*args):
            raise TimeoutError(FAKE_KEY)
        with self.gateway(transport=timeout) as gateway:
            status, body = self.request(gateway, self.body())
            self.assertEqual(status, 502)
            self.assertNotIn(FAKE_KEY.encode(), body)
        self.assertEqual(self.ledger.attempts()[0]["status"], "unknown")

    def test_silent_client_cannot_block_context_exit_indefinitely(self):
        gateway = self.gateway()
        gateway.__enter__()
        target = urlsplit(gateway.endpoint)
        accepted, exited = threading.Event(), threading.Event()
        handler = gateway._server.RequestHandlerClass
        original_setup = handler.setup
        def setup(request_handler):
            original_setup(request_handler)
            accepted.set()
        def close_gateway():
            try:
                gateway.__exit__(None, None, None)
            finally:
                exited.set()
        client = None
        closer = None
        try:
            with patch.object(handler, "setup", setup):
                client = socket.create_connection((target.hostname, target.port), timeout=1)
                self.assertTrue(accepted.wait(1), "Gateway did not accept the silent client")
                closer = threading.Thread(target=close_gateway, daemon=True)
                closer.start()
                self.assertTrue(exited.wait(6.5), "Silent HTTP client blocked context exit")
        finally:
            if client is not None:
                client.close()
            if closer is None:
                close_gateway()
            else:
                closer.join(timeout=2)
        self.assertEqual(self.upstream.calls, [])
        self.assertEqual(self.ledger.attempts(), [])

    def test_preflight_reads_exact_metadata_route_without_inference(self):
        self.upstream.reply = (200, {"id": "fixture-model", "other": "not returned"})
        receipt = preflight_availability(self.plan["lanes"][0], FAKE_KEY, _transport=self.upstream.transport)
        self.assertTrue(receipt["available"])
        self.assertEqual(self.upstream.calls[-1][:2], ("GET", "/v1/models/fixture-model"))
        self.assertEqual(receipt["inference_requests"], 0)
        self.assertNotIn("other", receipt)
        self.upstream.reply = (200, {"models": [{"name": "fixture:latest", "digest": "d"*64}]})
        receipt = preflight_availability(self.plan["lanes"][1], FAKE_KEY, _transport=self.upstream.transport)
        self.assertEqual(self.upstream.calls[-1][:2], ("GET", "/api/tags"))
        self.assertEqual(receipt["model_digest"], "d"*64)
        self.assertTrue(receipt["digest_reported"])
        self.assertEqual(receipt["digest_format"], "sha256")
        self.assertEqual(self.ledger.attempts(), [])

    def test_preflight_cloud_catalogue_keeps_exact_names_and_short_identifiers(self):
        # Public /api/tags shape observed on 2026-12-13. These are direct cloud
        # API names, not the -cloud aliases consumed by the local Ollama client.
        models = [{"name": "gpt-oss:120b", "model": "gpt-oss:120b", "digest": "d98fe6ba01e6"},
                  {"name": "deepseek-v4.1-flash:1017", "model": "deepseek-v4.1-flash:1017", "digest": "7f8e880bc207"}]
        self.upstream.reply = (200, {"models": models})
        for model in models:
            lane = dict(self.plan["lanes"][1], model=model["name"])
            with self.subTest(model=lane["model"]):
                result = preflight_availability(lane, FAKE_KEY, _transport=self.upstream.transport)
                self.assertTrue(result["available"])
                self.assertEqual(result["reason"], "available")
                self.assertEqual(result["model"], lane["model"])
                self.assertEqual(result["model_digest"], model["digest"])
                self.assertEqual(result["digest_format"], "catalogue_id_12")
                self.assertTrue(result["digest_reported"])
                self.assertEqual(result["inference_requests"], 0)
                self.assertEqual(result["network_requests"], 1)
        self.assertEqual(self.upstream.routes, ["https://ollama.com/api/tags"] * 2)
        self.assertEqual([(call[0], call[3]) for call in self.upstream.calls], [("GET", b"")] * 2)
        self.assertEqual(self.ledger.attempts(), [])

    def test_preflight_full_digest_and_missing_digest_remain_distinct(self):
        for value in ("d" * 64, "sha256:" + "d" * 64, None, ""):
            with self.subTest(digest=value):
                row = {"name": "fixture:latest"}
                if value is not None:
                    row["digest"] = value
                self.upstream.reply = (200, {"models": [row]})
                result = preflight_availability(self.plan["lanes"][1], FAKE_KEY, _transport=self.upstream.transport)
                self.assertTrue(result["available"])
                self.assertEqual(result["model_digest"], "d" * 64 if value else None)
                self.assertEqual(result["digest_format"], "sha256" if value else None)
                self.assertEqual(result["digest_reported"], bool(value))

    def test_preflight_rejects_malformed_digest_with_specific_redacted_reason(self):
        for value in ("d" * 11, "d" * 13, "d" * 63, "d" * 65, "sha256:" + "d" * 12,
                      "G" * 12, "d" * 12 + "\n", 123, True, [], {}, "not-a-digest"):
            with self.subTest(digest=value):
                self.upstream.reply = (200, {"models": [{"name": "fixture:latest", "digest": value}]})
                result = preflight_availability(self.plan["lanes"][1], FAKE_KEY, _transport=self.upstream.transport)
                self.assertFalse(result["available"])
                self.assertEqual(result["reason"], "invalid_model_digest")
                self.assertIsNone(result["model_digest"])
                self.assertIsNone(result["digest_format"])
                self.assertFalse(result["digest_reported"])
                self.assertEqual(result["inference_requests"], 0)
        self.assertEqual(self.ledger.attempts(), [])

    def test_preflight_short_digest_never_relaxes_model_matching_or_redaction(self):
        row = {"name": "fixture:latest", "digest": "d98fe6ba01e6"}
        cases = [({"models": [dict(row, name="fixture:latest-cloud")]}, "model_not_found"),
                 ({"models": [row, row]}, "ambiguous_model_metadata"),
                 ({"models": [dict(row, detail=FAKE_KEY)]}, "availability_unverified"),
                 ({"models": [dict(row, digest=FAKE_KEY)]}, "availability_unverified")]
        for body, reason in cases:
            with self.subTest(reason=reason, body=body):
                self.upstream.reply = (200, body)
                result = preflight_availability(self.plan["lanes"][1], FAKE_KEY, _transport=self.upstream.transport)
                self.assertFalse(result["available"])
                self.assertEqual(result["reason"], reason)
                self.assertIsNone(result["model_digest"])
                self.assertFalse(result["digest_reported"])
                self.assertNotIn(FAKE_KEY, json.dumps(result))
        def faulty_transport(*args):
            raise GatewayError(FAKE_KEY)
        result = preflight_availability(self.plan["lanes"][1], FAKE_KEY, _transport=faulty_transport)
        self.assertEqual(result["reason"], "availability_unverified")
        self.assertNotIn(FAKE_KEY, json.dumps(result))

    def test_preflight_refuses_unknown_model_redirect_and_secret(self):
        for status, body in [(200, {"id": "different"}), (302, {}), (200, {"id": "fixture-model", "error": FAKE_KEY}), (401, {"error": FAKE_KEY})]:
            self.upstream.reply = (status, body)
            result = preflight_availability(self.plan["lanes"][0], FAKE_KEY, _transport=self.upstream.transport)
            self.assertFalse(result["available"])
            self.assertNotIn(FAKE_KEY, json.dumps(result))

    def test_default_transport_uses_verified_tls_without_proxy_or_reconnect(self):
        calls = []
        class Response:
            status = 200
            def read(self, size): return b'{}'
        class Connection:
            sock = None
            auto_open = 1
            def __init__(self, host, timeout, context):
                calls.append((host, context.check_hostname, context.verify_mode))
            def connect(self): calls.append("connect")
            def request(self, method, path, body, headers): calls.append((method, path, self.auto_open))
            def getresponse(self): return Response()
            def close(self): pass
        with patch("campaign_gateway.http.client.HTTPSConnection", Connection), patch.dict(os.environ, {"HTTPS_PROXY": "http://unapproved.invalid"}):
            self.assertEqual(_https_request("GET", "https://api.openai.com/v1/models/f", {}, None, 1), (200, b'{}'))
        self.assertEqual(calls, [("api.openai.com", True, ssl.CERT_REQUIRED), "connect", ("GET", "/v1/models/f", 0)])

    def test_expired_dns_connect_cannot_send_later(self):
        released, closed_late = threading.Event(), threading.Event()
        sends = []
        class Connection:
            sock = None
            def __init__(self, *args, **kwargs): pass
            def connect(self): released.wait(2)
            def request(self, *args, **kwargs): sends.append(True)
            def close(self):
                if released.is_set(): closed_late.set()
        with patch("campaign_gateway.http.client.HTTPSConnection", Connection):
            with self.assertRaises(GatewayError):
                _https_request("POST", "https://api.openai.com/v1/chat/completions", {}, b'{}', 0.02)
            released.set()
            self.assertTrue(closed_late.wait(1))
        self.assertEqual(sends, [])


if __name__ == "__main__":
    unittest.main()

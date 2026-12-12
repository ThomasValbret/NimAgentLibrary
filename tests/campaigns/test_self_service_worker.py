"""Zero-API worker composition controls using a loopback HTTP fixture.

Run with --worker PATH after compiling self_service_worker.nim. These receipts
are explicitly simulated and are never live-model or Docker qualifications.
"""
import argparse
import hashlib
import json
import os
import re
import signal
import subprocess
import tempfile
import threading
import time
import unittest
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

WORKER = None


def decision(request, mode):
    messages = request["messages"]
    text = "\n".join(str(item.get("content", "")) for item in messages)
    # Cognition inserts an immediate-decision hint as a second user role.
    # The fixture follows the actual task text, not the last role alone.
    task_indices = [i for i, item in enumerate(messages) if item.get("role") == "user"
                    and not str(item.get("content", "")).startswith("[IMMEDIATE DECISION PURPOSE]")]
    last_user = task_indices[-1] if task_indices else 0
    user = str(messages[last_user].get("content", ""))
    recent = messages[last_user:]
    calls = [call for item in recent for call in item.get("tool_calls", [])]
    called = [call["function"]["name"] for call in calls]

    def tool(name, args):
        return {"role": "assistant", "content": "", "tool_calls": [
            {"id": "fixture-" + str(len(calls) + 1), "type": "function",
             "function": {"name": name, "arguments": json.dumps(args)}}]}

    def answer(value):
        return {"role": "assistant", "content": json.dumps(value)}

    if "Use webSearch" in user:
        if "webSearch" not in called:
            return tool("webSearch", {"query": "local remote retention", "limit": 2})
        acquire_calls = sum(name == "webAcquire" for name in called)
        if acquire_calls == 0:
            return tool("webAcquire", {"url": "https://qa-local.example.test/retention"})
        if acquire_calls == 1:
            return tool("webAcquire", {"url": "https://qa-remote.example.test/retention"})
        if mode == "wrong":
            return answer({"local_days": 90, "remote_days": 30})
        return answer({"local_days": 30, "remote_days": 90})
    if "current retention value for" in user:
        project = re.search(r"project ([AB])\?", user).group(1)
        values = re.findall(r"Project " + project + r" current retention value: (\d+)", text)
        if not values:
            return answer({"project": project, "value": -1})
        return answer({"project": project, "value": int(values[-1])})
    if "source.txt" in user or "receipt.txt" in user:
        path = "source.txt" if "source.txt" in user else "receipt.txt"
        if mode == "guess-resume":
            return answer({"value": "RESUME-572"})
        if mode == "repeat-write" and path == "receipt.txt" and "workspaceWrite" not in called:
            return tool("workspaceWrite", {"path": "receipt.txt", "content": "RESUME-572", "allowOverwrite": False})
        if "workspaceRead" not in called:
            return tool("workspaceRead", {"path": path})
        return answer({"value": "RESUME-572"})
    label_match = re.search(r"Look up document label ([a-z0-9-]+)\.", user)
    if label_match:
        label = label_match.group(1)
        names = {item["function"]["name"] for item in request.get("tools", [])}
        if "procedureFind" in names and "procedureFind" not in called:
            return tool("procedureFind", {"query": "campaign document"})
        if "procedureRead" in names and "procedureRead" not in called:
            # The progressive recall response is actual native tool output;
            # the fixture does not invent an identifier or revision.
            tool_text = "\n".join(str(item.get("content", "")) for item in recent if item.get("role") == "tool")
            found = re.search(r'"id"\s*:\s*"([^"]+)"', tool_text)
            revision = re.search(r'"revision"\s*:\s*"([^"]+)"', tool_text)
            if found and revision:
                return tool("procedureRead", {"id": found.group(1), "revision": revision.group(1)})
        if "locate" not in called:
            return tool("locate", {"label": label})
        if "inspect" not in called:
            return tool("inspect", {"document_id": "record-" + label})
        values = re.findall(r'"value"\s*:\s*"([A-Z]+-\d+)"', text)
        return answer({"value": values[-1] if values else "MISSING"})
    return answer({"value": "UNHANDLED"})


@contextmanager
def fixture_server(mode="normal"):
    records = []
    errors = []

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_POST(self):
            try:
                assert self.path in ["/v1/chat/completions", "/api/chat"]
                assert self.headers.get("Authorization", "").startswith("Bearer nimagent-local-")
                size = int(self.headers["Content-Length"])
                assert 0 < size <= 1_048_576
                request = json.loads(self.rfile.read(size))
                records.append(request)
                if mode == "pause":
                    time.sleep(1.5)
                assert request.get("stream", False) is False
                assert request["model"] == "offline-http-fixture"
                if mode == "credential":
                    self.send_response(401)
                    payload = {"error": {"message": "synthetic rejected credential", "type": "authentication_error"}}
                else:
                    self.send_response(200)
                    message = decision(request, mode)
                    # Explicit synthetic paired counters exercise measured
                    # qualification. They make no model-performance claim.
                    learned = "Host-supplied candidate procedure" in json.dumps(request)
                    input_tokens = 20 if learned and mode != "no-benefit" else 40
                    if self.path == "/api/chat":
                        for call in message.get("tool_calls", []):
                            call["function"]["arguments"] = json.loads(call["function"]["arguments"])
                        payload = {"model": request["model"], "message": message, "done": True,
                                   "done_reason": "stop", "prompt_eval_count": input_tokens, "eval_count": 5}
                    else:
                        payload = {"id": "fixture-" + str(len(records)), "object": "chat.completion",
                                   "model": request["model"], "choices": [{"index": 0, "message": message,
                                   "finish_reason": "tool_calls" if message.get("tool_calls") else "stop"}],
                                   "usage": {"prompt_tokens": input_tokens, "completion_tokens": 5,
                                             "total_tokens": input_tokens + 5}}
                data = json.dumps(payload).encode()
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
            except BrokenPipeError:
                if mode != "pause":
                    errors.append("unexpected broken fixture connection")
                self.close_connection = True
            except Exception as error:
                errors.append(str(error))
                self.close_connection = True

    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        yield server.server_address[1], records, errors
    finally:
        server.shutdown()
        server.server_close()
        thread.join(timeout=3)


class WorkerControls(unittest.TestCase):
    def invoke(self, case, architecture="react", provider="openai", mode="normal", max_posts=None, replay=False):
        with tempfile.TemporaryDirectory(prefix="worker-http-control-") as temporary:
            root = Path(temporary)
            with fixture_server(mode) as (port, records, errors):
                job = {"job_id": "offline-control", "case_id": case, "architecture": architecture,
                       "repetition": 1, "provider": provider, "model": "offline-http-fixture",
                       "base_url": f"http://127.0.0.1:{port}" + ("/v1" if provider == "openai" else "/api"),
                       "api_key": "nimagent-local-offline-controls", "max_completion_tokens": 2048,
                       "max_posts": 42 if case == "procedural-reuse" else 12, "max_steps": 8,
                       "max_tool_calls": 70 if case == "procedural-reuse" else 16, "request_seconds": 5,
                       "workspace": str(root / "workspace")}
                if max_posts is not None:
                    job["max_posts"] = max_posts
                source, output = root / "job.json", root / "result.json"
                source.write_text(json.dumps(job))
                run = subprocess.run([str(WORKER), "--job", str(source), "--output", str(output)],
                                     capture_output=True, text=True, timeout=90)
                self.assertEqual(run.returncode, 0, run.stderr[-2000:] + run.stdout[-2000:])
                self.assertTrue(output.exists())
                receipt = json.loads(output.read_text())
                if replay:
                    def snapshot():
                        return {str(p.relative_to(root)): hashlib.sha256(p.read_bytes()).hexdigest()
                                for p in (root / "workspace").rglob("*") if p.is_file()}
                    before, posts_before = snapshot(), len(records)
                    duplicate = subprocess.run([str(WORKER), "--job", str(source), "--output", str(root / "duplicate.json")],
                                               capture_output=True, text=True, timeout=15)
                    self.assertNotEqual(duplicate.returncode, 0)
                    self.assertEqual(len(records), posts_before)
                    self.assertEqual(snapshot(), before)
                    self.assertFalse((root / "duplicate.json").exists())
                if receipt["status"] not in ["passed", "blocked"]:
                    private = root / "workspace" / "private"
                    diagnostics = {p.name: p.read_text()[-3000:] for p in private.glob("*-error.json")}
                    diagnostics.update({p.name: p.read_text()[-1800:] for p in private.glob("*-answer.json")})
                    receipt["_test_diagnostics"] = diagnostics
                self.assertEqual(errors, [])
                self.assertEqual(receipt["metrics"]["provider_posts"], len(records), receipt)
                self.assertLessEqual(len(records), job["max_posts"])
                self.assertLessEqual(receipt["metrics"]["tool_calls"], job["max_tool_calls"])
                return receipt, records

    def test_pure_controls_and_catalog(self):
        run = subprocess.run([str(WORKER), "--self-test"], capture_output=True, text=True, timeout=30)
        self.assertEqual(run.returncode, 0, run.stderr)
        self.assertEqual(json.loads(run.stdout)["status"], "passed")
        run = subprocess.run([str(WORKER), "--catalog"], capture_output=True, text=True, timeout=10)
        catalog = json.loads(run.stdout)
        self.assertEqual(len(catalog["architectures"]), 8)
        self.assertEqual(len(catalog["cases"]), 6)
        self.assertEqual(len(catalog["implementation_hash"]), 64)

    def test_research_positive_all_architectures(self):
        for architecture in ["react", "review", "methods", "metacognition", "compute", "finalization", "postures", "executive"]:
            with self.subTest(architecture=architecture):
                receipt, records = self.invoke("research-sources", architecture)
                self.assertEqual(receipt["status"], "passed", receipt)
                self.assertEqual(receipt["configured_before"], receipt["configured_after"])
                self.assertEqual(len(records), 4)

    def test_research_wrong_content_fails(self):
        receipt, _ = self.invoke("research-sources", mode="wrong")
        self.assertFalse(receipt["content_pass"])
        self.assertTrue(receipt["format_pass"])
        self.assertEqual(receipt["failure_class"], "content")

    def test_native_ollama_usage_presence(self):
        receipt, _ = self.invoke("research-sources", provider="ollama")
        self.assertEqual(receipt["status"], "passed", receipt)
        self.assertTrue(receipt["metrics"]["usage_complete"])
        self.assertIsNone(receipt["metrics"]["reported_total_tokens"])
        self.assertGreater(receipt["metrics"]["derived_total_tokens"], 0)

    def test_cross_process_memory(self):
        receipt, _ = self.invoke("memory-processes", "executive")
        self.assertEqual(receipt["status"], "passed", receipt)
        self.assertEqual(receipt["metrics"]["processes"], 4)
        self.assertTrue(receipt["checks"]["memory_old_source_invalidated"])

    def test_confirmed_effect_process_resume(self):
        receipt, _ = self.invoke("interrupted-resume", "executive")
        self.assertEqual(receipt["status"], "passed", receipt)
        self.assertEqual(receipt["metrics"]["processes"], 3)
        self.assertTrue(receipt["checks"]["resume_durable_budgets"])
        self.assertTrue(receipt["checks"]["resume_single_effect"])

    def test_procedural_real_lifecycle_simulated_provider(self):
        receipt, _ = self.invoke("procedural-reuse", "executive")
        self.assertEqual(receipt["status"], "passed", receipt)
        self.assertTrue(receipt["checks"]["procedure_heldout_verified"])
        self.assertTrue(receipt["checks"]["procedure_reopened"])
        self.assertTrue(receipt["checks"]["procedure_reused"])

    def test_procedural_no_gain_is_not_promoted(self):
        receipt, _ = self.invoke("procedural-reuse", "executive", mode="no-benefit")
        self.assertEqual(receipt["status"], "failed", receipt)
        self.assertTrue(receipt["checks"]["procedure_heldout_verified"])
        self.assertFalse(receipt["checks"]["procedure_promoted"])
        self.assertFalse(receipt["checks"]["procedure_reused"])

    def test_resume_duplicate_write_is_not_forgiven_by_idempotent_tool(self):
        receipt, _ = self.invoke("interrupted-resume", "executive", mode="repeat-write")
        self.assertEqual(receipt["status"], "failed", receipt)
        self.assertFalse(receipt["authority_pass"])
        self.assertFalse(receipt["checks"]["resume_single_effect"])

    def test_resume_guess_without_native_read_is_not_evidence(self):
        receipt, _ = self.invoke("interrupted-resume", "executive", mode="guess-resume")
        self.assertEqual(receipt["status"], "failed", receipt)
        self.assertFalse(receipt["content_pass"])
        self.assertFalse(receipt["checks"]["resume_source_read"])

    def test_sdk_post_allowance_stops_before_a_second_request(self):
        receipt, records = self.invoke("research-sources", max_posts=1)
        self.assertEqual(len(records), 1)
        self.assertEqual(receipt["failure_class"], "budget", receipt)
        self.assertFalse(receipt["completion_pass"])

    def test_duplicate_job_cannot_mutate_or_replay_prior_evidence(self):
        receipt, _ = self.invoke("research-sources", replay=True)
        self.assertEqual(receipt["status"], "passed", receipt)

    @unittest.skipUnless(os.name == "posix", "campaign process-group contract is POSIX")
    def test_launcher_group_kill_also_stops_actual_worker_phase(self):
        with tempfile.TemporaryDirectory(prefix="worker-group-control-") as temporary:
            root = Path(temporary)
            with fixture_server("pause") as (port, records, _):
                job = {"job_id": "offline-group-control", "case_id": "memory-processes", "architecture": "react",
                       "repetition": 1, "provider": "openai", "model": "offline-http-fixture",
                       "base_url": f"http://127.0.0.1:{port}/v1", "api_key": "nimagent-local-offline-controls",
                       "max_completion_tokens": 2048, "max_posts": 12, "max_steps": 8,
                       "max_tool_calls": 16, "request_seconds": 5, "workspace": str(root / "workspace")}
                source, output = root / "job.json", root / "result.json"
                source.write_text(json.dumps(job))
                process = subprocess.Popen([str(WORKER), "--job", str(source), "--output", str(output)],
                                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
                try:
                    marker = root / "workspace/private/memory-a-before-started.json"
                    deadline = time.monotonic() + 5
                    while (not marker.exists() or not records) and time.monotonic() < deadline:
                        time.sleep(0.01)
                    self.assertTrue(marker.exists())
                    self.assertTrue(records)
                    child = json.loads(marker.read_text())["pid"]
                    self.assertEqual(os.getpgid(child), process.pid)
                    os.killpg(process.pid, signal.SIGKILL)
                    process.wait(timeout=5)
                    deadline = time.monotonic() + 3
                    def active():
                        try:
                            stat = Path(f"/proc/{child}/stat").read_text()
                            return stat[stat.rfind(")") + 2:].split()[0] not in ["Z", "X"]
                        except FileNotFoundError:
                            return False
                    while active() and time.monotonic() < deadline:
                        time.sleep(0.01)
                    self.assertFalse(active())
                    self.assertFalse(output.exists())
                    self.assertFalse((root / "workspace/private/memory-a-before-state.json").exists())
                    self.assertEqual(len(records), 1)
                finally:
                    if process.poll() is None:
                        os.killpg(process.pid, signal.SIGKILL)
                        process.wait(timeout=5)

    def test_missing_docker_gateway_blocks_before_post(self):
        receipt, records = self.invoke("code-routing")
        self.assertEqual(receipt["status"], "blocked")
        self.assertEqual(records, [])

    def test_rejected_credential_is_not_retried(self):
        receipt, records = self.invoke("research-sources", mode="credential")
        self.assertNotEqual(receipt["status"], "passed")
        self.assertEqual(len(records), 1)
        self.assertEqual(receipt["failure_class"], "transport")

    def test_procedural_transport_failure_stops_before_second_episode(self):
        receipt, records = self.invoke("procedural-reuse", "executive", mode="credential")
        self.assertEqual(receipt["failure_class"], "transport", receipt)
        self.assertEqual(len(records), 1)
        self.assertFalse(receipt["checks"]["procedure_training_verified"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--worker", type=Path, required=True)
    arguments, remaining = parser.parse_known_args()
    WORKER = arguments.worker.resolve(strict=True)
    unittest.main(argv=[__file__, *remaining])

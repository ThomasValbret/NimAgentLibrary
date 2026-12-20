"""External operator/observer for independent SDK-only harness executables.
Uses a loopback HTTP protocol fixture, never a local or cloud LLM.
The agent source, documents, task arguments and observer are independent.
"""
import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
import pty
import select
import time
from pathlib import Path
import subprocess
import tempfile
import threading

NAMES = ("basic", "code_review", "document_meta", "terminal", "code_reactive", "code_progressive")
STRUCTURED = ("structured", "structured_tui_only")
EXPECTED_CHECKS = 13


class Observer(BaseHTTPRequestHandler):
    def do_POST(self):
        request = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        self.server.requests.append((self.path, request))
        kind = "application/json"
        task = next((m.get("content", "") for m in reversed(request["messages"])
                     if m["role"] == "user"), "")
        text = "EXTERNAL-ANSWER"
        stop = "stop"
        if "External object valid" in task:
            text = '```json\n{"answer":"EXTERNAL-ANSWER"}\n```'
        elif "External object invalid" in task:
            text = '```json\n{"answer":42}\n```'
        elif "External object partial" in task:
            text, stop = '{"answer":"EXTERNAL-ANSWER"}', "length"
        if self.path == "/api/chat":
            answer = {"model": request["model"], "message": {"role": "assistant", "content": text},
                      "done": True, "done_reason": stop, "eval_count": 2, "prompt_eval_count": 20}
            data = json.dumps(answer).encode()
        elif self.path == "/v1/chat/completions" and request.get("stream"):
            kind = "text/event-stream"
            frames = [{"choices":[{"delta":{"content":text}}]},
                      {"choices":[{"delta":{},"finish_reason":stop}]}]
            data = ("".join("data: "+json.dumps(f)+"\n\n" for f in frames)+"data: [DONE]\n\n").encode()
        elif self.path == "/v1/chat/completions":
            data = json.dumps({"model":request["model"],"choices":[{"message":{"role":"assistant","content":text},"finish_reason":stop}],"usage":{"prompt_tokens":20,"completion_tokens":2,"total_tokens":22}}).encode()
        else:
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *_):
        pass


def tui_session(binary, args, lines, root, env):
    master, slave = pty.openpty()
    proc = subprocess.Popen([str(binary), *args], cwd=root,
                            env=dict(env, TERM="dumb", NO_COLOR="1"),
                            stdin=slave, stdout=slave, stderr=slave, close_fds=True)
    os.close(slave)
    output = b""
    sent = 0
    prompts = 0
    deadline = time.monotonic() + 30
    try:
        while time.monotonic() < deadline:
            if select.select([master], [], [], .1)[0]:
                try:
                    chunk = os.read(master, 65536)
                except OSError:
                    break
                if not chunk: break
                output += chunk
                n = output.count(b"User: ")
                if n > prompts and sent < len(lines):
                    prompts = n
                    os.write(master, (lines[sent]+"\n").encode())
                    sent += 1
            if proc.poll() is not None: break
        proc.wait(timeout=2)
        assert proc.returncode == 0 and sent == len(lines), output.decode(errors="replace")
        return output.decode(errors="replace")
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()
        os.close(master)


def exercise(binaries, evidence):
    with tempfile.TemporaryDirectory(prefix="nimagent-external-harness-") as work, \
            ThreadingHTTPServer(("127.0.0.1", 0), Observer) as server:
        server.requests = []
        root = Path(work)
        (root / "workspace").mkdir()
        (root / "documents").mkdir()
        code = root / "workspace" / "dispatch.nim"
        doc = root / "documents" / "dispatch.txt"
        code.write_text('proc dispatch*(): string = "alpha"\n')
        doc.write_text("Dispatch value: alpha.\n")
        original = (code.read_bytes(), doc.read_bytes())
        env = {k: v for k, v in os.environ.items()
               if not k.endswith("API_KEY") and not k.startswith("NIMAGENT_COSTS_")}
        env.update(OLLAMA_HOST=f"http://127.0.0.1:{server.server_port}",
                   LMSTUDIO_HOST=f"http://127.0.0.1:{server.server_port}/v1", NO_PROXY="127.0.0.1", no_proxy="127.0.0.1")
        threading.Thread(target=server.serve_forever, daemon=True).start()

        def run(binary, *args, stdin=None):
            result = subprocess.run([str(binary), *args], input=stdin, env=env, cwd=root,
                                    text=True, capture_output=True, timeout=30)
            assert result.returncode == 0, (binary, args, result.stdout, result.stderr)
            return result.stdout + result.stderr

        try:
            for name in NAMES:
                binary = binaries / ("harness_" + name)
                before = len(server.requests)
                assert "--prompt" in run(binary, "--help")
                assert len(server.requests) == before
                task = "Externally supplied task: inspect dispatch " + name
                assert "EXTERNAL-ANSWER" in run(binary, "--prompt", task)
                calls = server.requests[before:]
                assert calls and all(path == "/api/chat" for path, _ in calls)
                assert any(m["role"] == "user" and task in m["content"]
                           for _, request in calls for m in request["messages"])
                tools = {t["function"]["name"] for _, req in calls for t in req.get("tools", [])}
                context = "\n".join(m["content"] for _, req in calls for m in req["messages"]
                                    if isinstance(m.get("content"), str))
                if name in ("code_review", "code_reactive", "code_progressive"):
                    assert "scopeReadFile" in tools and "workspaceWrite" not in tools
                    assert "dispatch.nim" in context
                if name == "document_meta":
                    assert "read_context_fragment" in tools and "workspaceWrite" not in tools
                    assert "dispatch.txt" in context
                evidence.append({"harness":name,"input":"argument","status":"passed",
                                 "provider_fixture_requests":len(calls),
                                 "help_without_inference":True,"task_delivered":True})
                print("PASS independent process", name)
            for args, path, model in [
                    (["--model=fixture-cli-model"], "/api/chat", "fixture-cli-model"),
                    (["--provider=lmstudio", "--model=fixture-cli-provider"], "/v1/chat/completions", "fixture-cli-provider")]:
                before = len(server.requests)
                assert "EXTERNAL-ANSWER" in run(binaries / "harness_basic", *args, "--prompt", "External selection probe")
                calls = server.requests[before:]
                assert calls and all(p == path and request["model"] == model for p, request in calls)
                evidence.append({"harness":"basic","input":"argument_selection","status":"passed",
                                 "provider_fixture_requests":len(calls),"model_and_route_verified":True})
                print("PASS argument selection", path, model)
            before = len(server.requests)
            text = tui_session(binaries / "harness_terminal", ["--interactive"], ["/quit"], root, env)
            assert "EXTERNAL-ANSWER" not in text and len(server.requests) == before
            evidence.append({"harness":"terminal","input":"interactive_quit","status":"passed",
                             "provider_fixture_requests":0})
            # Deliberately pass no program arguments. Wait for the prompt, then
            # enter the external task in a real pseudo-terminal.
            task = "TUI-only external task, not built into the agent"
            text = tui_session(binaries / "harness_tui_only", [],
                               ["/provider lmstudio fixture-tui-provider",
                                "/model fixture-tui-model", task,"/quit"], root, env)
            assert "Active: lmstudio:fixture-tui-provider" in text, text
            assert "Active: lmstudio:fixture-tui-model" in text, text
            assert "Configuration refused" not in text, text
            assert "EXTERNAL-ANSWER" in text, text
            calls = server.requests[before:]
            assert calls and any(m["role"] == "user" and task in m["content"]
                                 for _, request in calls for m in request["messages"])
            assert all(p == "/v1/chat/completions" and request["model"] == "fixture-tui-model"
                       for p, request in calls)
            assert (code.read_bytes(), doc.read_bytes()) == original
            evidence.append({"harness":"tui_only","input":"pty_without_arguments","status":"passed",
                             "provider_fixture_requests":len(calls),"task_delivered":True,
                             "source_unchanged":True,"model_and_route_verified":True})
            print("PASS real TUI-only process, terminal-entered task and quit; source fixtures unchanged")
            binary = binaries / "harness_structured"
            for task, rc, status, expected in [
                    ("External object valid", 0, "fosNormalized", '{"answer":"EXTERNAL-ANSWER"}'),
                    ("External object invalid", 65, "fosRefused", ""),
                    ("External object partial", 2, None, '{"answer":"EXTERNAL-ANSWER"}')]:
                before = len(server.requests)
                reply = subprocess.run([str(binary), "--prompt", task],
                    env=env, cwd=root, text=True, capture_output=True, timeout=30)
                assert reply.returncode == rc, (reply.returncode, reply.stdout, reply.stderr)
                assert reply.stdout.strip() == expected, (reply.stdout, reply.stderr)
                if status is not None:
                    assert status in reply.stderr, reply.stderr
                else:
                    assert "Final object:" not in reply.stderr, reply.stderr
                calls = server.requests[before:]
                assert len(calls) == 1
                evidence.append({"harness":"structured","input":"argument","status":"passed",
                                 "case":task,"provider_fixture_requests":len(calls),"exit":rc})
                print("PASS structured CLI", task)
            before = len(server.requests)
            text = tui_session(binaries / "harness_structured_tui_only", [],
                    ["/provider lmstudio fixture-object-model", "External object valid",
                     "External object invalid", "/quit"], root, env)
            assert 'NimAgent: {"answer":"EXTERNAL-ANSWER"}' in text or ': {"answer":"EXTERNAL-ANSWER"}' in text, text
            assert "Final object: fosNormalized" in text, text
            assert "Final object refused:" in text, text
            assert "[provisional]" in text, text
            calls = server.requests[before:]
            assert len(calls) == 2 and all(path == "/v1/chat/completions" for path, _ in calls)
            evidence.append({"harness":"structured_tui_only","input":"pty_without_arguments",
                             "status":"passed","provider_fixture_requests":len(calls),
                             "normalized_and_refused":True,"provisional_marked":True})
            print("PASS structured TUI: normalized and refused answers with raw provisional chunks")

        finally:
            server.shutdown()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binaries", type=Path)
    parser.add_argument("--compile", action="store_true", help="Compile each standalone harness with Nim")
    options = parser.parse_args()
    binaries = options.binaries.resolve()
    evidence = []
    status = "failed"
    try:
        if options.compile:
            repo = Path(__file__).resolve().parents[1]
            binaries.mkdir(parents=True, exist_ok=True)
            for name in (*NAMES, "tui_only", *STRUCTURED):
                subprocess.run(["nim", "c", "-d:ssl", "-d:withCli", "--path:src",
                    f"-o:{binaries / ('harness_' + name)}", f"examples/harnesses/{name}.nim"],
                    cwd=repo, check=True, timeout=300)
        exercise(binaries, evidence)
        status = "passed"
    finally:
        # General Omnitest proof-depth contract: only this fixture's typed
        # observations, never raw request bodies/env/TTY buffers.
        target = os.environ.get("OMNITEST_PROOF_DIR")
        depth = os.environ.get("OMNITEST_PROOF_DEPTH", "1")
        if target and depth in ("2","3"):
            root = Path(target)
            (root/"2"/"harness-summary.json").write_text(json.dumps({
                "status":status,"real_model_requests":0,"checks_observed":len(evidence),
                "checks_expected":EXPECTED_CHECKS},indent=2)+"\n")
            if depth == "3":
                (root/"3"/"harness-observations.json").write_text(
                    json.dumps(evidence,indent=2)+"\n")

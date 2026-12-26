"""Installed public API, two real HTTP protocols, durable ceilings and an actual PTY CLI.
No credentials or inference on a remote service. Run with Nim 2.4.0 on PATH.
"""
import argparse
import http.server
import json
import os
from pathlib import Path
import pty
import select
import shutil
import subprocess
import tempfile
import threading
import time
from sdk_acceptance import Fixture, OBSERVED, run

from local_nimble import local_nimble

ROOT = Path(__file__).resolve().parents[1]
WIRE = []


class ProtocolFixture(Fixture):
    def respond_json(self, body, status=200):
        body = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        # Keep the established fixture for OpenAI tool requests.
        length = int(self.headers["Content-Length"])
        payload = self.rfile.read(length)
        import io
        self.rfile = io.BytesIO(payload)
        request = json.loads(payload)
        WIRE.append({"path": self.path, "body": request})
        if self.path == "/oai/chat/completions":
            assert self.headers["Authorization"] == "Bearer fixture-allmodels"
            assert request["provider"] == {"only": ["fixture-upstream"], "allow_fallbacks": False,
                                           "sort": "price", "max_price": {"prompt": 1.0, "completion": 3.0},
                                           "zdr": True}, request
            if request["model"] == "unavailable":
                self.respond_json({"error": {"message": "no_matching_provider"}}, 404)
                return
            served = "wrong" if request["model"] == "wrong-route" else "fixture-upstream"
            usage = {"prompt_tokens": 10, "completion_tokens": 2, "total_tokens": 12}
            if request.get("stream"):
                assert request["stream_options"]["include_usage"] is True
                frames = [{"provider": served, "choices": [{"delta": {"content": "4"}}]},
                          {"choices": [{"delta": {"content": "2"}, "finish_reason": "stop"}]},
                          {"choices": [], "usage": usage}]
                body = ("".join("data: " + json.dumps(frame) + "\n\n" for frame in frames)
                        + "data: [DONE]\n\n").encode()
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            else:
                self.respond_json({"provider": served, "choices": [{"message": {
                    "role": "assistant", "content": "42"}, "finish_reason": "stop"}], "usage": usage})
            return
        if self.path == "/v1/chat/completions":
            model = request.get("model")
            if model == "failure":
                self.respond_json({"error": {"message": "fixture unavailable"}}, 503)
                return
            if model == "timeout":
                time.sleep(.2)
                try: self.respond_completion(request, {"role": "assistant", "content": "late"}, "stop")
                except (BrokenPipeError, ConnectionResetError): pass
                return
            if model == "partial":
                self.respond_completion(request, {"role": "assistant", "content": "partial"}, "length")
                return
            if model in ["tool-error", "bad-args"]:
                results = [m for m in request["messages"] if m["role"] == "tool"]
                if results:
                    assert "Error" in results[-1]["content"] or "error" in results[-1]["content"], results
                    OBSERVED.append(model + ":" + results[-1]["content"])
                    message = {"role": "assistant", "content": "tool outcome acknowledged"}
                    finish = "stop"
                else:
                    arguments = {"a": "wrong" if model == "bad-args" else 20, "b": 22}
                    message = {"role": "assistant", "content": None, "tool_calls": [{"id": "error-tool", "type": "function", "function": {"name": "add", "arguments": json.dumps(arguments)}}]}
                    finish = "tool_calls"
                self.respond_completion(request, message, finish)
                return
            if not request.get("tools"):
                self.respond_completion(request, {"role": "assistant", "content": "done"}, "stop")
            elif request.get("stream"):
                # Ollama's streaming adapter uses this OpenAI-compatible route.
                # Select a tool for the current turn, not from stale tool messages.
                messages = request["messages"]
                user_index = max((i for i, msg in enumerate(messages)
                                  if msg["role"] == "user"), default=-1)
                prior = [msg for msg in messages[:user_index] if msg["role"] == "tool"]
                results = [msg for msg in messages[user_index + 1:] if msg["role"] == "tool"]
                names = [tool["function"]["name"] for tool in request["tools"]]
                if results:
                    result = results[-1]
                    content = result["content"]
                    assert content == "42" or "Denied by user confirmation" in content, content
                    OBSERVED.append(content)
                    message = {"role": "assistant", "content": "42" if content == "42" else "denied"}
                    finish = "stop"
                else:
                    # In the transition scenario, the second turn exercises the async tool.
                    name = "addLater" if prior and model == "fixture" and "addLater" in names else "add"
                    assert name in names, names
                    if name == "addLater":
                        assert any(msg["content"] == "42" for msg in prior), prior
                    message = {"role": "assistant", "content": None, "tool_calls": [{
                        "id": "fixture_" + name, "type": "function",
                        "function": {"name": name, "arguments": '{"a":20,"b":22}'}}]}
                    finish = "tool_calls"
                self.respond_completion(request, message, finish,
                                        {"prompt_tokens": 10, "completion_tokens": 2,
                                         "total_tokens": 12})
            else:
                super().do_POST()
            return
        assert self.path == "/api/chat", self.path
        messages = request["messages"]
        # A retained OpenAI result must survive conversion to native Ollama messages.
        tool_names = [t["function"]["name"] for t in request["tools"]]
        tool_name = "addLater" if "addLater" in tool_names else "add"
        if tool_name == "addLater":
            assert any(m["role"] == "tool" and m["content"] == "42" for m in messages), messages
        if messages[-1]["role"] == "tool":
            assert messages[-1]["content"] == "42", messages[-1]
            OBSERVED.append("ollama:" + tool_name + "=42")
            message = {"role": "assistant", "content": "42"}
        else:
            message = {"role": "assistant", "content": "", "tool_calls": [{"function": {
                "name": tool_name, "arguments": {"a": 20, "b": 22}}}]}
        self.respond_json({"message": message, "done": True, "done_reason": "stop",
                           "prompt_eval_count": 10, "eval_count": 2})


def terminal_session(binary, mode, lines, cwd, env):
    master, slave = pty.openpty()
    proc = subprocess.Popen([str(binary), mode], cwd=cwd, env=env,
                            stdin=slave, stdout=slave, stderr=slave, close_fds=True)
    os.close(slave)
    output = b""
    sent = 0
    prompts = 0
    deadline = time.monotonic() + 25
    try:
        while time.monotonic() < deadline:
            if select.select([master], [], [], .1)[0]:
                try:
                    chunk = os.read(master, 65536)
                except OSError:
                    break
                if not chunk:
                    break
                output += chunk
                count = output.count(b"User: ")
                if count > prompts and sent < len(lines):
                    prompts = count
                    os.write(master, (lines[sent] + "\n").encode())
                    sent += 1
            if proc.poll() is not None:
                break
        proc.wait(timeout=2)
        assert proc.returncode == 0 and sent == len(lines), output.decode(errors="replace")
        return output.decode()
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()
        os.close(master)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", help="Also reproduce old budget defects from this Git revision")
    parser.add_argument("--report", type=Path, default=ROOT / "build/convergence-evidence.json")
    args = parser.parse_args()
    env = os.environ.copy()
    for key in list(env):
        if key.endswith("API_KEY") or key.startswith("NIMAGENT_COSTS_"):
            env.pop(key)
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), ProtocolFixture)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    env["NIMAGENT_FIXTURE_URL"] = f"http://127.0.0.1:{server.server_port}/v1"
    env["OLLAMA_HOST"] = f"http://127.0.0.1:{server.server_port}"
    evidence = {"profiles": [], "baseline": None, "remote_inference_posts": 0}
    try:
        with tempfile.TemporaryDirectory(prefix="nimagent-convergence-") as folder:
            folder = Path(folder)
            consumer = folder / "consumer"
            shutil.copytree(ROOT / "tests/consumers/sdk_convergence", consumer)
            shutil.copy2(ROOT / "tests/test_sdk_convergence.nim", consumer / "local.nim")
            assert not consumer.is_relative_to(ROOT) and not (consumer / "config.nims").exists()

            def install(source, name):
                packages = folder / name
                run([*local_nimble(packages), "-y", "install"], source, env)
                assert len(list((packages / "pkgs2").glob("nimagent-*/nimagent.nim"))) == 1
                return packages

            def compile_source(source, name, packages, flags=()):
                binary = consumer / name
                run(["nim", "c", "--hints:off", f"--nimblePath:{packages / 'pkgs2'}",
                     f"--nimcache:{consumer / ('cache-' + name)}", *flags, f"-o:{binary}", source], consumer, env)
                return binary

            if args.baseline:
                source = folder / "baseline-source"
                source.mkdir()
                archive = folder / "baseline.tar"
                run(["git", "archive", "--format=tar", "-o", str(archive), args.baseline], ROOT, env)
                import tarfile
                with tarfile.open(archive) as tar:
                    tar.extractall(source, filter="data")
                packages = install(source, "baseline-packages")
                binary = compile_source("budget.nim", "baseline-budget", packages)
                isolation = run([str(binary), "isolation"], consumer, env)
                state = consumer / "baseline-state"
                first = run([str(binary), "resume", str(state)], consumer, env)
                second = run([str(binary), "resume", str(state)], consumer, env)
                assert "A=rsCompleted" in isolation and "B=rsSuspended" in isolation, isolation
                assert "resume=rsCompleted" in first and "resume=rsCompleted" in second, (first, second)
                evidence["baseline"] = {"sha": args.baseline, "shared_provider": isolation,
                                         "process1": first, "process2": second}
                print("REPRODUCED baseline: second agent contaminated; new process resets POST ceiling", flush=True)
            packages = install(ROOT, "packages")
            binary = compile_source("allmodels.nim", "allmodels", packages, ["-d:nimagentProfile=openai"])
            before = len(WIRE)
            output = run([str(binary)], consumer, env)
            assert "ALLMODELS routing, streaming, refusal and receipt verified" in output, output
            routes = WIRE[before:]
            assert len(routes) == 4 and all(x["path"] == "/oai/chat/completions" for x in routes), routes
            assert [x["body"]["model"] for x in routes] == ["fixture", "fixture", "unavailable", "wrong-route"]
            evidence["allmodels"] = "installed consumer; real JSON/SSE; fail-closed routing; no remote calls"
            guide = (ROOT / "docs/getting_started.md").read_text()
            import re
            def guide_program(marker):
                match = re.search(r"<!-- " + marker + r" -->\s*```nim\n(.*?)\n```", guide, re.S)
                if match: return match.group(1)
                assert marker == "sdk-cli-program"
                return (consumer / "cli_agent.nim").read_text()
            (consumer / "default.nim").write_text(guide_program("sdk-consumer-program"))
            (consumer / "cli_agent.nim").write_text(guide_program("sdk-cli-program"))
            for name, flags in [("default", []), ("ollama", ["-d:nimagentProfile=ollama"])]:
                binary = compile_source("default.nim", name, packages, flags)
                output = run([str(binary)], consumer, env)
                assert "Tool result: 42" in output, output
            binary = compile_source("cli_agent.nim", "documented-cli", packages, ["-d:nimagentProfile=cli"])
            before_cli = len(WIRE)
            transcript = terminal_session(binary, "-i", ["/model", "/model qwen2.5-coder:3b",
                                                        "first", "/quit"], consumer, env)
            assert "Model choices:" in transcript, transcript
            assert "Configuration refused:" not in transcript, transcript
            assert "Tool add: asCompleted" in transcript, transcript
            assert "Status: rsCompleted" in transcript, transcript
            cli_posts = WIRE[before_cli:]
            assert len(cli_posts) == 2, cli_posts
            assert all(p["body"]["model"] == "qwen2.5-coder:3b" for p in cli_posts), cli_posts
            assert all(p["path"] == "/v1/chat/completions" and p["body"].get("stream") is True
                       for p in cli_posts), cli_posts
            assert cli_posts[-1]["body"]["messages"][-1]["role"] == "tool", cli_posts
            assert cli_posts[-1]["body"]["messages"][-1]["content"] == "42", cli_posts
            evidence["documented_programs"] = "default / ollama / CLI compiled and executed"
            profiles = [("standard", []), ("minimal", ["-d:nimagentMinimal"]),
                        ("cli", ["-d:nimagentProfile=cli"]),
                        ("minimal-cli", ["-d:nimagentMinimal", "-d:withCli"]),
                        ("openai", ["-d:nimagentProfile=openai"])]
            for name, flags in profiles:
                binary = compile_source("main.nim", name, packages, flags)
                before = len(WIRE)
                output = run([str(binary), "scenario"], consumer, env)
                expected = "SINGLE provider tool=42" if name == "openai" else "await effects=1"
                assert expected in output, output
                if name != "openai":
                    state = consumer / (name + "-state")
                    run([str(binary), "seed", str(state)], consumer, env)
                    checkpoint_posts = len(WIRE)
                    resumed = run([str(binary), "resume", str(state)], consumer, env)
                    assert "RESUME suspended" in resumed and len(WIRE) == checkpoint_posts, resumed
                if name == "standard":
                    for seed, resume in [("locks-seed", "locks-resume"), ("model-locks-seed", "model-locks-resume")]:
                        state = consumer / seed
                        run([str(binary), seed, str(state)], consumer, env)
                        before_resume = len(WIRE)
                        output = run([str(binary), resume, str(state)], consumer, env)
                        assert "LOCK restored without POST" in output and len(WIRE) == before_resume, output
                    evidence["cross_process_locks"] = "provider and model locks restored; zero resume POST"
                if name in ["cli", "minimal-cli"]:
                    transcript = terminal_session(binary, "cli", ["/model", "/model openai:", "first",
                        "/model ollama:fixture", "second", "/model", "/quit"], consumer, env)
                    assert "Configuration refused: /model requires a model id" in transcript, transcript
                    assert "CLI active=Ollama:fixture effects=1" in transcript, transcript
                    for mode, lines in [
                        ("cli-lock-provider", ["/model next-model", "/model ollama:fixture", "first", "/quit"]),
                        ("cli-lock-model", ["/model other", "/model ollama:fixture", "first", "/quit"])]:
                        output = terminal_session(binary, mode, lines, consumer, env)
                        assert "Configuration refused:" in output and "CLI active=OpenAICompatible:" in output, output
                    evidence.setdefault("pty", []).append({"profile": name, "transcript": transcript})
                evidence["profiles"].append({"profile": name, "posts": len(WIRE) - before, "result": "PASS"})
                print("PASS", name, "public result, transition/resume where available; actual PTY where CLI", flush=True)
            binary = compile_source("persistence_failure.nim", "persistence-failure", packages)
            before_failure = len(WIRE)
            output = run([str(binary)], consumer, env)
            assert "PERSIST refused before wire" in output and len(WIRE) == before_failure, output
            evidence["persistence_failure"] = "zero POST after durable reservation write failure"
            binary = compile_source("diagnostics.nim", "diagnostics", packages)
            diagnostics = run([str(binary)], consumer, env)
            assert diagnostics.count("DIAGNOSTIC ") == 7, diagnostics
            evidence["diagnostics"] = diagnostics
            binary = compile_source("errors.nim", "errors", packages)
            outcomes = run([str(binary)], consumer, env)
            assert outcomes.count("OUTCOME ") == 16, outcomes
            evidence["outcomes"] = outcomes
            binary = compile_source("budget.nim", "budget", packages)
            explicit = run([str(binary), "explicit-options"], consumer, env)
            assert "EXPLICIT options retain session ceiling" in explicit, explicit
            output = run([str(binary), "isolation"], consumer, env)
            assert "A=rsCompleted" in output and "B=rsCompleted" in output, output
            state = consumer / "budget-state"
            first = run([str(binary), "resume", str(state)], consumer, env)
            posts = len(WIRE)
            second = run([str(binary), "resume", str(state)], consumer, env)
            assert "resume=rsSuspended" in second and len(WIRE) == posts, second
            evidence["post_fix_budget"] = {"shared_provider": output, "process1": first, "process2": second}
            binary = compile_source("local.nim", "local", packages)
            evidence["local_tests"] = run([str(binary)], consumer, env)
            assert "ollama:addLater=42" in OBSERVED and "42" in OBSERVED
            evidence["observed_tool_results"] = list(OBSERVED)
            evidence["fixture_posts"] = len(WIRE)
    finally:
        server.shutdown()
    args.report.parent.mkdir(exist_ok=True, parents=True)
    args.report.write_text(json.dumps(evidence, indent=2) + "\n")
    print("PASS installed convergence; no remote inference calls; evidence:", args.report)


if __name__ == "__main__":
    main()

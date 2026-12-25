"""Compile installed-package consumers outside the checkout; HTTP fixture + real PTYs.

Run with Nim >= 2.4.0 on PATH: python3 tests/sdk_acceptance.py
No remote model, API credential, or third-party Python dependency is needed.
"""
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

from local_nimble import local_nimble

ROOT = Path(__file__).resolve().parents[1]
OBSERVED = []


class Fixture(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def respond_completion(self, request, message, finish, usage=None):
        """Return the requested OpenAI wire format, with real fragmented SSE deltas."""
        if request.get("stream"):
            frames = []

            def frame(delta, reason=None):
                frames.append({"choices": [{"index": 0, "delta": delta,
                                            "finish_reason": reason}]})

            frame({"role": "assistant"})
            for index, tool in enumerate(message.get("tool_calls", [])):
                function = tool["function"]
                arguments = function["arguments"]
                split = max(1, len(arguments) // 2)
                frame({"tool_calls": [{"index": index, "id": tool["id"],
                                       "type": "function", "function": {
                                           "name": function["name"],
                                           "arguments": arguments[:split]}}]})
                frame({"tool_calls": [{"index": index, "function": {
                    "arguments": arguments[split:]}}]})
            content = message.get("content")
            if content:
                split = max(1, len(content) // 2)
                frame({"content": content[:split]})
                if content[split:]:
                    frame({"content": content[split:]})
            frame({}, finish)
            if usage is not None:
                frames.append({"choices": [], "usage": usage})
            body = ("".join("data: " + json.dumps(item) + "\n\n" for item in frames)
                    + "data: [DONE]\n\n").encode()
            mime = "text/event-stream"
        else:
            completion = {"choices": [{"message": message, "finish_reason": finish}]}
            if usage is not None:
                completion["usage"] = usage
            body = json.dumps(completion).encode()
            mime = "application/json"
        self.send_response(200)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        assert self.path == "/v1/chat/completions", self.path
        request = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        messages = request["messages"]
        results = [m for m in messages if m["role"] == "tool"]
        if results:
            content = results[-1]["content"]
            assert content == "42" or "Denied by user confirmation" in content, content
            OBSERVED.append(content)
            message = {"role": "assistant", "content": "42" if content == "42" else "denied"}
            finish = "stop"
        else:
            assert any(t["function"]["name"] == "add" for t in request["tools"])
            message = {"role": "assistant", "content": None, "tool_calls": [{
                "id": "fixture_add", "type": "function", "function": {
                    "name": "add", "arguments": '{"a":20,"b":22}'}}]}
            finish = "tool_calls"
        self.respond_completion(request, message, finish,
                                {"prompt_tokens": 10, "completion_tokens": 2,
                                 "total_tokens": 12})


def run(command, cwd, env):
    print("+", " ".join(map(str, command)), flush=True)
    result = subprocess.run(command, cwd=cwd, env=env, text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=180)
    if result.returncode:
        raise AssertionError(result.stdout)
    return result.stdout


def terminal_run(binary, args, answer, cwd, env):
    master, slave = pty.openpty()
    proc = subprocess.Popen([str(binary), *args], cwd=cwd, env=env,
                            stdin=slave, stdout=slave, stderr=slave, close_fds=True)
    os.close(slave)
    output = b""
    sent = False
    deadline = time.monotonic() + 15
    try:
        while time.monotonic() < deadline:
            if select.select([master], [], [], 0.1)[0]:
                try:
                    chunk = os.read(master, 65536)
                except OSError:
                    break
                if not chunk:
                    break
                output += chunk
                if b"Allow? [y/N]:" in output and not sent:
                    os.write(master, answer)
                    sent = True
            if proc.poll() is not None:
                # Continue draining the PTY until EOF/EIO.
                continue
        proc.wait(timeout=2)
        assert proc.returncode == 0, output.decode(errors="replace")
        assert sent, output.decode(errors="replace")
        return output.decode(errors="replace")
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()
        os.close(master)


def main():
    nim = shutil.which("nim")
    nimble = shutil.which("nimble")
    assert nim and nimble, "Nim >= 2.4.0 and Nimble must be on PATH"
    with tempfile.TemporaryDirectory(prefix="nimagent-sdk-") as tmp:
        tmp = Path(tmp)
        env = os.environ.copy()
        # No inherited secrets, paid endpoints or cost-telemetry configuration.
        for key in list(env):
            if key.endswith("API_KEY") or key.startswith("NIMAGENT_COSTS_"):
                env.pop(key)
        pkgdir = tmp / "packages"
        run([*local_nimble(pkgdir, nimble), "-y", "install"], ROOT, env)
        consumer = tmp / "consumer"
        shutil.copytree(ROOT / "tests/consumers/sdk_simple", consumer)
        assert not consumer.is_relative_to(ROOT)
        # Resolve only Nimble's installed package tree: no --path:src or project config.
        installed = list((pkgdir / "pkgs2").glob("nimagent-*/nimagent.nim"))
        assert len(installed) == 1, installed
        assert not installed[0].is_symlink()
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Fixture)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        env["NIMAGENT_FIXTURE_URL"] = f"http://127.0.0.1:{server.server_port}/v1"
        try:
            for profile, flags in [("standard", []), ("minimal", ["-d:nimagentMinimal"]),
                                   ("cli", ["-d:withCli"]),
                                   ("minimal-cli", ["-d:nimagentMinimal", "-d:nimagentCli"])]:
                binary = consumer / f"simple-{profile}"
                run([nim, "c", "--hints:off", f"--nimblePath:{pkgdir / 'pkgs2'}",
                     *flags, f"-o:{binary}", "main.nim"], consumer, env)
                output = run([str(binary)], consumer, env)
                assert "tool result: 42" in output, output
                run([nim, "c", "--hints:off", f"--nimblePath:{pkgdir / 'pkgs2'}",
                     *flags, f"-o:{consumer / ('legacy-' + profile)}", "legacy.nim"], consumer, env)
                print(f"PASS {profile}: installed consumer tool=42; historical caller compiles", flush=True)

            # Explicit terminal import must work without legacy CLI flags too.
            for profile, flags in [("standard", []), ("cli", ["-d:withCli"]),
                                   ("minimal-cli", ["-d:nimagentMinimal", "-d:nimagentCli"])]:
                binary = consumer / f"confirmation-{profile}"
                run([nim, "c", "--hints:off", f"--nimblePath:{pkgdir / 'pkgs2'}",
                     *flags, f"-o:{binary}", "confirmation.nim"], consumer, env)
                for mode in [[], ["sync"]]:
                    for answer, accepted in [(b"yes\n", True), (b"n\n", False),
                                             (b"\n", False), (b"\x04", False)]:
                        output = terminal_run(binary, mode, answer, consumer, env)
                        assert f"calls={int(accepted)}" in output, output
                        expected = "tool result: 42" if accepted else "Denied by user confirmation"
                        assert expected in output, output
                    print(f"PASS {profile} {mode or ['runCli']}: PTY yes/no/empty/EOF", flush=True)
                    # Keep the writer OPEN with NO input: a readLine would block forever.
                    proc = subprocess.Popen([str(binary), *mode], cwd=consumer, env=env,
                                            stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                            stderr=subprocess.STDOUT)
                    try:
                        proc.wait(timeout=10)
                        output = proc.stdout.read().decode()
                        assert proc.returncode == 0 and "calls=0" in output, output
                        assert "Denied by user confirmation" in output, output
                        assert "Allow?" not in output, output
                    finally:
                        if proc.poll() is None:
                            proc.kill()
                            proc.wait()
                        proc.stdin.close()
                        proc.stdout.close()
                    # Even piped 'yes' is never interpreted as terminal consent.
                    output = subprocess.run([str(binary), *mode], input="yes\n", text=True,
                                            cwd=consumer, env=env, capture_output=True,
                                            timeout=10, check=True).stdout
                    assert "calls=0" in output, output
                output = run([str(binary), "interactive"], consumer, env)
                assert "terminal required" in output, output
                print(f"PASS {profile}: open stdin pipe, piped yes and interactive without TTY", flush=True)
            assert "42" in OBSERVED
            assert any("Denied by user confirmation" in s for s in OBSERVED)
            print(f"PASS HTTP fixture observed {len(OBSERVED)} actual tool results; no paid calls")
        finally:
            server.shutdown()
            server.server_close()
            thread.join(timeout=5)


if __name__ == "__main__":
    main()

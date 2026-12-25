"""Installed-package tests of async metadata; uses lot 1's HTTP/PTY helpers.

Nim >= 2.4.0 and Python 3, POSIX. No model or paid service is contacted.
"""
import http.server
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import sys
import threading

sys.dont_write_bytecode = True
from local_nimble import local_nimble

from sdk_acceptance import ROOT, run, terminal_run

OBSERVED = []


class AsyncFixture(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_POST(self):
        assert self.path == "/v1/chat/completions"
        request = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        results = [m for m in request["messages"] if m["role"] == "tool"]
        if results:
            contents = [m["content"] for m in results]
            assert all(c == "42" or "Denied by user confirmation" in c for c in contents), contents
            OBSERVED.extend(contents)
            message = {"role": "assistant", "content": "results inspected"}
            finish = "stop"
        else:
            names = sorted(t["function"]["name"] for t in request["tools"])
            assert names in [["addLater"], ["addLater", "oldAdd", "pureAdd"]], names
            message = {"role": "assistant", "content": None, "tool_calls": [
                {"id": name, "type": "function", "function": {
                    "name": name, "arguments": '{"a":20,"b":22}'}} for name in names]}
            finish = "tool_calls"
        body = json.dumps({"choices": [{"message": message, "finish_reason": finish}],
                           "usage": {"prompt_tokens": 10, "completion_tokens": 2,
                                     "total_tokens": 12}}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


INVALID = {
    "false_future": "async = false contradicts",
    "false_pragma": "async = false contradicts",
    "future_only": "use a business return type T",
    "pragma_only": "use a business return type T",
    "nested_future": "does not accept Future[Future[T]]",
    "nested_future_alias": "does not accept nested Future results (including aliases); use the business return type T",
    "future_alias": "not an alias of Future[T]",
    "future_alias_false": "async = false contradicts an alias of Future[T]",
    "string_value": "async: static[bool]",
    "dynamic_value": "async: static[bool]",
}


def main():
    nim, nimble = shutil.which("nim"), shutil.which("nimble")
    assert nim and nimble
    with tempfile.TemporaryDirectory(prefix="nimagent-async-") as temp:
        temp = Path(temp)
        env = os.environ.copy()
        for key in list(env):
            if key.endswith("API_KEY") or key.startswith("NIMAGENT_COSTS_"):
                env.pop(key)
        packages = temp / "packages"
        run([*local_nimble(packages, nimble), "-y", "install"], ROOT, env)
        installed = list((packages / "pkgs2").glob("nimagent-*/nimagent.nim"))
        assert len(installed) == 1 and not installed[0].is_symlink()
        consumer = temp / "consumer"
        shutil.copytree(ROOT / "tests/consumers/sdk_async", consumer)
        shutil.copy2(ROOT / "tests/test_tool_async_meta.nim", consumer / "local.nim")
        assert not consumer.is_relative_to(ROOT)
        assert not (consumer / "config.nims").exists()
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), AsyncFixture)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        env["NIMAGENT_FIXTURE_URL"] = f"http://127.0.0.1:{server.server_port}/v1"

        def compile_source(source, profile, flags):
            binary = consumer / f"{Path(source).stem}-{profile}"
            run([nim, "c", "--hints:off", f"--nimblePath:{packages / 'pkgs2'}",
                 *flags, f"-o:{binary}", source], consumer, env)
            return binary

        try:
            profiles = [("standard", []), ("minimal", ["-d:nimagentMinimal"]),
                        ("cli", ["-d:withCli"]),
                        ("minimal-cli", ["-d:nimagentMinimal", "-d:nimagentCli"])]
            for profile, flags in profiles:
                compile_source("contract.nim", profile, flags)  # Exact product syntax; no model call.
                binary = compile_source("main.nim", profile, flags)
                output = run([str(binary)], consumer, env)
                assert output.count("tool result:") == 3 and "after await: 1" in output, output
                binary = compile_source("void_alias.nim", profile, flags)
                output = run([str(binary)], consumer, env)
                assert "void alias: payload empty, completed=1" in output, output
                print(f"PASS {profile}: void alias payload empty, effect exactly once after await", flush=True)
                binary = compile_source("local.nim", profile, flags)
                output = run([str(binary)], consumer, env)
                assert "tool:entered -> peer:progress -> tool:resumed" in output, output
                print(f"PASS {profile}: three historical/new tools=42; actual await order; 6 local tests", flush=True)
            binary = compile_source("void_alias.nim", "no-network", ["-d:nimagentNoNetwork", "-u:ssl"])
            output = run([str(binary)], consumer, env)
            assert "void alias: payload empty, completed=1" in output, output
            print("PASS no-network: void alias payload empty, effect exactly once after await", flush=True)
            binary = compile_source("local.nim", "no-network", ["-d:nimagentNoNetwork", "-u:ssl"])
            output = run([str(binary)], consumer, env)
            assert "tool:entered -> peer:progress -> tool:resumed" in output, output
            print("PASS no-network: actual await order; 6 local tests", flush=True)

            for profile, flags in profiles[2:]:
                binary = compile_source("confirmation.nim", profile, flags)
                for answer, accepted in [(b"yes\n", True), (b"n\n", False)]:
                    output = terminal_run(binary, [], answer, consumer, env)
                    assert f"calls={int(accepted)}" in output, output
                proc = subprocess.Popen([str(binary)], cwd=consumer, env=env,
                                        stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                        stderr=subprocess.STDOUT)
                try:
                    proc.wait(timeout=10)  # Writer stays open: any stdin read would hang.
                    output = proc.stdout.read().decode()
                    assert proc.returncode == 0 and "calls=0" in output, output
                    assert "Allow?" not in output and "Denied by user confirmation" in output, output
                finally:
                    if proc.poll() is None:
                        proc.kill()
                        proc.wait()
                    proc.stdin.close()
                    proc.stdout.close()
                print(f"PASS {profile}: async protected tool PTY yes/no and open pipe", flush=True)

            for name, expected in INVALID.items():
                source = f"invalid/{name}.nim"
                result = subprocess.run([nim, "c", "--hints:off",
                                         f"--nimblePath:{packages / 'pkgs2'}", source],
                                        cwd=consumer, env=env, text=True,
                                        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120)
                assert result.returncode != 0 and expected in result.stdout, result.stdout
                # The diagnostic must point into the user's file, not only library internals.
                assert f"{name}.nim(" in result.stdout, result.stdout
                print(f"PASS diagnostic {name}: {expected}", flush=True)
                print(result.stdout.strip(), flush=True)
            assert len(OBSERVED) == 18, OBSERVED  # 4*3 real results + 2*(yes/no/pipe)
            print("PASS fixture received 18 actual tool results; no paid calls", flush=True)
        finally:
            server.shutdown()
            server.server_close()
            thread.join(timeout=5)


if __name__ == "__main__":
    main()

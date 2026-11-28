"""Run a compiled nimcoder against an offline OpenAI-compatible conversation."""
import argparse
import json
import os
from pathlib import Path
import pty
import subprocess
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from sdk_convergence_acceptance import terminal_session


class Conversation(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        try:
            body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            name, args = self.server.next_reply(body)
            content = {"role": "assistant"}
            if args is None:
                content["content"] = name
            else:
                content["tool_calls"] = [{"type": "function", "id": f"call{len(self.server.posts)}",
                                          "function": {"name": name, "arguments": json.dumps(args)}}]
            reason = "stop" if args is None else "tool_calls"
            if body.get("stream"):
                delta = dict(content)
                if args is not None:
                    delta["tool_calls"][0]["index"] = 0
                chunks = [dict(choices=[dict(index=0, delta=delta, finish_reason=None)]),
                          dict(choices=[dict(index=0, delta={}, finish_reason=reason)])]
                data = ("".join("data: " + json.dumps(x) + "\n\n" for x in chunks) + "data: [DONE]\n\n").encode()
                mime = "text/event-stream"
            else:
                data = json.dumps({"choices": [{"message": content, "finish_reason": reason}]}).encode()
                mime = "application/json"
            self.send_response(200)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Content-Type", mime)
            self.end_headers()
            self.wfile.write(data)
        except Exception as error:
            self.server.errors.append(repr(error))
            self.send_error(400, "Unexpected request")


def run_fixture(binary, tmp):
    root = tmp / "repo"
    (root / "src").mkdir(parents=True)
    (root / "other").mkdir()
    path = "src/broken.c"
    bad = "int main(void) { return 42 }\n"
    good = "int main(void) { return 42; }\n"
    (root / path).write_text(bad)
    (root / "AGENTS.md").write_text("PROJECT_ROOT_GUIDANCE")
    guide = root / "src/AGENTS.md"
    guide.write_text("SCOPED_GUIDANCE_A")
    (root / "other/AGENTS.md").write_text("UNRELATED_GUIDANCE")
    sentinel = tmp / "outside"
    sentinel.write_bytes(b"unchanged")
    def git(*args):
        return subprocess.check_output(["git", *args], cwd=root, text=True)
    git("init", "-q")
    git("add", ".")
    git("-c", "user.name=Tester", "-c", "user.email=test@localhost", "commit", "-qm", "initial")
    compile_cmd = ["cc", "-fsyntax-only", path]
    assert subprocess.run(compile_cmd, cwd=root, capture_output=True).returncode != 0
    server = ThreadingHTTPServer(("127.0.0.1", 0), Conversation)
    server.errors, server.posts = [], []
    first_revision = ""
    def reply(body):
        nonlocal first_revision
        step = len(server.posts)
        server.posts.append(body)
        msgs = body["messages"]
        wire = json.dumps(msgs)
        assert "PROJECT_ROOT_GUIDANCE" in wire and "UNRELATED_GUIDANCE" not in wire
        def last():
            msg = next(m for m in reversed(msgs) if m["role"] == "tool")
            return json.loads(msg["content"])
        if step == 0:
            busy = subprocess.run([binary, "--resume=repair", "--history"], cwd=root, env=env,
                                  capture_output=True, text=True, timeout=5)
            assert busy.returncode == 1 and "Single-writer lock contention" in busy.stderr
            assert "SCOPED_GUIDANCE_A" not in wire
            return "workspaceList", {}
        if step == 1:
            assert path in [f["path"] for f in last()]
            return "workRead", {"path": path}
        if step == 2:
            assert last()["content"].strip() == bad.strip() and "SCOPED_GUIDANCE_A" in wire
            first_revision = last()["revision"]
            return "workShell", {"mode": "argv", "argv": compile_cmd}
        if step == 3:
            result = last()
            assert result["exitCode"] != 0 and "error:" in result["stderr"] and path in result["stderr"]
            assert result["status"] == "nonzero_exit" and result["artifactId"]
            return "workEdit", {"path": path, "expectedRevision": first_revision,
                                "oldText": "return 42 }", "newText": "return 42; }"}
        if step == 4:
            assert last()["applied"] and last()["previousRevision"] == first_revision
            return "workShell", {"mode": "argv", "argv": compile_cmd}
        if step == 5:
            assert last()["exitCode"] == 0 and last()["status"] == "ok"
            return "workChanges", {"path": path}
        if step == 6:
            assert last()["output"] == git("diff", "HEAD", "--", path)
            return "Verified syntax and diff for " + path, None
        if step == 7:
            assert "SCOPED_GUIDANCE_B" in wire and "SCOPED_GUIDANCE_A" not in wire
            assert "Verified syntax and diff" in wire and "workShell" not in [t["function"]["name"] for t in body["tools"]]
            return "workRead", {"path": path}
        if step == 8:
            assert last()["content"].strip() == good.strip() and last()["revision"] != first_revision
            return "Resumed verified file", None
        if step == 9:
            assert body["model"] == "fixture-two"
            return "Chosen model " + body["model"], None
        raise AssertionError("Extra POST")
    server.next_reply = reply
    thread = threading.Thread(target=server.serve_forever)
    thread.start()
    env = {**os.environ, "NIMCODER_ROOT": str(root), "NIMCODER_HOME": str(tmp/"state"),
           "NIMCODER_ENDPOINT": f"http://127.0.0.1:{server.server_port}/v1",
           "NIMCODER_PROVIDER": "openai", "NIMCODER_MODEL": "fixture", "NIMCODER_MODELS": "fixture", "OPENAI_API_KEY": "offline",
           "NIMCODER_POSTS": "9", "NIMCODER_SHELL": "confirm"}
    def invoke(*args, answers=b"", code=0):
        master, slave = pty.openpty()
        try:
            if answers:
                os.write(master, answers)
            proc = subprocess.run([binary, *args], env=env, cwd=root, stdin=slave, capture_output=True,
                                  text=True, timeout=60)
        finally:
            os.close(master)
            os.close(slave)
        assert proc.returncode == code and not server.errors, (proc.returncode, proc.stderr[-1800:], proc.stdout, server.errors)
        return proc
    try:
        a = invoke("--session=repair", "--stream", "--prompt", "Repair the compilation", answers=b"yes\nyes\n")
        assert a.stderr.count("Allow?") == 2 and "Verified syntax and diff" in a.stdout
        assert (root/path).read_text() == good
        subprocess.run(compile_cmd, cwd=root, check=True)
        assert git("diff", "--name-only") == path+"\n"
        guide.write_text("SCOPED_GUIDANCE_B")
        env["NIMCODER_SHELL"] = "off"
        b = invoke("--resume=repair", "--prompt", "Read the repaired file")
        assert "Resumed verified file" in b.stdout and sentinel.read_bytes() == b"unchanged"
        history = [json.loads(line) for line in invoke("--resume=repair", "--history").stdout.splitlines()]
        completed = [e for e in history if e["event"] == "jekRunCompleted"]
        assert len(completed) == 2 and completed[0]["runId"] != completed[1]["runId"]
        def tools(i):
            return [e["attributes"]["toolName"] for e in history
                    if e["event"] == "jekToolCompleted" and e["runId"] == completed[i]["runId"]]
        assert tools(0) == ["workspaceList", "workRead", "workShell", "workEdit", "workShell", "workChanges"]
        assert tools(1) == ["workRead"]
        over = invoke("--resume=repair", "--prompt", "One over budget", code=4)
        assert "provider_send_registry_exhausted" in (over.stderr+over.stdout).lower(), over
        assert len(server.posts) == 9
        assert "Unknown session" in invoke("--resume=missing", code=1).stderr
        assert not (tmp/"state/missing").exists()
        env["NIMCODER_ROOT"] = str(tmp)
        fixed = invoke("--session=locked", "--help")
        assert not (tmp/"state/locked").exists()
        env["NIMCODER_ROOT"] = str(root)
        assert "--model" not in fixed.stdout and "--provider" not in fixed.stdout
        assert "CLI configuration:" in invoke("--session=locked", "--model=other", "test", code=64).stderr
        env["NIMCODER_MODELS"] = "fixture,fixture-two"
        transcript = terminal_session(binary, "-i", ["/model unlisted", "/model fixture-two",
                                      "/config {\"security\":false}", "Identify model", "/quit"], root, env)
        assert transcript.count("Configuration refused:") == 2 and "Chosen model fixture-two" in transcript
        assert len(server.posts) == 10
        print("PASS: locked startup, finite interactive model selection, security override refused; 1 extra fixture POST.")
        print("PASS: streamed repair, two confirmations, failed/successful cc, exact Git diff, scoped context refresh,"
              " independent reopen, journal, nine reserved POSTs and pre-send exhaustion.")
    finally:
        server.shutdown()
        server.server_close()
        thread.join()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("binary", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="nimcoder-") as tmp:
        run_fixture(args.binary.resolve(), Path(tmp))

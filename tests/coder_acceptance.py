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
                call_id = "shared-read" if name == "workRead" else f"call{len(self.server.posts)}"
                content["tool_calls"] = [{"type": "function", "id": call_id,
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


def run_fixture(binary, tmp, researcher=None, legacy=None):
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
        if body["model"] == "desk":
            assert "PROJECT_ROOT_GUIDANCE" not in wire and "workEdit" not in str(body.get("tools", []))
            assert wire.index("REGIONAL_INDEX") < wire.index("GENERAL_INDEX") and "OTHER_INDEX" not in wire
            assert "Verify each citation" in msgs[0]["content"]
            assert "local/record" in wire and "source:" in wire
            assert ("catalog-v1" if step == 19 else "catalog-v2") in wire
            if step == 19:
                assert "catalogue-17" in wire
                return "Shelf blue", None
            assert "CONCISE_PREFERENCE" not in msgs[0]["content"] and "CONCISE_PREFERENCE" in wire
            assert step == 20 and "Shelf blue" in wire and "catalogue-17" in wire
            return "Shelf blue, retained", None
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
        create = {"path": "src/new.c", "content": "int result;\n"}
        move = {"path": "src/new.c", "destination": "archive/new.c"}
        target = root/create["path"]
        if step in (10, 11, 12):
            assert not target.exists()
            if step == 10:
                assert "SCOPED_GUIDANCE_B" not in wire
            else:
                assert "Review the refreshed project guidance" in msgs[-1]["content"]
                assert ("SCOPED_GUIDANCE_B" if step == 11 else "SCOPED_GUIDANCE_C") in wire
            if step == 11:
                guide.write_text("SCOPED_GUIDANCE_C")
            return "workCreate", create
        if step in (13, 14):
            assert target.read_text() == create["content"] and not (root/move["destination"]).exists()
            if step == 13:
                assert last()["applied"] and "ARCHIVE_GUIDANCE" not in wire
            else:
                assert "Review the refreshed project guidance" in msgs[-1]["content"]
                assert "SCOPED_GUIDANCE_C" in wire and "ARCHIVE_GUIDANCE" in wire
            import hashlib
            move["expectedRevision"] = hashlib.sha256(create["content"].encode()).hexdigest()
            return "workMove", move
        if step == 15:
            assert last()["applied"] and not target.exists()
            assert (root/move["destination"]).read_text() == create["content"]
            return "Scoped mutation verified", None
        if step == 16:
            return "workCreate", {"path":"ignored.txt", "content":"forbidden"}
        if step == 17:
            assert "Project file policy denies paCreate" in msgs[-1]["content"] and not (root/"ignored.txt").exists()
            return "workRead", {"path":".editorconfig"}
        if step == 18:
            assert last()["path"] == ".editorconfig" and last()["content"] == "host selection"
            return "Policy observed", None
        raise AssertionError("Extra POST")
    server.next_reply = reply
    thread = threading.Thread(target=server.serve_forever)
    thread.start()
    env = {**os.environ, "NIMCODER_ROOT": str(root), "NIMCODER_HOME": str(tmp/"state"),
           "NIMCODER_ENDPOINT": f"http://127.0.0.1:{server.server_port}/v1",
           "NIMCODER_PROVIDER": "openai", "NIMCODER_MODEL": "fixture", "NIMCODER_MODELS": "fixture", "OPENAI_API_KEY": "offline",
           "NIMCODER_POSTS": "9", "NIMCODER_SHELL": "confirm"}
    def invoke(*args, answers=b"", code=0, exe=binary):
        master, slave = pty.openpty()
        try:
            if answers:
                os.write(master, answers)
            proc = subprocess.run([exe, *args], env=env, cwd=root, stdin=slave, capture_output=True,
                                  text=True, timeout=60)
        finally:
            os.close(master)
            os.close(slave)
        assert proc.returncode == code and not server.errors, (proc.returncode, proc.stderr[-1800:], proc.stdout, server.errors)
        return proc
    try:
        a = invoke("--session=repair", "--stream", "--prompt", "Repair the compilation", answers=b"yes\nyes\n", exe=legacy or binary)
        assert a.stderr.count("Allow?") == 2 and "Verified syntax and diff" in a.stdout
        assert (root/path).read_text() == good
        subprocess.run(compile_cmd, cwd=root, check=True)
        assert git("diff", "--name-only") == path+"\n"
        guide.write_text("SCOPED_GUIDANCE_B")
        env["NIMCODER_SHELL"] = "off"
        b = invoke("--resume=repair", "--prompt", "Read the repaired file", exe=legacy or binary)
        assert "Resumed verified file" in b.stdout and sentinel.read_bytes() == b"unchanged"
        history = [json.loads(line) for line in invoke("--resume=repair", "--history").stdout.splitlines()]
        completed = [e for e in history if e["event"] == "jekRunCompleted"]
        assert len(completed) == 2 and completed[0]["runId"] != completed[1]["runId"]
        def tools(i):
            return [e["attributes"]["toolName"] for e in history
                    if e["event"] == "jekToolCompleted" and e["runId"] == completed[i]["runId"]]
        assert tools(0) == ["workspaceList", "workRead", "workShell", "workEdit", "workShell", "workChanges"]
        assert tools(1) == ["workRead"]
        reads = [e for e in history if e["event"] == "jekToolCompleted" and e["attributes"]["toolName"] == "workRead"]
        assert [e["attributes"]["toolCallId"] for e in reads] == ["shared-read"] * 2
        if legacy:
            assert len({e["actionId"] for e in reads}) == 2
            assert all(e["correlation"] == "unresolved" and "result" not in e for e in reads)
            assert len(server.posts) == 9 and "provider_send_registry_exhausted" in invoke(
                "--resume=repair","--prompt","One over budget",code=4).stderr
            print("PASS: old binary wrote both turns; new SDK reports ambiguous legacy IDs and preserves the exhausted ledger.")
            return
        assert len({e["actionId"] for e in reads}) == len({e["messageId"] for e in reads}) == 2
        assert all(e["sessionId"] == "repair" and e["correlation"] == "matched" for e in reads)
        assert [json.loads(e["result"])["content"] for e in reads] == [bad, good]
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
        (root/"archive").mkdir()
        (root/"archive/AGENTS.md").write_text("ARCHIVE_GUIDANCE")
        scoped = invoke("--session=guidance", "--prompt", "Create and move", answers=b"yes\nyes\n")
        assert "Scoped mutation verified" in scoped.stdout and scoped.stderr.count("Allow?") == 2
        assert len(server.posts) == 16
        print("PASS: reused call ID in two durable runs; unseen and changed guidance defers create and move before confirmation.")
        print("PASS: locked startup, finite interactive model selection, security override refused; 1 extra fixture POST.")
        print("PASS: streamed repair, two confirmations, failed/successful cc, exact Git diff, scoped context refresh,"
              " independent reopen, journal, nine reserved POSTs and pre-send exhaustion.")
        (root/".gitignore").write_text("ignored.txt\n")
        (root/".editorconfig").write_text("host selection")
        access = invoke("--session=files", "--prompt", "Check workspace policy")
        assert "Policy observed" in access.stdout and "Allow?" not in access.stderr
        assert not (root/"ignored.txt").exists()
        if researcher:
            directory = tmp/"research-state"
            corpus = tmp/"corpus"
            env.update(RESEARCH_ENDPOINT=env["NIMCODER_ENDPOINT"], RESEARCH_SESSIONS=str(directory),
                       RESEARCH_CORPUS=str(corpus))
            def research(*args, code=0):
                p = subprocess.run([researcher, *args], cwd=tmp, env=env, text=True, capture_output=True, timeout=15)
                assert p.returncode == code and not server.errors, (p, server.errors)
                return p
            env["RESEARCH_EMBEDDED_ONLY"] = "1"
            minimal_help = research("--help").stdout
            assert "researcher" in minimal_help and "--help" in minimal_help
            for command in ("--session", "--resume", "--history", "--prompt", "-i,", "--stream"):
                assert command not in minimal_help
            research("catalogue-17", code=64)
            assert not directory.exists() and len(server.posts) == 19
            del env["RESEARCH_EMBEDDED_ONLY"]
            help_text = research("--resume=absent", "--help").stdout
            assert "researcher" in help_text and "--history" in help_text
            assert "-i," not in help_text and "--provider" not in help_text and "--model" not in help_text
            assert not directory.exists() and len(server.posts) == 19
            research("-i", code=64)
            assert not directory.exists()
            (corpus/"local").mkdir(parents=True)
            (corpus/"other").mkdir()
            (corpus/"CATALOG.md").write_text("GENERAL_INDEX")
            (corpus/"local/CATALOG.md").write_text("REGIONAL_INDEX")
            (corpus/"other/CATALOG.md").write_text("OTHER_INDEX")
            subprocess.run(["git", "init", "-q"], cwd=corpus, check=True)
            (corpus/"local/record").write_text("catalog-v1")
            assert research("--session=catalog", "--role=review", "catalogue-17").stdout.strip() == "Shelf blue"
            env["RESEARCH_TERMINAL"] = "1"
            terminal = terminal_session(researcher,"--resume=catalog",
                ["/role show", "/role select unknown", "/role edit instructions",
                 "/role edit style\nCONCISE_PREFERENCE", "/quit"],tmp,env)
            assert terminal.count("Configuration refused:") == 2 and "New preference:" in terminal
            assert len(server.posts) == 20
            del env["RESEARCH_TERMINAL"]
            (corpus/"local/record").write_text("catalog-v2")
            assert research("--resume=catalog", "recall").stdout.strip() == "Shelf blue, retained"
            transcript = [json.loads(line) for line in research("--resume=catalog","--history").stdout.splitlines()]
            assert {e["sessionId"] for e in transcript} == {"catalog"}
            assert len({e["runId"] for e in transcript if e["event"] == "jekRunCompleted"}) == 2
            decisions = [e["attributes"] for e in transcript if e["event"] == "jekContextBuilt"]
            assert len(decisions) == 2 and all(d["roleId"] == "review" for d in decisions)
            assert len({d["roleRevision"] for d in decisions}) == 2
            assert all("CONCISE_PREFERENCE" not in json.dumps(d) for d in decisions)
            assert len(server.posts) == 21
            print("PASS: independent researcher executable, no interactive or model control, side-effect-free help, durable dialogue and SDK history.")
    finally:
        server.shutdown()
        server.server_close()
        thread.join()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("binary", type=Path)
    parser.add_argument("--researcher", type=Path)
    parser.add_argument("--legacy", type=Path, help="Create the session using the previously qualified binary")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="nimcoder-") as tmp:
        run_fixture(args.binary.resolve(), Path(tmp), args.researcher.resolve() if args.researcher else None, args.legacy.resolve() if args.legacy else None)

"""Exercise a compiled Expedition through its PTY and a loopback Ollama fixture."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import threading

from harness_binary_acceptance import tui_session


class Ollama(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        self.server.calls.append((self.path, body))
        reply = self.server.script.pop(0) if self.server.script else "Unexpected call"
        if callable(reply):
            try:
                reply = reply(body)
            except Exception as error:
                self.server.errors.append((str(error), body["messages"][-1]))
                reply = "Fixture failed"
        msg = {"role": "assistant", "content": ""}
        if isinstance(reply, str):
            msg["content"] = reply
        else:
            name, args = reply
            msg["tool_calls"] = [{"id": f"call_{len(self.server.calls)}", "type": "function",
                                  "function": {"name": name, "arguments": args}}]
        data = json.dumps({"model": body["model"], "message": msg, "done": True,
                           "done_reason": "stop", "eval_count": 8, "prompt_eval_count": 55}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def tools(request):
    return {t["function"]["name"] for t in request.get("tools", [])}


def observed(request):
    return next(m["content"] for m in reversed(request["messages"]) if m["role"] == "tool")


def read_hit(request):
    hit = json.loads(observed(request))["hits"][0]
    return "read_context_fragment", {key: hit[key] for key in ("fragmentId", "revision", "startLine")}


def live_palette(binary, args, work, env):
    """Use a real PTY to check redraws, filtering, cancellation and terminal recovery."""
    import fcntl
    import pty
    import select
    import struct
    import termios
    import time
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 26, 90, 0, 0))
    before = termios.tcgetattr(slave)
    env = dict(env, TERM="xterm-256color", NIMAGENT_THEME="indigo")
    env.pop("NO_COLOR", None)
    proc = subprocess.Popen([binary, *args, "--session", "arrow"], env=env, cwd=work,
                            stdin=slave, stdout=slave, stderr=slave)
    captured = bytearray()

    def expect(word):
        limit = time.monotonic() + 10
        start = len(captured)
        while word.encode() not in captured[start:]:
            if time.monotonic() >= limit or proc.poll() is not None:
                raise AssertionError((word, captured[-900:]))
            if select.select([master], [], [], .25)[0]:
                captured.extend(os.read(master, 16384))

    try:
        expect("> ")
        assert b"Indigo" in captured
        os.write(master, b"/palette\r")
        expect("Filtrer")
        os.write(master, b"\x1b[B")
        expect("Valeur actuelle   48")
        os.write(master, b"theme")
        expect("Valeur actuelle   indigo")
        os.write(master, b"\r")
        expect("Valeur (")
        os.write(master, b"1\r")
        expect("Filtrer")
        assert "Thème · dune".encode() in captured
        os.write(master, b"\x1b")
        expect("> ")
        os.write(master, b"/quit\r")
        assert proc.wait(timeout=10) == 0
        assert termios.tcgetattr(slave) == before
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()
        os.close(master)
        os.close(slave)


def exercise(binary):
    with tempfile.TemporaryDirectory(prefix="expedition-") as work, \
            ThreadingHTTPServer(("127.0.0.1", 0), Ollama) as server:
        server.script, server.calls, server.errors = [], [], []
        threading.Thread(target=server.serve_forever, daemon=True).start()
        root = Path(work)
        env = dict(os.environ, HOME=work, XDG_CONFIG_HOME=work,
                   OLLAMA_HOST=f"http://127.0.0.1:{server.server_port}")
        args = ["--tui", "--home", work, "--model", "fixture"]
        for invalid in [["--session", "../escape"], ["--edit", "../outside"],
                        ["--nim-check", "app.nim"], ["--typo"]]:
            p = subprocess.run([binary, *args, *invalid], cwd=root, env=env,
                               input="", text=True, capture_output=True, timeout=10)
            assert p.returncode != 0 and "Expedition:" in p.stderr, p
        assert not (root / "state").exists()
        project, docs = root / "project", root / "documents"
        project.mkdir()
        docs.mkdir()
        code = project / "app.nim"
        before = b"proc backlog(): int = 3\necho backlog()\n"
        code.write_bytes(before)
        protected = project / "other.nim"
        protected.write_bytes(before)
        (docs / "minutes.txt").write_text("Orchard approval was signed on 16 April.\n")
        for command in [["init", "-q"], ["add", "app.nim", "other.nim"],
                        ["-c", "user.name=Test", "-c", "user.email=t@example.org",
                         "commit", "-qm", "base"]]:
            subprocess.run(["git", *command], cwd=project, env=env, check=True)

        def session(lines, replies=(), flags=()):
            server.script = list(replies)
            server.calls.clear()
            out = tui_session(binary, args + list(flags), lines + ["/quit"], root, env)
            calls = [r for _, r in server.calls]
            assert not server.errors, server.errors
            assert not server.script and len(calls) == len(replies), (server.script, out)
            assert all(path == "/api/chat" and r["model"] == "fixture" and
                       r["options"]["num_ctx"] == 32768 for path, r in server.calls)
            return out, calls

        live_palette(binary, args, work, env)
        assert not server.calls
        print("PASS arrow keys, live filter, Escape and terminal restoration")
        out, _ = session(["/theme indigo", "/theme invalide", "/palette theme\n1\n3\n0",
                          "/theme", "/palette absent\nlevel\n1\n2\n0", "/settings"],
                         flags=["--session", "appearance"])
        for expected in ["Thème · indigo", "Thème inconnu", "Thème · papier",
                         "Aucun réglage", "Réglages · detailed"]:
            assert expected in out, out
        assert "\x1b" not in out
        print("PASS theme switching, filtered settings and plain terminal without inference")

        out, _ = session(["/level expert", "/mission Check orchard approval and backlog",
                          "/progress", "/goal list"])
        assert "codeReview" in out and "sourceReview" in out and "workEdit" not in out, out
        goal = re.search(r'"id":"(goal[^"]+)"', out).group(1)
        out, calls = session(["/progress", "/advance", "/activity"], [
            "1. Read the file. 2. Compare with the record.",
            ("sourceReview", {"requestId": "doc1", "question": "Find orchard approval and read its date."}),
            ("searchDocuments", {"query": "Orchard"}), read_hit, "Source checked on 16 April",
            ("codeReview", {"requestId": "code1", "question": "Find the backlog in app.nim."}),
            ("searchRelevantPassages", {"mode": "lexical", "query": "backlog"}),
            "Code checked in app.nim", "Reviews complete"
        ])
        assert goal in out and "Reviews complete" in out and "RunCompleted" in out, out
        assert "completed_unverified" in out and "final_answer_received" in out
        again, _ = session(["/goal show " + goal, "/advance"])
        assert "Reviews complete" in again and "completed_unverified" in again, again
        assert not tools(calls[0]) and "numbered" in str(calls[0])
        assert {"sourceReview", "codeReview", "searchDocuments", "searchDiscovery"} <= tools(calls[1])
        assert "workEdit" not in tools(calls[1])
        assert tools(calls[2]) == {"searchDocuments", "read_context_fragment"}
        assert "signed on 16 April" in observed(calls[4])
        assert "Source checked" in observed(calls[5])
        assert tools(calls[6]) == {"searchRelevantPassages", "read_context_fragment"}
        assert "app.nim" in observed(calls[7])
        assert "Code checked" in observed(calls[8])
        assert code.read_bytes() == before
        print("PASS goals across restarts, planning, document and project catalogues, two scoped children")

        edit = ["--session", "change", "--edit", "app.nim", "--nim-check", "app.nim"]
        out, calls = session(["Change the backlog to 4, verify and report.", "/activity"], [
            "1. Inspect. 2. Update. 3. Check.",
            ("workRead", {"path": "app.nim"}),
            ("workEdit", {"path": "app.nim", "strategy": "exact",
                          "expectedRevision": hashlib.sha256(before).hexdigest(),
                          "oldText": "int = 3", "newText": "int = 4"}),
            ("workCommand", {"commandId": "nimCheck"}), "Change complete"
        ], edit)
        assert "int = 3" in observed(calls[2])
        assert code.read_bytes() == before.replace(b"3", b"4"), (out, observed(calls[3]))
        assert json.loads(observed(calls[4]))["exitCode"] == 0, observed(calls[4])
        assert "Change complete" in out, out
        out, _ = session(["/level expert"], flags=["--session", "change"])
        assert "workEdit" not in out and "workCommand" not in out, out
        print("PASS verified Git edit, authorized Nim check, reopening without write grants")
        out, calls = session(["Look up orchard approval."],
                             ["1. Look up approval."] + [("searchDocuments", {"query": "Orchard"})] * 3,
                             ["--session", "stalled"])
        assert "same read-only observation set recurred" in str(calls[3]), out
        journal = (root / "state/stalled/records.jsonl").read_text()
        assert "nimagent/metacognition/1" in journal and "cognitive_stagnation" in journal, out
        print("PASS metacognitive revision and suspension after identical reads")
        out, calls = session(["/tool-codereview false", "/level expert", "Read the current file."], [
            "1. Read the file.",
            ("workRead", {"path": "app.nim"}),
            ("workEdit", {"path": "app.nim", "strategy": "exact",
                          "expectedRevision": hashlib.sha256(before).hexdigest(),
                          "oldText": "backlog", "newText": "count"}),
            "Stale edit refused"
        ], ["--session", "stale", "--edit", "app.nim"])
        assert "codeReview" not in tools(calls[1]) and "sourceReview" in tools(calls[1])
        assert "workCommand" not in tools(calls[1]) and "workEdit" in tools(calls[1])
        assert "stale_revision" in observed(calls[3]), observed(calls[3])
        assert code.read_bytes() == before.replace(b"3", b"4")
        print("PASS paused reviewer, no implicit process and stale edit refused")
        out, calls = session(["Check the authorized scope."], [
            "1. Check scope.",
            ("workEdit", {"path": "other.nim", "strategy": "exact",
                          "expectedRevision": hashlib.sha256(before).hexdigest(),
                          "oldText": "int = 3", "newText": "int = 7"}),
            "Outside the grant"
        ], ["--session", "scope", "--edit", "app.nim"])
        assert protected.read_bytes() == before and code.read_bytes() == before.replace(b"3", b"4")
        assert "other.nim" in str(calls[2]) and "Outside the grant" in out, out
        print("PASS tracked file outside the edit list preserved")
        # Exercise most of the per-run step budget. Each search supplies the
        # exact revision for the next read, including the last one in the run.
        long_run = ["Check all the dated records, then report back."]
        for i in range(18):
            (docs / f"note{i:02}.txt").write_text(
                f"Section topic{i:02} validation. Reference TICKET-{100+i} signed on {i+1} April.\n")
            long_run.extend([("searchDocuments", {"query": f"topic{i:02}"}), read_hit])
        long_run.append("End of record inspection.")
        flags = ["--session", "long"]
        out, calls = session(["/mission Inspect each section of the 18 dated records.",
                              "/advance", "/activity"], long_run, flags)
        assert "RunCompleted" in out and "CheckpointSaved" in out, out
        for i in range(18):
            assert f"TICKET-{100+i}" in observed(calls[3 + i * 2])
        out, _ = session(["/progress", "/advance"], flags=flags)
        assert "completed_unverified" in out and "End of record inspection." in out, out
        print("PASS 18 distinct documents, 38 inference requests, restart without another request")
        server.shutdown()


if __name__ == "__main__":
    exercise(Path(sys.argv[1]).resolve())

"""Drive a consumer's ./agent without arguments, through a PTY and a loopback SSE provider."""
import json
import os
import pty
import re
import select
import time
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
from http.server import ThreadingHTTPServer

from local_control_acceptance import Console
from workspace_session_acceptance import (Conversation, last_conversation_message,
                                          last_tool_message, check_context_projection_fixture)


def exercise(binary, base):
    root = base / "project"
    root.mkdir()
    subprocess.run(["git", "init", "-q", "-b", "main"], cwd=root, check=True)
    (root / "note.md").write_text("a needle 42 here\n")
    subprocess.run(["git", "add", "note.md"], cwd=root, check=True)
    subprocess.run(["git", "-c", "user.name=test", "-c", "user.email=test@invalid",
                    "commit", "-qm", "start"], cwd=root, check=True)
    (root / "check").write_text("#!/bin/sh\nprintf 'CHECK-START\\n'\nprintf 'CHECK-ERR\\n' >&2\n"
                                "while test ! -e ack; do sleep .05; done\nprintf 'CHECK-END\\n'\nexit 7\n")
    (root / "flood").write_text("#!/bin/sh\nprintf '%0500d' 0\n")
    for name in ("check", "flood"):
        (root / name).chmod(0o700)
    (root / "nested").mkdir()
    (root / "nested/another.md").write_text("another file")
    (root / "skills").mkdir()
    (root / "skills/implicit.md").write_text("UNSELECTED_DISK_INSTRUCTION")
    shutil.copy2(binary, root / "agent")
    sessions = base / "sessions"
    pending, release = threading.Event(), threading.Event()
    server = ThreadingHTTPServer(("127.0.0.1", 0), Conversation)
    server.posts, server.errors = [], []

    def reply(body):
        server.posts.append(body)
        assert body["stream"] is True
        wire = json.dumps(body["messages"])
        assert "UNSELECTED_DISK_INSTRUCTION" not in wire
        if len(server.posts) == 1:
            assert "PRACTICE_VERIFY" in wire
            return "grep", {"query": "needle [0-9]+"}
        if len(server.posts) == 2:
            assert "needle 42 here" in last_tool_message(body["messages"])["content"]
            return "Verified the note.", None
        if last_conversation_message(body["messages"])["content"] == "wait for interrupt":
            pending.set()
            release.wait(timeout=12)
        return "Reply received.", None

    server.next_reply = reply
    threading.Thread(target=server.serve_forever, daemon=True).start()
    env = dict(os.environ, TERM="dumb", FIXTURE_URL=f"http://127.0.0.1:{server.server_port}/v1",
               FIXTURE_SESSIONS=str(sessions))
    terminal = None
    try:
        terminal = Console("./agent", root, env, [])
        help_text = terminal.command("/help")
        for command in ["/goal", "/plan", "/auto", "/security", "/grep", "/find", "/git fork", "/resume"]:
            assert command in help_text, (command, help_text)
        assert "/git status" in terminal.command("/git")
        files = terminal.command("/find *.md")
        assert "note.md" in files and "nested/another.md" in files
        assert "needle 42 here" in terminal.command("/grep needle [0-9]+")
        assert "Plan and execute" in terminal.command("/plan")
        assert "Streamed ReAct" in terminal.command("/auto")
        assert "Read the note" in terminal.command("/goal Read the note")
        assert "Read the note" in terminal.command("/goal")
        assert not server.posts
        result = terminal.command("verify note")
        assert "rsCompleted" in result and len(server.posts) == 2 and not server.errors, (
            result, len(server.posts), server.errors)
        terminal.write("/shell ./check")
        terminal.until("Allow? [y/N]: ")
        terminal.write("y")
        terminal.until("CHECK-ERR")
        (root / "ack").touch()
        result = terminal.until("User: ")
        assert "CHECK-END" in result and '"exitCode":7' in result, result
        (root / "ack").unlink()
        terminal.write("/shell ./check")
        terminal.until("Allow? [y/N]: ")
        terminal.write("y")
        terminal.until("CHECK-ERR")
        os.kill(terminal.process.pid, signal.SIGINT)
        assert '"status":"cancelled"' in terminal.until("User: ")
        (root / "ack").touch()
        assert '"output_limit"' in terminal.command("/shell ./flood", True)
        assert "secSudo" in terminal.command("/security workShell secSudo")
        result = terminal.command("/shell ./check", True)
        assert "sudo authentication" in result and "CHECK-START" not in result, result
        assert "secStandard" in terminal.command("/security workShell secStandard")
        assert '"exitCode":7' in terminal.command("/shell ./check", True)
        parent_info = terminal.command("/session-info")
        parent = json.loads(parent_info[parent_info.index("{"):parent_info.rindex("}") + 1])["session"]
        status = terminal.command("/git status")
        state = json.loads(status[status.index("{"):status.rindex("}") + 1])
        change = {"expectedHead":state["head"], "expectedIndex":state["index"], "branch":"trial"}
        assert '"status":"ok"' in terminal.command("/git branch " + json.dumps(change), True)
        assert "rsCompleted" in terminal.command("ordinary question")
        assert "PRACTICE_VERIFY" not in json.dumps(server.posts[-1]["messages"])
        assert "Unknown completed turn" in terminal.command('/git fork {"session":"bad","turn":99}')
        assert not (sessions / "bad").exists()
        assert '"parent":"' + parent in terminal.command('/git fork {"session":"child","turn":1,"branch":"trial"}')
        assert "Cannot publish" in terminal.command('/git fork {"session":"child","turn":1,"branch":"trial"}')
        assert "Git branch" in terminal.command("/resume child")
        subprocess.run(["git", "switch", "-q", "trial"], cwd=root, check=True)
        assert "Session child" in terminal.command("/resume child")
        assert '"session":"child"' in terminal.command("/session-info")
        assert "rsCompleted" in terminal.command("explain the earlier answer")
        history = json.dumps(server.posts[-1]["messages"])
        assert "Verified the note." in history and "ordinary question" not in history and "Read the note" not in history
        assert "Session " + parent in terminal.command("/resume " + parent)
        terminal.write("wait for interrupt")
        assert pending.wait(6)
        os.kill(terminal.process.pid, signal.SIGINT)
        # The provider is still waiting. The terminal must already accept another command.
        assert "run_cancelled" in terminal.until("User: ")
        assert '"session":"' + parent in terminal.command("/session-info")
        release.set()
        print("PASS ./agent: streamed ReAct, interrupt before headers, module commands, bounded shell, sudo refusal, task skills, Git session fork and resume")
    finally:
        release.set()
        if terminal is not None:
            terminal.close()
        server.shutdown()
        server.server_close()


def exercise_modules(binary, base):
    root = base / "modules"
    root.mkdir()
    subprocess.run(["git", "init", "-q", "-b", "main"], cwd=root, check=True)
    outside = base / "extra"
    outside.mkdir()
    nested = outside / "nested"
    nested.mkdir()
    (nested / "witness.txt").write_text("external witness")
    (root / "witness.txt").write_text("project witness")
    other = base / "other"
    other.mkdir()
    (other / "other.txt").write_text("second witness")
    hold, release = threading.Event(), threading.Event()
    server = ThreadingHTTPServer(("127.0.0.1", 0), Conversation)
    server.posts, server.errors = [], []
    turns = []

    def reply(body):
        server.posts.append(body)
        message = last_conversation_message(body["messages"])
        if message["role"] == "tool":
            return "Finished tool.", None
        question = message["content"]
        turns.append(question)
        if question == "search all text":
            return "grep", {"query": "witness"}
        if question == "find all files":
            return "find", {"query": "witness.txt"}
        if question == "held search":
            hold.set()
            assert release.wait(10)
            return "find", {"query": "*.txt"}
        if question.startswith("inspect "):
            return "grep", {"query": "witness", "root": question[8:]}
        if question == "direct question":
            assert not body.get("tools") and not body.get("stream")
            assert body["reasoning_effort"] == "low"
            return "Direct answer.", None
        if question == "unsolicited":
            assert not body.get("tools")
            return "find", {"query": "*"}
        return "Received " + question, None

    server.next_reply = reply
    threading.Thread(target=server.serve_forever, daemon=True).start()
    sessions = base / "module-sessions"
    env = dict(os.environ, TERM="dumb", FIXTURE_URL=f"http://127.0.0.1:{server.server_port}/v1",
               FIXTURE_SESSIONS=str(sessions))
    def cli(*args):
        return subprocess.run([binary, *args], cwd=root, env=env, capture_output=True, text=True, check=True).stdout
    terminal = None
    try:
        help_text = cli("--help")
        assert not sessions.exists()
        for name in ("ask", "compact", "skill", "effort", "add-dir", "sandbox", "save", "expand", "verbose"):
            assert "/" + name in help_text and "--" + name in help_text, name
        assert "verification" in cli("--session=mod", "--skill")
        assert "Direct answer." in cli("--load=mod", "--effort=low", "--ask=direct question")
        terminal = Console(binary, root, env, ["--load=mod", "--interactive"])
        assert "verification" in terminal.command("/skill")
        assert "Verbose on" in terminal.command("/verbose")
        assert "Unsupported" in terminal.command("/effort banana")
        assert "Effort low" in terminal.command("/effort low")
        assert "Direct answer." in terminal.command("/ask direct question")
        assert "unexpected_direct_tool_call" in terminal.command("/ask unsolicited")
        assert "No tool calls" in terminal.command("/actions")
        assert "Saved session mod" in terminal.command("/save")
        assert "Registered tools: secAlways" in terminal.command("/security always")
        terminal.write("held search")
        assert hold.wait(6)
        for line in ("yes", "another message"):
            terminal.write(line)
            terminal.until("next user turn]")
        assert turns[-1] == "held search"
        release.set()
        terminal.until("Allow? [y/N]: ")
        assert turns[-1] == "held search"
        terminal.write("n")
        received = terminal.until("User: ")
        assert "Received another message" in received
        assert turns[-3:] == ["held search", "yes", "another message"], turns
        listing = terminal.command("/actions")
        denied = re.search(r"(act_\d+) find jekToolDenied", listing)
        assert denied, listing
        assert "Denied by user confirmation" in terminal.command("/expand " + denied[1])
        assert "secStandard" in terminal.command("/security standard")
        def inspect(path, witness=None):
            live = terminal.command("inspect " + str(path))
            assert "jekInferenceCompleted" in live
            listing = terminal.command("/actions")
            action = re.search(r"(act_\d+) grep jekTool(Completed|Denied)", listing)
            assert action, listing
            details = terminal.command("/expand " + action[1])
            if witness:
                assert action[2] == "Completed" and witness in details, details
            else:
                assert action[2] == "Denied" and "witness.txt" not in details and "other.txt" not in details, details
        inspect(outside)
        assert str(outside) in terminal.command("/add-dir " + str(outside))
        inspect(outside, "external witness")
        assert "Sandbox off" in terminal.command("/sandbox off")
        inspect(other, "second witness")
        assert "Sandbox on" in terminal.command("/sandbox on")
        inspect(other)
        compaction = terminal.command("/compact")
        assert "Compaction finished" in compaction, compaction
        terminal.close()
        terminal = None
        assert "Saved session mod" in cli("--load=mod", "--save")
        assert "Sandbox on" in cli("--load=mod", "--sandbox")
        restored = json.loads(cli("--load=mod", "--grep=witness"))
        assert [h["sourceUri"] for h in restored["hits"]] == [str(root / "witness.txt")]
        terminal = Console(binary, root, env, ["--session=multi"])
        expected = {str(root / "witness.txt"), str(nested / "witness.txt")}
        for folder in (outside, nested):
            assert str(folder) in terminal.command("/add-dir " + str(folder))
        for question in ("search all text", "find all files"):
            assert "rsCompleted" in terminal.command(question)
            result = json.loads(last_tool_message(server.posts[-1]["messages"])["content"])
            assert result["preparation"] == "ready" and result["outcome"] == "found", result
            hits = [h["sourceUri"] for h in result["hits"]]
            assert len(hits) == 2 and set(hits) == expected, hits
            assert result["coverage"]["filesIndexed"] == 2, result
        for shortcut in ("/find nested/*.txt", "/grep external"):
            output = terminal.command(shortcut)
            assert str(nested / "witness.txt") in output and str(root / "witness.txt") not in output, output
        terminal.close()
        terminal = None
        one_shot = json.loads(cli("--session=one-shot", "--add-dir=" + str(outside), "--find=witness.txt"))
        assert {h["sourceUri"] for h in one_shot["hits"]} == expected
        assert not server.errors, server.errors
        print("PASS recursive automatic grep/find, overlapping roots, operator shortcuts, session-local grants")
        print("PASS shared module parameters, Direct ask, folded actions, FIFO across a refused approval, scoped search, save/load")
    finally:
        release.set()
        if terminal is not None:
            terminal.close()
        server.shutdown()
        server.server_close()


def check_authentication(binary, base):
    if os.geteuid() == 0:
        assert subprocess.check_output([binary, "/usr/bin/true"]).strip() == b"authenticated=false"
        return
    helper = base / "test-sudo"
    helper.write_text("""#!/bin/sh
case "$*" in
  '-k -n -- /usr/bin/true')
    if test -f "$0.nopass"; then exit 0; fi
    echo 'sudo: a password is required' >&2
    exit 1 ;;
  '-k -- /usr/bin/true')
    stty -echo </dev/tty
    printf 'Test password: ' >/dev/tty
    IFS= read -r response </dev/tty
    stty echo </dev/tty
    test "$response" = fixture-only-password ;;
  *) exit 2 ;;
esac
""")
    helper.chmod(0o700)
    for entered, expected in [(b"wrong", False), (b"fixture-only-password", True), (None, False)]:
        if entered is None:
            (base / "test-sudo.nopass").touch()
        pid, fd = pty.fork()
        if pid == 0:
            os.execl(str(binary), str(binary), str(helper))
        data = b""
        sent = False
        try:
            deadline = time.monotonic() + 5
            while time.monotonic() < deadline:
                if not select.select([fd], [], [], .1)[0]:
                    continue
                try:
                    chunk = os.read(fd, 4096)
                except OSError:
                    break
                if not chunk:
                    break
                data += chunk
                if b"Test password: " in data and entered is not None and not sent:
                    os.write(fd, entered + b"\n")
                    sent = True
            assert (b"authenticated=true" if expected else b"authenticated=false") in data, data
            assert sent == (entered is not None)
            if entered is not None:
                assert entered not in data
        finally:
            os.close(fd)
            os.waitpid(pid, 0)
    print("PASS sudo dialogue double: authenticated, rejected, passwordless refused, no password echoed")



def exercise_tui(binary, base):
    root = base / "tui-project"
    root.mkdir()
    (root / "note.md").write_text("fixture note")
    subprocess.run(["git", "init", "-q", "-b", "main"], cwd=root, check=True)
    subprocess.run(["git", "add", "note.md"], cwd=root, check=True)
    subprocess.run(["git", "-c", "user.name=test", "-c", "user.email=test@invalid",
                    "commit", "-qm", "start"], cwd=root, check=True)
    entered, release = threading.Event(), threading.Event()
    server = ThreadingHTTPServer(("127.0.0.1", 0), Conversation)
    server.posts, server.errors = [], []

    def reply(body):
        server.posts.append(body)
        content = last_conversation_message(body["messages"])["content"]
        if content == "hold for operator":
            entered.set()
            release.wait(10)
            return "obsolete provisional answer", None
        if "OPERATOR-WITNESS" in content:
            return "updated instruction acknowledged", None
        if content == "ordinary queued turn":
            return "ordinary completed", None
        if "Requested objective (immutable): goal fixture" in content:
            if "GOAL-UPDATE" in content:
                return "goal update acknowledged", None
            entered.set()
            release.wait(10)
            return "obsolete goal answer", None
        raise AssertionError(content)

    server.next_reply = reply
    threading.Thread(target=server.serve_forever, daemon=True).start()
    env = dict(os.environ, TERM="dumb", FIXTURE_TUI="1",
               FIXTURE_URL=f"http://127.0.0.1:{server.server_port}/v1",
               FIXTURE_SESSIONS=str(base / "tui-sessions"))
    terminal = None
    try:
        terminal = Console(binary, root, env, [])
        assert "/add-dir" in terminal.command("/")
        assert "/git status" in terminal.command("/commands git")
        assert "No installed control matches" in terminal.command("/commands absent")
        assert "session unchanged" in terminal.command("/clear")
        terminal.write("hold for operator")
        assert entered.wait(6)
        terminal.write("ordinary queued turn")
        terminal.until("next user turn]")
        terminal.write("/interrupt OPERATOR-WITNESS")
        terminal.until("awaiting actual stop]")
        assert len(server.posts) == 1
        release.set()
        output = terminal.until("User: ")
        assert "updated instruction acknowledged" in output, output
        assert "ordinary completed" in output, output
        assert len(server.posts) == 3, server.posts
        assert "OPERATOR-WITNESS" in last_conversation_message(server.posts[1]["messages"])["content"]
        assert last_conversation_message(server.posts[2]["messages"])["content"] == "ordinary queued turn"
        assert not server.errors, server.errors
        entered.clear()
        release.clear()
        started = terminal.command("/goal start goal fixture")
        match = re.search(r'"id"\s*:\s*"(goal_[A-Fa-f0-9]+)"', started)
        assert match, started
        goal_id = match.group(1)
        terminal.write("/goal advance " + goal_id)
        assert entered.wait(6)
        terminal.write("/interrupt GOAL-UPDATE")
        terminal.until("awaiting actual stop]")
        assert len(server.posts) == 4
        release.set()
        output = terminal.until("User: ")
        assert "goal update acknowledged" in output, output
        assert "operator_intervention_required" in output, output
        assert len(server.posts) == 5
        assert "GOAL-UPDATE" in last_conversation_message(server.posts[-1]["messages"])["content"]
        terminal.close()
        terminal = None
        env["TERM"] = "xterm"
        terminal = Console(binary, root, env, [], enter="\r")
        # Real linenoise completion: type a unique module prefix, Tab,
        # then Enter. The selected query must actually execute.
        os.write(terminal.master, b"/session-inf\t\r")
        terminal.until('"session"')
        terminal.until("User: ")
        # No model call is made for completion or metadata inspection.
        assert len(server.posts) == 5, server.posts
        # Verify the real raw-editor /quit path before reporting success.
        # close() checks exit status zero; it does not count forced kill.
        finished = terminal
        terminal = None
        finished.close()
        print("PASS TUI installed palette, presentation-only clear, prioritized intervention after drain, native Tab completion and clean quit")
    finally:
        release.set()
        if terminal is not None:
            terminal.close()
        server.shutdown()
        server.server_close()


if __name__ == "__main__":
    check_context_projection_fixture()
    with tempfile.TemporaryDirectory() as directory:
        exercise(Path(sys.argv[1]).resolve(), Path(directory))
        exercise_modules(Path(sys.argv[1]).resolve(), Path(directory))
        exercise_tui(Path(sys.argv[1]).resolve(), Path(directory))
        if len(sys.argv) == 3:
            check_authentication(Path(sys.argv[2]).resolve(), Path(directory))

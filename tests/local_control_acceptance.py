"""Exercise three installed executables, a real terminal and a local provider fixture."""
import argparse
import fcntl
import struct
import termios
import hashlib
import json
import os
from pathlib import Path
import pty
import re
import select
import signal
import subprocess
import tempfile
import threading
import time
from http.server import ThreadingHTTPServer

from workspace_session_acceptance import Conversation, last_tool_message


class Console:
    def __init__(self, binary, root, env, args, *, enter="\n"):
        # Canonical TTY fixtures accept LF; a native raw line editor
        # receives CR from the physical Enter key.
        self.enter = enter
        self.master, slave = pty.openpty()
        fcntl.ioctl(slave,termios.TIOCSWINSZ,struct.pack("HHHH",24,100,0,0))
        try:
            self.process = subprocess.Popen([binary, *args], cwd=root, env=env, stdin=slave,
                                            stdout=slave, stderr=slave, start_new_session=True)
        finally:
            os.close(slave)
        self.pending = b""
        self.until("User: ")

    def until(self, marker):
        deadline = time.monotonic() + 18
        end = marker.encode()
        while end not in self.pending:
            remaining = deadline - time.monotonic()
            if remaining <= 0 or not select.select([self.master], [], [], remaining)[0]:
                raise AssertionError((marker, self.pending.decode(errors="replace")))
            self.pending += os.read(self.master, 65536)
        data, self.pending = self.pending.split(end, 1)
        return data.decode(errors="replace")

    def write(self, line):
        os.write(self.master, (line + self.enter).encode())

    def command(self, line, approve=None):
        self.write(line)
        if approve is not None:
            self.until("Allow? [y/N]: ")
            self.write("y" if approve else "n")
        return self.until("User: ")

    def close(self):
        try:
            self.write("/quit")
            assert self.process.wait(timeout=3) == 0
        finally:
            if self.process.poll() is None:
                self.process.kill()
                self.process.wait()
            os.close(self.master)


def exercise(bins, tmp):
    root, state, extra = [tmp / n for n in ["project", "state", "dependency"]]
    (root / "src").mkdir(parents=True)
    extra.mkdir()
    (extra / "note").write_text("dependency witness")
    (root / "AGENTS.md").write_text("ROOT_GUIDE")
    (root / "src/AGENTS.md").write_text("LOCAL_GUIDE")
    path = root / "src/main.c"
    path.write_text("int main(void){return 0}\n")
    sleeper = root / "sleeper"
    sleeper.write_text("#!/bin/sh\necho $$ > child.pid\nexec sleep 30\n")
    sleeper.chmod(0o755)
    def git(*args):
        return subprocess.check_output(["git", *args], cwd=root, text=True).strip()
    git("init","-q")
    git("add",".")
    git("-c","user.name=A","-c","user.email=a@invalid","commit","-qm","base")
    server = ThreadingHTTPServer(("127.0.0.1",0), Conversation)
    server.posts, server.errors = [], []
    pause, arrived = threading.Event(), threading.Event()
    def reply(body):
        server.posts.append(body)
        step = len(server.posts)
        wire = json.dumps(body["messages"])
        assert "ROOT_GUIDE" in wire
        if step == 1:
            assert "Record the check actually run" in wire and "Inspect the diff and distinguish" not in wire
            return "workRead", {"path":"src/main.c"}
        if step == 2:
            assert "LOCAL_GUIDE" in wire
            previous = json.loads(last_tool_message(body["messages"])["content"])
            return "workEdit", {"path":"src/main.c","expectedRevision":previous["revision"],
                                "oldText":"return 0}", "newText":"return 0;}"}
        if step == 3:
            assert json.loads(last_tool_message(body["messages"])["content"])["applied"]
        if step == 4:
            assert "PRACTICE_V2" in wire and "SHELL_INCLUDED" in wire and "SHELL_PRIVATE" not in wire
        if step == 5:
            assert "ROOT_REVISED" in wire and "PRACTICE_V2" in wire
        if step == 6:
            arrived.set()
            assert pause.wait(10)
            return "workCreate", {"path":"late","content":"incorrect"}
        return "checked", None
    server.next_reply = reply
    thread = threading.Thread(target=server.serve_forever,daemon=True)
    thread.start()
    env = dict(os.environ, TERM="dumb", WORKSPACE_TEST_HOME=str(state), WORKSPACE_TEST_ROOT=str(root),
               WORKSPACE_TEST_PORT=str(server.server_port),
               OPENAI_API_KEY="local-fixture", WORKSPACE_TEST_SHELL="confirm", WORKSPACE_TEST_POSTS="8",
               WORKSPACE_TEST_ROLE_CONTROL="editable", WORKSPACE_TEST_EXTRA_ROOT=str(extra),
               RESEARCH_ENDPOINT=f"http://127.0.0.1:{server.server_port}/v1",
               RESEARCH_SESSIONS=str(tmp/"research"), RESEARCH_CORPUS=str(root))
    def run(binary, *args, code=0, changes=None):
        p = subprocess.run([binary,*args],cwd=root,env=env | (changes or {}),text=True,
                           capture_output=True,timeout=10)
        assert p.returncode == code,(args,p.stdout,p.stderr)
        return (p.stdout if code == 0 else p.stderr).strip()
    minimal, doc, workspace = bins
    try:
        minimal_help, doc_help, workspace_help = [run(b,"--help") for b in bins]
        assert "--identity" in minimal_help and all(x not in minimal_help for x in ("--git-", "--shell", "--role=", "--record-lines"))
        assert "--record-lines" in doc_help and "--role=" in doc_help and "--git-" not in doc_help and "--shell" not in doc_help
        assert "--git-status" in workspace_help and "--shell" in workspace_help and "--workspace-approve" in workspace_help
        run(minimal, "--git-status",code=64)
        run(doc,"--shell=id",code=64)
        run(doc,"--record-lines=41",code=64)
        assert not state.exists() and not (tmp/"research").exists()
        assert run(doc,"--session=reader","--record-lines=2") == "2"
        assert run(doc,"--resume=reader","--show-record-lines") == "2"
        assert run(minimal,"--identity",changes={"READER_STATE":str(tmp/"fixed")}) == "reader"
        run(workspace,"--session=local","--session-info")
        assert not server.posts
        term = Console(workspace,root,env,["--resume=local","-i","--stream"])
        try:
            status = term.command("/git-status")
            assert '"head":"' + git("rev-parse","HEAD") in status, status
            assert '"exitCode":1' in term.command("/shell cc -fsyntax-only src/main.c",True)
            assert "rsCompleted" in term.command("build test")
            assert path.read_bytes() == b"int main(void){return 0;}\n"
            assert '"exitCode":0' in term.command("/shell cc -fsyntax-only src/main.c",True)
            assert "Operation outside approved scope" in term.command('/mkdir '+json.dumps({"path":str(extra/"new")}))
            req = '/workspace-request '+json.dumps({"path":str(extra),"reason":"inspect dependency","operations":["readFile","makeDir"],"persistent":True})
            def request():
                text = term.command(req)
                return re.search(r'"id":"(scope_[a-zA-Z0-9]+)"',text).group(1)
            first = request()
            assert "denied" in term.command("/workspace-deny "+first)
            assert not (extra/"new").exists()
            second = request()
            assert second != first and "approved" in term.command("/workspace-approve "+second)
            assert '"status":"applied"' in term.command('/mkdir '+json.dumps({"path":str(extra/"new")}))
            assert (extra/"new").is_dir()
            assert "dependency witness" in term.command('/read-scoped '+json.dumps({"path":str(extra/"note")}))
            assert "Denied by user" in term.command("/shell touch refused",False) and not (root/"refused").exists()
            term.write("/shell ./sleeper")
            term.until("Allow? [y/N]: ")
            term.write("y")
            deadline = time.monotonic()+5
            while not (root/"child.pid").is_file() and time.monotonic()<deadline:
                time.sleep(.02)
            child = int((root/"child.pid").read_text())
            os.kill(term.process.pid,signal.SIGINT)
            interrupted = term.until("User: ")
            assert '"status":"cancelled"' in interrupted, interrupted
            child_stat = Path(f"/proc/{child}/stat")
            assert not child_stat.exists() or child_stat.read_text().split(") ")[1].startswith("Z")
            (root/"child.pid").unlink()
            term.command("/shell echo SHELL_PRIVATE",True)
            term.command("/shell-context echo SHELL_INCLUDED",True)
            assert "updated" in term.command('/practice {"op":"edit","id":"verify","value":"PRACTICE_V2"}')
            assert "rsCompleted" in term.command("test again")
            (root/"AGENTS.md").write_text("ROOT_GUIDE ROOT_REVISED")
            assert "rsCompleted" in term.command("test revised")
            term.write("test interruption")
            assert arrived.wait(8)
            os.kill(term.process.pid,signal.SIGINT)
            pause.set()
            stop = term.until("User: ")
            assert "rsSuspended run_cancelled" in stop and not (root/"late").exists(),stop
        finally:
            pause.set()
            term.close()
        edited = Console(workspace,root,env | {"TERM":"xterm"},["--resume=local","-i"])
        try:
            for keys in ("/git-statuX\x7fs", "\x1b[A"):
                os.write(edited.master,(keys+"\r").encode())
                edited.until('"head":"' + git("rev-parse","HEAD"))
                edited.until("User: ")
        finally:
            os.write(edited.master,b"/quit\r")
            try: assert edited.process.wait(timeout=4)==0
            finally:
                if edited.process.poll() is None: edited.process.kill(); edited.process.wait()
                os.close(edited.master)
        assert "dependency witness" in run(workspace,"--resume=local","--read-scoped="+json.dumps({"path":str(extra/"note")}))
        assert "Operation outside approved scope" in run(workspace,"--resume=local","--mkdir="+json.dumps({"path":str(extra/"revoked")}),changes={"WORKSPACE_TEST_EXTRA_ROOT":""},code=64)
        assert not (extra/"revoked").exists()
        data = json.loads(run(workspace,"--resume=local","--session-info"))
        assert data["reservedPosts"] == 6 and data["remainingPosts"] == 2,data
        ctx = json.loads(run(workspace,"--resume=local","--context"))
        assert ctx["cachedTokens"] is None and ctx["inputTokens"] is None,ctx
        rows = [json.loads(line) for line in (state/"local/records.jsonl").read_text().splitlines()]
        manifests = [r["payload"] for r in rows if r.get("kind") == "srkContextManifest"]
        assert manifests
        assert len({m["stablePrefixSha256"] for m in manifests}) == 1
        assert set(m["preparations"]["project-guidance"]["status"] for m in manifests) == {"prepared","reused"}
        assert len(server.posts) == 6 and not server.errors
        plain = tmp/"ordinary"
        plain.mkdir()
        plain_env = {"WORKSPACE_TEST_ROOT":str(plain),"WORKSPACE_TEST_FILES":"directory","WORKSPACE_TEST_EXTRA_ROOT":""}
        plain_status = json.loads(run(workspace,"--session=plain","--git-status",changes=plain_env))
        assert plain_status["status"] == "no_repository"
        assert json.loads(run(workspace,"--resume=plain","--mkdir="+json.dumps({"path":str(plain/"created")}),changes=plain_env))["status"] == "applied"
        assert (plain/"created").is_dir() and not (plain/".git").exists()
        for body,m in zip(server.posts,manifests):
            assert hashlib.sha256(body["messages"][0]["content"].encode()).hexdigest() == m["stablePrefixSha256"]
        assert git("diff","--name-only") == "AGENTS.md\nsrc/main.c"
        print("3 installed control surfaces; 6 fixture POSTs; 2 remaining; cancellation, directory grant, checked edit, cache and fresh-process recovery verified")
    finally:
        pause.set()
        server.shutdown()
        thread.join()
        server.server_close()

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("binaries",nargs=3,type=lambda x: str(Path(x).resolve()))
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        exercise(args.binaries,Path(tmp))

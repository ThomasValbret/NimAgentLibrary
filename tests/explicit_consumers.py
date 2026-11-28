"""Run independently compiled consumers with an HTTP fixture on loopback."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

out, repo = map(Path, sys.argv[1:])
pkg, = (out / "pkg/pkgs2").glob("nimagent-*")
files = list((repo / "src").rglob("*.nim"))
assert all(p.read_bytes() == (pkg / p.relative_to(repo / "src")).read_bytes() for p in files)
print(pkg.name, len(files), "matching sources")
for name in ("slate", "metronome", "atlas"):
    binary = out / "bin" / name
    imports = [Path(p) for p in re.findall(r"import: (.+?\.nim) \[Processing\]", (out / (name+".log")).read_text())]
    modules = {str(p.relative_to(pkg)) for p in imports if p.is_relative_to(pkg)}
    assert modules and not any(p.is_relative_to(repo) for p in imports)
    assert not {"nimagent/localgit.nim", "nimagent/shell.nim", "nimagent/memory/vector_memory.nim"} & modules
    assert ("nimagent/cli/agentcli.nim" in modules) == (name == "metronome")
    assert ("nimagent/providers/openai_compatible.nim" in modules) == (name == "metronome")
    deps = subprocess.check_output(["readelf","-d",binary],text=True)
    print(name, len(modules), binary.stat().st_size, re.findall(r"Shared library: \[(.+?)\]",deps))

posts = []
class Fixture(BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        posts.append(body)
        if len(posts) == 1:
            msg = {"role":"assistant","content":"","tool_calls":[{"id":"time1","type":"function",
                "function":{"name":"seconds","arguments":json.dumps({"minutes":3})}}]}
        else:
            msg = {"role":"assistant","content":"180 seconds"}
        data = json.dumps({"model":"clock","choices":[{"index":0,"message":msg,
            "finish_reason":"tool_calls" if len(posts) == 1 else "stop"}]}).encode()
        self.send_response(200)
        self.send_header("Content-Length",str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def log_message(self, *args):
        pass

with ThreadingHTTPServer(("127.0.0.1",0), Fixture) as server:
    threading.Thread(target=server.serve_forever,daemon=True).start()
    state = out / "state"
    env = dict(os.environ, CLOCK_ENDPOINT=f"http://127.0.0.1:{server.server_port}/v1", CLOCK_STATE=str(state), CLOCK_API_KEY="fixture")
    def call(name,*args,code=0):
        r = subprocess.run([out/"bin"/name,*args],cwd=out/"project",env=env,text=True,capture_output=True,timeout=20)
        assert r.returncode == code,(args,r.returncode,r.stdout,r.stderr)
        return r.stdout+r.stderr
    try:
        assert call("slate").strip() == "Slate"
        for args in [(),("--edition",)]:
            m = json.loads(call("atlas",*args))
            assert m["entryRevision"] == hashlib.sha256(b"North sector: N4.").hexdigest()
            assert m.get("edition") == ("v2" if args else None)
            assert m["role"]=="editor" and "atlas-entry" in m["contributors"]
            assert [t["name"] for t in m["tools"]] == (["edition"] if args else [])
            assert m["offline"] and m["posts"]["ceiling"]==m["inferences"]["ceiling"]==m["maxSteps"]==0
            assert list(m["channels"]) == ["cmEmbedded"]
        helptext = call("metronome","--help")
        assert "--depth" in helptext and "--model=" not in helptext and not state.exists()
        assert "4" in call("metronome","--session=lab","--depth=4")
        assert "Value refused" in call("metronome","--resume=lab","--depth=9",code=64)
        assert call("metronome","--resume=lab","--show-depth").splitlines()[0] == "4"
        assert "180 seconds" in call("metronome","--resume=lab","--prompt","Report three minutes.")
        assert len(posts)==2 and all(p["model"]=="clock" for p in posts)
        assert [t["function"]["name"] for t in posts[0]["tools"]] == ["seconds"]
        assert any("Report durations." in str(m["content"]) for m in posts[0]["messages"])
        assert any(m.get("tool_call_id")=="time1" and m["content"]=="180" for m in posts[1]["messages"])
        assert "180" in call("metronome","--resume=lab","--history")
        rejected = call("metronome","--resume=lab","--model=other","--prompt","change",code=64)
        assert "model" in rejected.lower() and len(posts)==2
        print("PASS three external consumers; typed preference recovered; one dispatched tool; two loopback POSTs")
    finally:
        server.shutdown()

"""Explicit LOCAL-only campaign, never run by CI. No cloud model or API credential is accepted.
A durable external gate reserves before forwarding and retains unknown outcomes.
The global DB survives script reruns; it is not evidence for the SDK's own ceilings.
"""
import argparse
import hashlib
import http.client
import http.server
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile
import threading
import time
from sdk_acceptance import ROOT, run

ALLOWED = {"qwen2.5-coder:7b", "qwen2.5-coder:3b"}


class Gate:
    def __init__(self, path):
        self.path = path
        with self.connect() as db:
            db.execute("PRAGMA journal_mode=WAL")
            db.execute("CREATE TABLE IF NOT EXISTS attempts (id INTEGER PRIMARY KEY, route TEXT, model TEXT, request_sha1 TEXT, input_bytes INTEGER, max_output INTEGER, reserved_usd REAL, status TEXT, http_code INTEGER, usage TEXT)")

    def connect(self):
        db = sqlite3.connect(self.path, timeout=10, isolation_level=None)
        db.execute("PRAGMA synchronous=FULL")
        return db

    def reserve(self, route, model, digest, size, output, amount=0.0):
        with self.connect() as db:
            db.execute("BEGIN IMMEDIATE")
            count, cost = db.execute("SELECT COUNT(*), COALESCE(SUM(reserved_usd),0) FROM attempts").fetchone()
            if count >= 20 or cost + amount > 1.0:
                db.execute("ROLLBACK")
                raise ValueError("Aggregate campaign cap reached (20 inference POST / 1 USD)")
            key = db.execute("INSERT INTO attempts VALUES(NULL,?,?,?,?,?,?,?,NULL,NULL)",
                (route, model, digest, size, output, amount, "reserved_unknown")).lastrowid
            db.execute("COMMIT")  # FULL durability before HTTPConnection.request.
            return key

    def finish(self, key, status, code, usage):
        with self.connect() as db:
            db.execute("UPDATE attempts SET status=?,http_code=?,usage=? WHERE id=?",
                       (status, code, json.dumps(usage), key))

    def records(self):
        with self.connect() as db:
            db.row_factory = sqlite3.Row
            return [dict(row) for row in db.execute("SELECT * FROM attempts ORDER BY id")]


def local_request(method, path, body=None):
    # Direct loopback socket; no environment proxy, credentials or redirects.
    conn = http.client.HTTPConnection("127.0.0.1", 11434, timeout=65)
    try:
        payload = None if body is None else json.dumps(body).encode()
        conn.request(method, path, body=payload, headers={"Content-Type": "application/json"})
        response = conn.getresponse()
        raw = response.read()
        assert response.status == 200, (path, response.status)
        return json.loads(raw)
    finally:
        conn.close()


def gate_self_test():
    with tempfile.TemporaryDirectory() as folder:
        gate = Gate(str(Path(folder) / "test.sqlite"))
        for _ in range(20): gate.reserve("local", "model", "digest", 1, 1)
        try: Gate(gate.path).reserve("local", "model", "digest", 1, 1)
        except ValueError: pass
        else: raise AssertionError("POST cap did not survive reopen")
        gate = Gate(str(Path(folder) / "cost.sqlite"))
        gate.reserve("local", "model", "digest", 1, 1, .6)
        try: gate.reserve("local", "model", "digest", 1, 1, .6)
        except ValueError: pass
        else: raise AssertionError("Money cap failed")
        assert gate.records()[0]["status"] == "reserved_unknown"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--run-local", action="store_true", help="Explicit authorization to call the already running local models")
    parser.add_argument("--workspace", type=Path, help="Resume this campaign workspace without resetting its session/aggregate ledger")
    args = parser.parse_args()
    gate_self_test()
    if not args.run_local:
        print("PASS external gate self-test; no inference (pass --run-local to run the local campaign)")
        return
    tags = local_request("GET", "/api/tags")
    models = {m["name"]: m for m in tags["models"]}
    preflight = {}
    for name in ALLOWED:
        model = models[name]
        assert model["size"] > 0 and model["details"]["format"] == "gguf"
        assert not model.get("remote_model") and not model.get("remote_host")
        show = local_request("POST", "/api/show", {"model": name})
        assert "tools" in show["capabilities"]
        preflight[name] = {"digest": model["digest"], "size": model["size"], "capabilities": show["capabilities"]}
    assert ALLOWED <= {m["id"] for m in local_request("GET", "/v1/models")["data"]}
    (ROOT / "build").mkdir(exist_ok=True)
    gate = Gate(str(ROOT / "build/sdk-live-campaign.sqlite"))
    if any(row["status"] != "returned" for row in gate.records()):
        raise RuntimeError("Campaign has unresolved reservations; inspect them before any further inference. No automatic retry.")
    first_id = len(gate.records())
    workspace = args.workspace or Path(tempfile.mkdtemp(prefix="nimagent-real-local-"))
    assert workspace.name.startswith("nimagent-real-local-") and workspace.is_relative_to(Path(tempfile.gettempdir()))
    env = os.environ.copy()
    for key in list(env):
        if key.endswith("API_KEY") or key.startswith("NIMAGENT_COSTS_"): env.pop(key)
    forwarded = []

    class Proxy(http.server.BaseHTTPRequestHandler):
        def log_message(self, *_): pass
        def do_POST(self):
            key = None
            conn = None
            try:
                assert self.path in ["/api/chat", "/v1/chat/completions"]
                length = int(self.headers["Content-Length"])
                assert 0 < length <= 8192
                raw = self.rfile.read(length)
                body = json.loads(raw)
                assert body["model"] in ALLOWED and body.get("stream", False) is False
                output = body.get("options", {}).get("num_predict") if self.path == "/api/chat" else body.get("max_tokens")
                assert type(output) is int and 0 < output <= 128
                if self.path == "/api/chat": assert body["options"]["num_ctx"] <= 4096
                # Recheck local identity before every inference. Never authorize cloud aliases.
                current = {m["name"]: m for m in local_request("GET", "/api/tags")["models"]}[body["model"]]
                assert current["digest"] == preflight[body["model"]]["digest"]
                assert not current.get("remote_model") and not current.get("remote_host")
                digest = hashlib.sha1(raw).hexdigest().upper()
                key = gate.reserve(self.path, body["model"], digest, length, output, 0.0)
                conn = http.client.HTTPConnection("127.0.0.1", 11434, timeout=65)
                conn.request("POST", self.path, body=raw, headers={"Content-Type": "application/json"})
                response = conn.getresponse()
                reply = response.read()
                parsed = json.loads(reply)
                usage = parsed.get("usage")
                if usage is None and "eval_count" in parsed:
                    usage = {"prompt_tokens": parsed.get("prompt_eval_count"), "completion_tokens": parsed.get("eval_count"), "cached_input_tokens": parsed.get("prompt_eval_cached_count")}
                gate.finish(key, "returned", response.status, usage)
                forwarded.append({"id": key, "tools_received": [m["content"] for m in body["messages"] if m["role"] == "tool"]})
                self.send_response(response.status)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(reply)))
                self.end_headers()
                self.wfile.write(reply)  # Unmodified real-model response.
            except Exception:
                if key is not None: gate.finish(key, "unknown", 0, None)
                self.send_response(502)
                self.end_headers()
            finally:
                if conn: conn.close()

    proxy = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Proxy)
    threading.Thread(target=proxy.serve_forever, daemon=True).start()
    env["NIMAGENT_LOCAL_CAMPAIGN_URL"] = f"http://127.0.0.1:{proxy.server_port}"
    env["NIMAGENT_LOCAL_CAMPAIGN_DATA"] = str(workspace / "session")
    env["NIMAGENT_LOCAL_CAMPAIGN_CAPTURE"] = str(workspace / "exchanges.jsonl")
    evidence = {"preflight": preflight, "version": local_request("GET", "/api/version"),
                "workspace": str(workspace), "real_backends": 1, "real_protocols": 2,
                "remote_providers": "not configured", "price_basis": "local GGUF inference, no external API fee; hardware time not priced",
                "caps": {"aggregate_usd": 1, "inference_posts": 20, "input_bytes": 8192, "output_tokens": 128, "sdk_retries": 0}}
    try:
        packages = workspace / "packages"
        if not list((packages / "pkgs2").glob("nimagent-*/nimagent.nim")):
            run(["nimble", f"--nimbleDir:{packages}", "-y", "install"], ROOT, env)
        consumer = workspace / "consumer"
        consumer.mkdir(exist_ok=True)
        shutil.copy2(ROOT / "tests/consumers/sdk_live/main.nim", consumer / "main.nim")
        binary = consumer / "local-agent"
        run(["nim", "c", "--hints:off", f"--nimblePath:{packages / 'pkgs2'}", "--nimcache:cache", f"-o:{binary}", "main.nim"], consumer, env)
        stages = []
        for mode in ["seed", "resume"]:
            output = run([str(binary), mode], consumer, env)
            line = next(line for line in output.splitlines() if line.startswith("CAMPAIGN "))
            stages.append(json.loads(line[len("CAMPAIGN "):]))
        evidence["stages"] = stages
        assert stages[0]["session_id"] == stages[1]["session_id"]
        assert stages[1]["reserved_before"] == stages[0]["reserved_after"]
        assert any("42" in row["tools_received"] for row in forwarded)
        evidence["result"] = "PASS"
    except Exception as error:
        evidence["result"] = "incomplete"
        evidence["failure"] = str(error).strip().splitlines()[-1][:1000]
        raise
    finally:
        proxy.shutdown()
        rows = gate.records()
        captures = [json.loads(line) for line in (workspace / "exchanges.jsonl").read_text().splitlines()] if (workspace / "exchanges.jsonl").exists() else []
        for capture in captures:
            capture["request_sha1"] = hashlib.sha1(capture["requestBody"].encode()).hexdigest().upper()
            capture.pop("requestBody"); capture.pop("responseBody")
        evidence.update({"attempts": rows, "current_attempts": rows[first_id:], "aggregate_attempts": len(rows), "captures": captures,
            "reserved_usd": sum(row["reserved_usd"] for row in rows), "api_fees_usd": 0,
            "unresolved": sum(row["status"] != "returned" for row in rows), "forwarded": forwarded})
        report = ROOT / "build/local-campaign-evidence.json"
        report.write_text(json.dumps(evidence, indent=2) + "\n")
        print("Campaign evidence:", report, flush=True)
    print("PASS real local campaign:", len(evidence["attempts"]), "inference POST; external API fees 0 USD")


if __name__ == "__main__":
    main()

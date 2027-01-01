"""Exercise the companion through a real agent, private vault and synthetic HTTP providers."""
from contextlib import ExitStack
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import secrets
import socket
import subprocess
import sys
import tempfile
import threading
import time
from remote_acceptance import ROOT, SUFFIX, CONTROL, TRACE, api, process

FAMILIES = ["openai", "allmodels", "anthropic", "gemini", "ollama", "lmstudio", "llamacpp"]
RELAY = "NIMAGENT_RELAY_TOKEN"
MASTER = "NIMAGENT_RELAY_MASTER_KEY"


def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def exercise(root, agent, controller):
    sent = []
    secret = "canary-" + secrets.token_hex()
    class Provider(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_POST(self):
            body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            family = self.path.split("/")[1]
            header = {"gemini": "x-goog-api-key", "anthropic": "x-api-key"}.get(family, "authorization")
            if family == "local":
                assert not self.headers.get("authorization")
                assert body["model"] in ("llama3.2", "qwen3:8b")
                if sent:
                    assert "Answer" in json.dumps(body), "history missing on return"
            else:
                assert self.headers[header] == (("Bearer " if header == "authorization" else "") + secret)
            assert secret not in json.dumps(body)
            assert "Hello" in json.dumps(body)
            sent.append(family)
            answer = "Answer " + family
            if family == "anthropic":
                reply = dict(type="message", role="assistant", content=[dict(type="text", text=answer)],
                             stop_reason="end_turn", usage=dict(input_tokens=2, output_tokens=3))
            elif family == "gemini":
                reply = dict(candidates=[dict(content=dict(role="model", parts=[dict(text=answer)]),
                                              finishReason="STOP")])
            elif family in ("local", "ollama"):
                reply = dict(done=True, message=dict(role="assistant", content=answer),
                             eval_count=3, prompt_eval_count=2)
            else:
                if family == "allmodels":
                    assert body["provider"]["zdr"]
                reply = dict(choices=[dict(message=dict(role="assistant", content=answer), finish_reason="stop")],
                             usage=dict(prompt_tokens=2, completion_tokens=3, total_tokens=5))
            stream = family == "local" and body.get("stream")
            if stream:
                delta = dict(choices=[dict(delta=dict(role="assistant", content=answer), finish_reason="stop")])
                data = ("data: " + json.dumps(delta) + "\n\ndata: [DONE]\n\n").encode()
            else:
                data = json.dumps(reply).encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream" if stream else "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

    with ExitStack() as stack:
        provider = stack.enter_context(ThreadingHTTPServer(("127.0.0.1", 0), Provider))
        threading.Thread(target=provider.serve_forever, daemon=True).start()
        stack.callback(provider.shutdown)
        providers = []
        for family in FAMILIES:
            path = {"anthropic": "v1/messages", "ollama": "api/chat",
                    "gemini": "v1beta/models/atelier:generateContent"}.get(family, "v1/chat/completions")
            providers.append(dict(name=family, family=family, keyName="test-" + family,
                                  model="second" if family == "ollama" else "atelier",
                                  destination=f"http://127.0.0.1:{provider.server_port}/{family}/{path}",
                                  allowLoopbackHttp=True))
        providers.append(dict(name="tiny", family="openai", model="tiny", maxTokens=8, contextTokens=16,
                              destination=providers[0]["destination"], allowLoopbackHttp=True))
        vault = root / "vault"
        vault.mkdir(mode=0o700)
        control, trace, relay = free_port(), free_port(), free_port()
        config = dict(id="agent", control=dict(transport="http", port=control,
                                               addresses=["http://127.0.0.1:" + str(free_port())]),
                      telemetry=dict(transport="socket", port=trace),
                      relay=dict(port=relay, vault=str(vault), providers=providers))
        fleet = root / "relay.json"
        fleet.write_text(json.dumps(dict(agents=[config])), encoding="utf-8")
        env = {**os.environ, CONTROL: secrets.token_hex(), TRACE: secrets.token_hex(), RELAY: secrets.token_hex()}
        env["NIMAGENT_RELAY_ADDRESS"] = f"http://127.0.0.1:{relay}"
        env["OLLAMA_HOST"] = f"http://127.0.0.1:{provider.server_port}/local"
        env.pop("OLLAMA_API_KEY", None)
        env.pop("NIMAGENT_FAST_MODEL", None)
        env.pop("NIMAGENT_DEEP_MODEL", None)
        env.pop(MASTER, None)
        operator = dict(env)
        operator[MASTER] = secrets.token_hex()
        proc = stack.enter_context(process([controller, fleet], operator))
        url, token = proc.readline().strip(), proc.readline().strip()
        assert url.startswith("http://127.0.0.1:")
        def call(action, payload=None):
            data = api(url, token, action, "agent-control", payload)
            assert secret not in json.dumps(data)
            return data
        net = call("network")
        assert net["direction"] == "agent"
        for address in reversed(net["addresses"]):
            assert call("configure", dict(address=address, direction="agent"))["address"] == address
        assert not call("relay-info")["active"]
        child = subprocess.Popen([agent], env=env, cwd=root, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                 stderr=subprocess.STDOUT, text=True)
        try:
            child.stdin.write(f"1\nhttp://127.0.0.1:{control}\n1\n127.0.0.1:{trace}\n")
            child.stdin.close()
            child.stdin = None
            hello = call("connect")
            assert hello["inventory"]["provider"] == "Ollama"
            assert hello["inventory"]["profile"] == ""
            assert len(hello["inventory"]["choices"]) == 2
            conn = hello["connection"]
            step = 0
            def command(kind, **fields):
                nonlocal step
                step += 1
                frame = dict(version=1, session=hello["session"], connection=conn, request=step, kind=kind, **fields)
                assert call("submit", dict(connection=conn, frame=frame))["kind"] == "ack"
                for _ in range(120):
                    response = call("poll", dict(connection=conn, after=0))
                    if response["activeRequest"] == 0:
                        return response["lastReceipt"]
                    time.sleep(.025)
                raise AssertionError("Missing completion")
            assert command("control", control="trace-folder", text="Diagnostics")["status"] == "returned"
            assert command("turn", text="Hello from agent")["text"] == "Answer local"
            assert command("control", control="model-choice", text="analyse")["status"] == "returned"
            assert command("control", control="inference", text="console/openai")["status"] == "exception"
            for family in FAMILIES:
                saved = call("relay-store", dict(name=family, secret=secret))
                assert not saved["active"]
                call("relay-prepare", dict(name=family))
                assert command("control", control="inference", text="console/" + family)["status"] == "returned"
                call("relay-enable", dict(name=family))
                receipt = command("turn", text="Hello")
                assert receipt.get("text") == "Answer " + family, (family, receipt["status"], sent)
                call("relay-stop")
            assert sent == ["local", *FAMILIES]
            assert command("control", control="inference", text="agent")["status"] == "returned"
            state = call("poll", dict(connection=conn, after=0))
            assert state["inventory"]["model"] == "qwen3:8b"
            assert command("turn", text="Hello again")["text"] == "Answer local"
            assert sent == ["local", *FAMILIES, "local"]
            assert len(list(vault.glob("*.nae"))) == len(FAMILIES)
            events = api(url, token, "read", "agent-trace", {"after": 0})
            assert events["records"] and secret not in json.dumps(events)
            assert command("control", control="backup-folder", text="Archives")["status"] == "returned"
            assert command("control", control="backup-now", text="")["status"] == "returned"
            assert list(root.rglob("COMPLETE")) and list(root.rglob("*.jsonl"))
            for path in [*vault.glob("*"), *(root/"build").rglob("*")]:
                if path.is_file():
                    assert secret.encode() not in path.read_bytes()
            call("disconnect", dict(connection=conn))
            chromium = os.getenv("NIMAGENT_TEST_CHROMIUM")
            if chromium:
                from playwright.sync_api import sync_playwright
                with sync_playwright() as pw:
                    browser = pw.chromium.launch(executable_path=chromium)
                    page = browser.new_page()
                    page.set_default_timeout(10000)
                    failures = []
                    page.on("pageerror", lambda exc: failures.append(str(exc)))
                    page.on("dialog", lambda dialog: dialog.accept())
                    page.goto(url)
                    page.fill("#token", token)
                    page.click("#loginBtn")
                    page.click("#cards button:has-text('Connexions')")
                    page.wait_for_selector("#networkRows section:nth-child(2) select")
                    page.click("#closeNetwork")
                    page.click("#cards button.primary:enabled")
                    page.locator("#relayBox").wait_for()
                    page.fill("#relayKey", secret)
                    page.click("#storeKey")
                    page.wait_for_selector("#relayStatus:has-text('enregistrée')")
                    assert page.input_value("#relayKey") == ""
                    page.click("#enableRelay")
                    page.wait_for_selector("#relayState:has-text('Actif')")
                    page.click("#stopRelay")
                    page.wait_for_selector("#relayState:has-text('Désactivé')")
                    page.click("#controlTab")
                    page.wait_for_selector("#activeInference:has-text('qwen3:8b')")
                    page.select_option("#inferenceSource", "console")
                    page.select_option("#inferenceProvider", "openai")
                    page.select_option("#inferenceModel", "openai")
                    page.click("#applyInference")
                    page.wait_for_selector("#activeInference:has-text('Console · openai · atelier')")
                    page.fill("#instruction", "Hello")
                    page.click("#turn")
                    page.wait_for_selector("#conversation:has-text('Answer openai')")
                    assert secret not in page.locator("#conversation").inner_text()
                    page.select_option("#inferenceModel", "tiny")
                    page.click("#applyInference")
                    page.wait_for_selector("#panelNotice:has-text('refusé')")
                    assert call("relay-info")["active"] == "openai"
                    page.select_option("#inferenceProvider", "ollama")
                    page.click("#applyInference")
                    page.wait_for_selector("#activeInference:has-text('Console · ollama · second')")
                    page.fill("#instruction", "Hello again")
                    page.click("#turn")
                    page.wait_for_selector("#conversation:has-text('Answer ollama')")
                    page.click("#testTab")
                    page.select_option("#inferenceSource", "agent")
                    assert page.input_value("#inferenceModel") == "analyse"
                    page.select_option("#inferenceModel", "rapide")
                    page.click("#applyInference")
                    page.wait_for_selector("#activeInference:has-text('Agent · Ollama · llama3.2')")
                    page.click("#controlTab")
                    page.fill("#instruction", "Hello back")
                    page.click("#turn")
                    page.wait_for_selector("#conversation:has-text('Answer local')")
                    assert sent[-3:] == ["openai", "ollama", "local"]
                    page.click("#overviewBtn")
                    page.wait_for_selector("#relayState:has-text('Désactivé')")
                    page.click("#disconnectBtn")
                    assert not failures, failures
                    browser.close()
        finally:
            child.terminate()
            output = child.communicate(timeout=10)[0]
            assert secret not in output
            assert child.returncode == -15 or os.name == "nt"
    print("PASS agent/console round trips, 7 provider profiles, independent tokens, encrypted vault, journal, telemetry and session copy")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="relay-sdk-") as directory:
        root = Path(directory).resolve()
        target = root / "binaries"
        subprocess.run([sys.executable, ROOT/"scripts/build_agent.py", ROOT/"examples/remote/workshop.nim",
                        "--out-dir", target, "--define=switchable", "--setup"], cwd=ROOT, timeout=300, check=True)
        exercise(root, target/("workshop"+SUFFIX), target/("workshop.console"+SUFFIX))

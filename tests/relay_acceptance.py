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
import urllib.error
from remote_acceptance import ROOT, SUFFIX, CONTROL, TRACE, api, process

FAMILIES = ["openai", "allmodels", "anthropic", "gemini", "ollama", "lmstudio", "llamacpp"]
RELAY = "NIMAGENT_RELAY_TOKEN"
MASTER = "NIMAGENT_RELAY_MASTER_KEY"


def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def terminal_check(controller, target, env, token="", secret=""):
    """Drive the installed companion through a real PTY. Secrets never enter argv."""
    import pty
    import select
    master, slave = pty.openpty()
    proc = subprocess.Popen([controller, "--tui", target], env=env, stdin=slave, stdout=slave,
                            stderr=slave, close_fds=True)
    os.close(slave)
    data = bytearray()
    position = 0

    def until(text):
        nonlocal position
        expected = text.encode()
        limit = time.monotonic() + 15
        while expected not in data[position:]:
            if time.monotonic() >= limit:
                raise AssertionError("Missing terminal prompt " + text)
            if select.select([master], [], [], .2)[0]:
                data.extend(os.read(master, 16384))
        position = data.index(expected, position) + len(expected)

    def send(text):
        os.write(master, (text + "\n").encode())
    try:
        if token:
            until("Secure input (hidden")
            send(token)
        until("Agent · Entrée pour revenir > ")
        if not token:
            send("")
        else:
            send("1")
            until("Console > ")
            send("d")
            until("Thème · Entrée pour revenir > ")
            send("2")
            until("Console > ")
            send("a")
            until("Outils · ")
            until("Console > ")
            send("p")
            until("[R] Restaurer > ")
            send("m")
            until("Affichage · Entrée pour revenir > ")
            send("1")
            until("Événements récents · 1 à 100 > ")
            send("5")
            until("Répétitions du plan · 1 à 10 > ")
            send("1")
            until("Température · vide pour le défaut du modèle > ")
            send("0.3")
            for _ in range(4):
                until("vide pour le défaut du modèle > ")
                send("")
            until("Console > ")
            send("p")
            until("[R] Restaurer > ")
            send("s")
            until("Réglages TUI enregistrés.")
            until("Console > ")
            send("+")
            until("relais fixe > ")
            send("a")
            until("Nom du profil > ")
            send("term")
            until("Fournisseur et destination")
            send("8")  # Seven SDK destinations, then the fixture's OpenAI endpoint.
            until("Identifiant du modèle > ")
            send("terminal-model")
            until("2048 par défaut > ")
            send("")
            until("8192 par défaut > ")
            send("")
            until("Ajouter une clé ? oui/non > ")
            send("oui")
            until("Nom de clé")
            send("key-terminal")
            until("Secure input (hidden")
            send(secret)
            until("Profil créé.")
            until("Console > ")
            send("i")
            until("Console · term")
            until("Inférence · Entrée pour revenir > ")
            import re
            number = re.search(rb"(\d+)  Console .*? term ", data.split(b"Console > ")[-1])
            assert number
            send(number.group(1).decode())
            until("au prochain tour ? oui/non > ")
            send("oui")
            until("console/term")
            until("Console > ")
            send("r")
            until("Run · Entrée pour revenir > ")
            send("Hello terminal")
            until("Answer openai")
            until("Télémétrie")
            until("Run · Entrée pour revenir > ")
            send("Hello slow turn")
            until("/intervenir suivi")
            send("/intervenir Hello correction")
            until("nouveau tour avec cette correction ? oui/non > ")
            send("oui")
            until("Answer openai")
            until("Run · Entrée pour revenir > ")
            send("")
            until("Console > ")
            send("t")
            until("Tour 1 > ")
            send("Hello calibration")
            until("Tour 2 > ")
            send("Hello next step")
            until("Tour 3 > ")
            send("")
            until("lancer le test ? oui/non > ")
            send("oui")
            until("Answer openai")
            until("Answer openai")
            until("Console > ")
            send("p")
            until("[R] Restaurer > ")
            send("r")
            until("Réglages TUI restaurés")
            until("Console > ")
            send("q")
        assert proc.wait(timeout=10) == 0
    finally:
        if proc.poll() is None:
            proc.terminate()
            proc.wait(timeout=5)
        os.close(master)
        assert not any(value and value.encode() in data for value in (token, secret))
    print("PASS console terminal", "attached" if token else "standalone")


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
            if family == "openai" and "Hello slow turn" in json.dumps(body["messages"][-1]):
                time.sleep(1)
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
        env.pop("NIMAGENT_RELAY_VAULT", None)
        operator = dict(env, XDG_CONFIG_HOME=str(root / "config"))
        initial_fleet = fleet.read_bytes()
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
            assert not call("status")["occupied"]
            hello = call("connect")
            assert call("status")["occupied"]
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
            assert not call("status")["occupied"]
            def refused(action, payload):
                try:
                    call(action, payload)
                except urllib.error.HTTPError as error:
                    assert error.code == 400 and secret.encode() not in error.read()
                    return
                raise AssertionError("Unexpected enrollment")
            new = dict(name="fresh", keyName="new-key", family="openai", model="live",
                       origin="fleet/openai", secret=secret)
            for invalid in [dict(destination="http://127.0.0.1:12/api/chat"), dict(family="free"),
                            dict(keyName="test-openai"), dict(name="openai"), dict(contextTokens=5),
                            dict(origin="fleet/anthropic"), dict(name="../outside"), dict(secret="")]:
                refused("relay-create", {**new, **invalid})
            assert not list(vault.glob("*.json"))
            refused("preferences-save", dict(frontend="gui", values=dict(secret=secret)))
            refused("preferences-save", dict(frontend="gui", values=dict(sampling=dict(temperature=15))))
            assert not call("preferences-load", {"frontend":"desktop"})["saved"]
            options = {"view":"json", "repeat":2, "onMismatch":"stop"}
            call("preferences-save", {"frontend":"desktop", "values":options})
            assert not call("preferences-load", {"frontend":"gui"})["saved"]
            assert not call("preferences-load", {"frontend":"tui"})["saved"]
            before = len(sent)
            created = call("relay-create", new)
            assert not created["active"] and created["providers"][-1]["stored"]
            assert len(sent) == before
            refused("relay-create",new)
            call("relay-enable",dict(name="fresh"))
            call("relay-stop")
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
                    page.click("#newProfile")
                    page.fill("#profileName", "studio")
                    page.select_option("#profileFamily", "openai")
                    page.select_option("#profileOrigin", "fleet/openai")
                    page.fill("#profileModel", "atelier-live")
                    page.fill("#profileSecret", secret)
                    page.click("#createProfile")
                    page.wait_for_selector("#relayStatus:has-text('Profil créé')")
                    assert page.input_value("#profileSecret") == ""
                    assert page.input_value("#relayProfile") == "studio"
                    assert not call("relay-info")["active"]
                    page.click("#controlTab")
                    page.wait_for_selector("#activeInference:has-text('qwen3:8b')")
                    page.select_option("#inferenceSource", "console")
                    page.select_option("#inferenceProvider", "openai")
                    page.select_option("#inferenceModel", "studio")
                    page.click("#applyInference")
                    page.wait_for_selector("#activeInference:has-text('Console · openai · atelier-live')")
                    page.fill("#instruction", "Hello")
                    page.click("#turn")
                    page.wait_for_selector("#conversation:has-text('Answer openai')")
                    assert secret not in page.locator("#conversation").inner_text()
                    page.select_option("#inferenceModel", "tiny")
                    page.click("#applyInference")
                    page.wait_for_selector("#panelNotice:has-text('refusé')")
                    assert call("relay-info")["active"] == "studio"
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
                    page.click("#preferences summary")
                    page.fill("#sample-temperature","0.4")
                    page.select_option("#view","summary")
                    page.click("#savePreferences")
                    page.wait_for_selector("#preferenceStatus:has-text('enregistrés')")
                    page.fill("#sample-temperature","0.1")
                    page.select_option("#view","timeline")
                    page.click("#loadPreferences")
                    page.wait_for_selector("#preferenceStatus:has-text('restaurés')")
                    assert page.input_value("#sample-temperature") == "0.4"
                    assert page.input_value("#view") == "summary"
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
            if os.name == "posix":
                terminal_check(controller, url, operator, token, secret)
                assert sent[-3:] == ["openai"] * 3
                saved = call("preferences-load",dict(frontend="tui"))["values"]
                assert saved == dict(view="timeline", rows=5, repeat=1, sampling={"temperature": 0.3})
                if chromium:
                    assert call("preferences-load",dict(frontend="gui"))["values"]["view"] == "summary"
            assert call("preferences-load", {"frontend":"desktop"})["values"] == options
            assert fleet.read_bytes() == initial_fleet
            events = api(url, token, "read", "agent-trace", {"after": 0})
            assert secret not in json.dumps(events)
            for path in root.rglob("*"):
                if path.is_file() and agent.parent not in path.parents:
                    assert secret.encode() not in path.read_bytes()
        finally:
            child.terminate()
            output = child.communicate(timeout=10)[0]
            assert secret not in output
            assert child.returncode == -15 or os.name == "nt"
    with process([controller, fleet], operator) as restored:
        restored_url, restored_token = restored.readline().strip(), restored.readline().strip()
        assert api(restored_url, restored_token, "relay-enable", "agent-control", {"name":"fresh"})["active"] == "fresh"
        if os.name == "posix":
            assert api(restored_url, restored_token, "preferences-load", "agent-control", {"frontend":"tui"})["saved"]
    if os.name == "posix":
        terminal_check(controller, fleet, operator)
    config["relay"] = dict(port=relay)
    empty = root / "empty.json"
    empty.write_text(json.dumps(dict(agents=[config])))
    with process([controller, empty], env) as temporary:
        url, token = temporary.readline().strip(), temporary.readline().strip()
        session = api(url, token, "relay-create", "agent-control", {**new,"origin":"sdk"})
        assert not session["persistent"] and session["providers"][0]["stored"]
        assert api(url, token, "relay-enable", "agent-control", {"name":"fresh"})["active"] == "fresh"
    with process([controller, empty], env) as restarted:
        url, token = restarted.readline().strip(), restarted.readline().strip()
        assert not api(url,token,"relay-info","agent-control")["providers"]
    print("PASS live enrollment, unchanged fleet, vault recovery, ephemeral mode and per-interface preferences")
    print("PASS agent/console round trips, 7 provider profiles, independent tokens, encrypted vault, journal, telemetry and session copy")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="relay-sdk-") as directory:
        root = Path(directory).resolve()
        target = root / "binaries"
        subprocess.run([sys.executable, ROOT/"scripts/build_agent.py", ROOT/"examples/remote/workshop.nim",
                        "--out-dir", target, "--define=switchable", "--setup"], cwd=ROOT, timeout=300, check=True)
        exercise(root, target/("workshop"+SUFFIX), target/("workshop.console"+SUFFIX))

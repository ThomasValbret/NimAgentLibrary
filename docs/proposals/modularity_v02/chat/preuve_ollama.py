"""Deux questions publiques via le binaire, relayées à un modèle Ollama déjà installé."""
from http.client import HTTPConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory
import json
import os
import subprocess
import sys
import threading

binary = Path(sys.argv[1]).resolve()
model = os.getenv("CHAT_OLLAMA_MODEL", "llama3.2:latest")
local = HTTPConnection("127.0.0.1", 11434, timeout=5)
local.request("GET", "/api/tags")
installed = json.load(local.getresponse())["models"]
local.close()
item = next((m for m in installed if m["name"] == model), None)
if item is None:
    sys.exit(f"Modèle absent : {model}. Aucun téléchargement.")
print("Modèle local", model, item["digest"])
turns = []
class Relay(BaseHTTPRequestHandler):
    def do_POST(self):
        if self.path != "/api/chat":
            self.send_error(400)
            return
        raw = self.rfile.read(int(self.headers["Content-Length"]))
        request = json.loads(raw)
        assert request["model"] == model
        upstream = HTTPConnection("127.0.0.1", 11434, timeout=90)
        try:
            upstream.request("POST", "/api/chat", raw, {"Content-Type": "application/json"})
            resp = upstream.getresponse()
            payload = resp.read()
            turns.append((request, resp.status, json.loads(payload)))
            self.send_response(resp.status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
        finally:
            upstream.close()

    def log_message(self, *args):
        pass

with ThreadingHTTPServer(("127.0.0.1", 0), Relay) as server, TemporaryDirectory() as folder:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    env = dict(os.environ, CHAT_OLLAMA_PORT=str(server.server_port), CHAT_OLLAMA_MODEL=model)
    prompts = ["Écris uniquement le mot VIOLET731.", "Combien font deux plus deux ?"]
    for n, prompt in enumerate(prompts):
        proc = subprocess.run([binary, "--prompt", prompt], cwd=folder, env=env, text=True,
                              capture_output=True, timeout=100)
        assert proc.returncode == 0, (proc.stdout, proc.stderr)
        assert len(turns) == n + 1
        request, status, response = turns[n]
        assert status == 200 and response["done"]
        text = response["message"]["content"].strip()
        assert text and text in proc.stdout, (text, proc.stdout)
        messages = request["messages"]
        assert [m["role"] for m in messages] == ["system", "user"], messages
        assert messages[-1]["content"] == prompt, messages
        assert not request.get("tools") and not request.get("context")
        print(json.dumps({"tour": n+1, "messages": messages, "réponse": text, "HTTP": status}, ensure_ascii=False))
    assert turns[0][0]["messages"][0] == turns[1][0]["messages"][0]
    assert "VIOLET731" not in json.dumps(turns[1][0])
    assert not list(Path(folder).iterdir())
    server.shutdown()
    print("2 POST natifs, deux réponses affichées, aucun historique inter-tours, répertoire de lancement vide.")

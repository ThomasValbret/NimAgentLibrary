"""Replay protocol turns through an installed Nim client and observe the actual HTTP bodies."""
import argparse
import json
import subprocess
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


def text(value):
    return {"type": "text", "text": value}


class Wire(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.requests = []
        self.responses = []

        class Handler(BaseHTTPRequestHandler):
            def do_POST(handler):
                body = handler.rfile.read(int(handler.headers["Content-Length"]))
                self.requests.append((handler.path, json.loads(body)))
                if not self.responses:
                    handler.send_error(400, "Unexpected POST")
                    return
                mime, payload = self.responses.pop(0)
                handler.send_response(200)
                handler.send_header("Content-Type", mime)
                handler.send_header("Content-Length", str(len(payload)))
                handler.end_headers()
                handler.wfile.write(payload)

            def log_message(handler, *args):
                pass

        server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.addCleanup(server.server_close)
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        self.addCleanup(worker.join)
        self.addCleanup(server.shutdown)
        self.endpoint = f"http://127.0.0.1:{server.server_port}"

    def client(self, provider, mode, store, operation):
        run = subprocess.run([CLIENT, provider, mode, self.endpoint, self.root / store, operation],
                             text=True, capture_output=True, timeout=20)
        self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
        if operation not in ("ambiguous", "legacy"):
            return json.loads(run.stdout.splitlines()[-1])

    def reply(self, body):
        self.responses.append(("application/json", json.dumps(body).encode()))

    def gemini(self, mode, parts, finish):
        content = {"parts": parts}
        if mode == "react":
            self.reply({"candidates": [{"content": content, "finishReason": finish}]})
        else:
            # The last event has usage only. It must not erase the finish reason.
            events = [{"candidates": [{"content": content}]},
                      {"candidates": [{"finishReason": finish}]},
                      {"usageMetadata": {"totalTokenCount": 5}}]
            payload = "".join(f"data: {json.dumps(e)}\n\n" for e in events)
            self.responses.append(("text/event-stream", payload.encode()))

    def test_gemini(self):
        call = {"functionCall": {"name": "record", "args": {}}}
        for mode in ("react", "stream"):
            for truncated in (False, True):
                with self.subTest(mode=mode, truncated=truncated):
                    self.requests.clear()
                    self.gemini(mode, [{"text": "First"}, call], "MAX_TOKENS" if truncated else "STOP")
                    if not truncated:
                        self.gemini(mode, [{"text": "Finished"}], "STOP")
                    out = self.client("gemini", mode, f"{mode}-{truncated}", "Record")
                    self.assertEqual(out["status"], "rsPartial" if truncated else "rsCompleted", out)
                    if truncated:
                        self.assertEqual(out["code"], "output_truncated")
                    self.assertEqual(out["text"], "First" if truncated else "Finished")
                    self.assertEqual(out["executions"], 0 if truncated else 1)
                    self.assertEqual(len(self.requests), 1 if truncated else 2)
                    for path, body in self.requests:
                        self.assertEqual(":streamGenerateContent" in path, mode == "stream")
                        self.assertIn("record", [d["name"] for d in body["tools"][0]["functionDeclarations"]])
                    if not truncated:
                        history = self.requests[-1][1]["contents"]
                        self.assertEqual(history[-2], {"role": "model", "parts": [{"text": "First"}, call]})
                        response = history[-1]["parts"][0]["functionResponse"]
                        self.assertEqual(response["name"], "record")
                        self.assertEqual(response["response"]["content"], "observed")
            self.requests.clear()
            self.client("gemini", mode, mode, "ambiguous")
            out = self.client("gemini", mode, mode, "Resume")
            self.assertEqual(out["status"], "rsFailed", out)
            self.assertEqual(out["code"], "provider_error")
            self.assertIn("Unrepresentable tool arguments", out["message"])
            self.assertEqual(out["executions"], 0)
            self.assertEqual(self.requests, [])

    def test_mixed(self):
        image = {"type": "image", "source": {"type": "base64", "media_type": "image/png", "data": "AQID"}}
        before, after = text("Début"), text(" fin")
        tool = {"type": "tool_use", "id": "discarded", "name": "record", "input": {}}
        for mode in ("direct", "react"):
            with self.subTest(mode=mode):
                self.requests.clear()
                self.reply({"content": [before, image, tool, after], "stop_reason": "max_tokens"})
                first = self.client("anthropic", mode, mode, "Observe")
                self.assertEqual((first["status"], first["text"], first["executions"]),
                                 ("rsPartial", "Début fin", 0))
                self.reply({"content": [text("Done")], "stop_reason": "end_turn"})
                second = self.client("anthropic", mode, mode, "Resume")
                self.assertEqual((second["status"], second["text"], second["executions"]),
                                 ("rsCompleted", "Done", 0))
                self.assertEqual(len(self.requests), 2)
                self.assertEqual(self.requests[-1][1]["messages"], [
                    {"role": "user", "content": "Observe"},
                    {"role": "assistant", "content": [before, image, after]},
                    {"role": "user", "content": "Resume"}])

    def test_legacy(self):
        self.client("anthropic", "react", "legacy", "legacy")
        self.reply({"content": [text("OK")], "stop_reason": "end_turn"})
        out = self.client("anthropic", "react", "legacy", "Resume")
        self.assertEqual((out["status"], out["text"], out["executions"]), ("rsCompleted", "OK", 0))
        self.assertEqual(len(self.requests), 1)
        self.assertEqual(self.requests[0][1]["messages"][1],
                         {"role": "assistant", "content": "Earlier answer"})


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("client", type=Path)
    args, rest = parser.parse_known_args()
    CLIENT = args.client.resolve()
    unittest.main(argv=[__file__, *rest], verbosity=2)

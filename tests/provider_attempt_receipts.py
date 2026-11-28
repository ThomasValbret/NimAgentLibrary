"""Exercise installed SDK transport decisions. The server counts actual requests."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import subprocess
import sys
import threading
import time

binary, directory = map(Path, sys.argv[1:])
posts = []

class Fixture(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_POST(self):
        mode = self.path.split("/")[1]
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        posts.append((mode, body))
        count = sum(m == mode for m, _ in posts)
        if mode == "slow":
            time.sleep(1.2)
            return
        code = 503 if mode == "retry" and count == 1 else 200
        reply = {"choices": [{"index": 0, "message": {"role": "assistant", "content": "indexed"},
                              "finish_reason": "stop"}]}
        if mode != "no-usage":
            reply["usage"] = {"prompt_tokens": 7, "completion_tokens": 2,
                              "prompt_tokens_details": {"cached_tokens": 0}}
        data = json.dumps(reply).encode()
        if mode == "stream":
            frame = {"choices":[{"delta":{"content":"indexed"}, "finish_reason":"stop"}], "usage":reply["usage"]}
            data = ("data: " + json.dumps(frame) + "\n\ndata: [DONE]\n\n").encode()
        self.send_response(code)
        if mode == "stream":
            self.send_header("Content-Type", "text/event-stream")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *args):
        pass

with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    for mode, expected in [("retry", [503, 200]), ("refusal", [200, None]),
                           ("inference-limit", [200, None]), ("stream", [200]), ("slow", [None]), ("compact", [200]), ("no-usage", [200])]:
        endpoint = f"http://127.0.0.1:{server.server_port}/{mode}"
        data = json.loads(subprocess.check_output([binary, endpoint, mode, directory], text=True, timeout=15))
        rows = data["rows"]
        assert [r["httpCode"] for r in rows] == expected, rows
        assert len({r["attemptId"] for r in rows}) == len(rows)
        requests = [b for m, b in posts if m == mode]
        assert len(requests) == data["reserved"] == sum(r["reserved"] for r in rows)
        for row in rows:
            assert row["sessionId"] == mode and row["runId"] and row["actionId"]
            expected_event = "jekInferenceCompleted"
            if mode == "compact":
                expected_event = "jekCompactionCompleted"
            elif row["outcome"] in ("indeterminate", "not_sent"):
                expected_event = "jekInferenceFailed"
            assert row["actionEvent"] == expected_event, row
            if row["httpCode"] == 200 and mode != "no-usage":
                assert row["usage"] == {"ucInput": 7, "ucOutput": 2, "ucCache": 0}, row
            else:
                assert row["usage"] is None, row
        if mode == "retry":
            assert len(requests) == 2 and [r["retry"] for r in rows] == [0, 1]
            assert rows[1]["reservationId"] == rows[0]["reservationId"] + "#r1"
        if mode == "slow":
            assert len(requests) == 1 and rows[0]["outcome"] == "indeterminate"
        if mode in ("refusal", "inference-limit"):
            assert rows[1]["source"] == ("http_transport" if mode == "refusal" else "inference_reservation")
            assert len(requests) == 1 and rows[1]["outcome"] == "not_sent" and not rows[1]["reserved"]
        if mode == "compact":
            assert rows[0]["purpose"] == "compaction" and "Record 1" in str(requests[0]["messages"])
        print(mode, len(requests), [(r["outcome"], r["usage"]) for r in rows])
    server.shutdown()

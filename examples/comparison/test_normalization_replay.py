"""No model. Byte oracle and source tree are fixed independently of the SDK editor."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile


def sha(data):
    return hashlib.sha256(data.encode()).hexdigest()


def qualify(worker):
    with tempfile.TemporaryDirectory(prefix="normalization-replay-") as tmp:
        seed = Path(tmp, "seed")
        seed.mkdir()
        file = seed / "settings.ini"
        old, new = "format=1\n", "format=2\n"
        file.write_text(old)
        def git(*args):
            return subprocess.check_output(["git", "-C", seed, *args], text=True).strip()
        git("init", "-q")
        git("add", "settings.ini")
        git("-c", "user.name=Fixture", "-c", "user.email=fixture@invalid", "commit", "-qm", "fixture")
        patch = "diff --git a/settings.ini b/settings.ini\n--- a/settings.ini\n+++ b/settings.ini\n@@ -1 +1 @@\n-format=1\n+format=2"
        call = dict(id="fixture", name="workEdit",
                    arguments=json.dumps(dict(path=file.name, expectedRevision=sha(old), patch=patch)))
        job = dict(base=git("rev-parse", "HEAD"), before=sha(old), after=sha(new),
                   objective="Set format to two", strategy="Patch")
        for kind, turn in (("structured", dict(role="Assistant", content="", toolCalls=[call])),
                           ("text", dict(role="Assistant", content=json.dumps(call), toolCalls=[]))):
            for mode in ("original", "normalized"):
                output = subprocess.check_output([worker, seed, tmp, mode], input=json.dumps(dict(job, turn=turn)), text=True)
                report = json.loads(output.splitlines()[-1])
                expected = new if kind == "structured" and mode == "normalized" else old
                assert report["final"] == sha(expected), report
                assert report["exact"] == (kind == "structured" and mode == "normalized"), report
                assert report["terminalEvents"] == report["editRequests"] == int(kind == "structured"), report
                assert report["realPosts"] == 0 and report["applied"] == report["exact"], report
                if kind == "structured" and mode == "normalized":
                    assert report["formatValid"] is True and report["applicable"] is True, report
                if kind == "structured" and mode == "original":
                    assert report["toolCode"] == "missing_trailing_newline", report
                print(json.dumps(dict(fixture=kind,mode=mode,**report)))
        assert file.read_text() == old


if __name__ == "__main__":
    qualify(sys.argv[1])

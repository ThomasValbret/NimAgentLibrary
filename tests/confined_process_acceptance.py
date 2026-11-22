"""Exercise the public gateway against the installed local Docker backend on Linux."""
import argparse
import base64
import json
import os
import subprocess
import tempfile
import time
from pathlib import Path

IMAGE = "nimlang/nim@sha256:e35e49da9bb8a5d4562f9c4f8afc1945c9cdeb525b2a9b3e76431d0556ac0c8f"


def qualify(gateway, root):
    src, dest, receipts = [root / sub for sub in ("src", "dest", "receipts")]
    for path in (src, dest, receipts):
        path.mkdir()
    src.chmod(0o755)
    dest.chmod(0o777)  # Disposable fixture owned by this test.
    (src / "fixture").write_text("readable")
    secret = root / "outside"
    secret.write_text("synthetic host-only marker")
    policy_path = root / "policy.json"
    policy = {
        "image": IMAGE, "workdir": "/src", "timeoutMs": 10000, "receiptDir": str(receipts),
        "mounts": [
            {"source": str(src), "target": "/src", "writable": False},
            {"source": str(dest), "target": "/results", "writable": True},
        ],
        "environment": ["EXPLICIT=passed"],
    }

    def call(argv, data=b"", **overrides):
        policy_path.write_text(json.dumps({**policy, **overrides}))
        cli = subprocess.run([gateway, policy_path, "--", *argv], input=data, check=True,
                             env={**os.environ, "NIMAGENT_TEST_SECRET": "synthetic-only"},
                             capture_output=True, timeout=40)
        result = json.loads(cli.stdout)
        return result

    def check(label, result, rc=0):
        assert result["status"] == "applied", (label, result)
        assert result["exitCode"] == rc and result["cleanupConfirmed"], (label, result)
        assert result["stages"] == ["requested", "available", "applied"]
        print(label, "PASS", flush=True)

    result = call(["sh", "-ec", '''
        test "$(cat /src/fixture)" = readable
        test "$EXPLICIT" = passed
        test -z "${NIMAGENT_TEST_SECRET+x}"
        test ! -e "$1"
        ! touch /src/denied
        ! touch /usr/denied
        echo ok > /results/result
        test "$(cat /results/result)" = ok
        test "$(ls /sys/class/net)" = lo
        ! grep -q '^eth' /proc/net/route
        cat
        printf err >&2
    ''', "probe", str(secret)], b'abc\xff')
    check("mounted files, writes, isolated network interfaces, environment and stdin", result)
    assert (dest / "result").read_text() == "ok\n" and not (src / "denied").exists()
    assert base64.b64decode(result["outputB64"]) == b"abc\xff" and result["output"] is None
    assert result["stderr"].endswith("err")

    # A connection to a local listener on the selected host address must fail.
    import socket
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        listener.listen(1)
        port = str(listener.getsockname()[1])
        result = call(["bash", "-c", '! (echo probe > "/dev/tcp/127.0.0.1/$1")', "probe", port])
        check("host listener unreachable", result)

    for code in (0, 1, 124, 125, 126, 127):
        check(f"candidate exit {code}", call(["sh", "-c", "exit " + str(code)]), code)

    result = call(["sh", "-c", "sleep 5"], timeoutMs=1200)
    check("deadline", result, None)
    assert result["timedOut"]
    result = call(["yes"], maxOutputBytes=8192)
    check("capture limit", result, None)
    assert result["outputLimitExceeded"] and len(base64.b64decode(result["outputB64"])) <= 8192

    result = call(["sh", "-ec", "(sleep 2; touch /results/late) </dev/null >/dev/null 2>&1 & echo done"])
    check("process with descendant", result)
    time.sleep(2.1)
    assert not (dest / "late").exists()

    before = set(receipts.iterdir())
    for tweak in ({"image": "nimlang/nim:latest"}, {"cpuMillis": 0},
                  {"mounts": [{"source": str(src), "target": "/proc", "writable": True}]}):
        result = call(["touch", "/results/unexpected"], **tweak)
        assert result["status"] == "failed" and result["exitCode"] is None
    sockpath = src / "socket"
    with socket.socket(socket.AF_UNIX) as sock:
        sock.bind(str(sockpath))
        result = call(["touch", "/results/unexpected"])
        assert result["status"] == "failed" and result["exitCode"] is None
    sockpath.unlink()
    result = call(["touch", "/results/unexpected"], image="nimagent-test@sha256:" + "0"*64)
    assert result["status"] == "unsupported" and not (dest / "unexpected").exists()
    assert set(receipts.iterdir()) == before
    print("unsupported or invalid compulsory policy prevented execution PASS", flush=True)

    # SIGKILL the host controller only after a candidate has begun. Use the
    # persisted operation identity for cleanup, then show that cleanup is idempotent.
    policy_path.write_text(json.dumps(policy))
    process = subprocess.Popen([gateway, policy_path, "--", "sh", "-ec",
        "touch /results/started; sleep 7; touch /results/after-interruption"],
        stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL)
    try:
        deadline = time.monotonic()+8
        while not (dest / "started").exists() and time.monotonic() < deadline:
            time.sleep(.05)
        assert (dest / "started").exists()
        process.kill()
        process.wait(timeout=3)
        pending, = [p for p in set(receipts.iterdir())-before if p.name.endswith(".intent.json")]
        operation_id = json.loads(pending.read_text())["operationId"]
        for _ in range(2):
            subprocess.run([gateway, "--reconcile", operation_id], check=True, timeout=10)
        assert not (dest / "after-interruption").exists()
        print("interrupted operation reconciled twice without replay PASS", flush=True)
    finally:
        if process.poll() is None:
            process.kill()
            process.wait(timeout=3)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("gateway", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="nimagent-confinement-check-") as temp:
        qualify(args.gateway.resolve(strict=True), Path(temp))

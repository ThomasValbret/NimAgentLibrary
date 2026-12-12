"""Run submitted Nim in an offline container. Expected values stay in this process."""
import argparse
import base64
import json
import os
import subprocess
import tempfile
import sys
from pathlib import Path

IMAGE = "nimlang/nim@sha256:e35e49da9bb8a5d4562f9c4f8afc1945c9cdeb525b2a9b3e76431d0556ac0c8f"
OUTPUT_LIMIT = 65536


def driver(spec):
    lines = ["import std/json", "import " + spec["module"],
             "for line in stdin.lines:", "  let q = parseJson(line)", '  case q["op"].getStr']
    for op, types in spec["functions"].items():
        fields = [f'q["args"][{i}].' + {"int":"getInt","string":"getStr"}[t] for i,t in enumerate(types)]
        lines.append(f'  of "{op}": echo $(%({op}(' + ", ".join(fields) + ")))")
    return "\n".join(lines + ["  else: quit(2)", ""])


def matches(output, cases):
    try:
        actual = [json.loads(line) for line in output.decode().splitlines()]
        expected = [case["expected"] for case in cases]
        return len(actual) == len(expected) and all(type(a) is type(b) and a == b for a,b in zip(actual,expected))
    except (UnicodeError, ValueError, RecursionError):
        return False


def confined(gateway, receipts, mounts, argv, data=b""):
    """Translate this task's resources into the SDK's public confinement contract."""
    policy = {
        "image": IMAGE, "mounts": [
            {"source": str(src), "target": target, "writable": False} for src,target in mounts
        ], "environment": ["HOME=/tmp"], "workdir": "/src" if mounts else "/tmp",
        "network": False, "timeoutMs": 35000, "memoryBytes": 512 * 1024 * 1024,
        "cpuMillis": 1000, "pids": 64, "maxOutputBytes": OUTPUT_LIMIT,
        "receiptDir": str(receipts)
    }
    receipts.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="nimagent-policy-") as tmp:
        path = Path(tmp) / "policy.json"
        path.write_text(json.dumps(policy))
        run = subprocess.run([str(gateway), str(path), "--", *argv], input=data,
                             stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=65)
        if run.returncode != 0:
            raise RuntimeError("SDK confinement gateway unavailable")
        record = json.loads(run.stdout)
        return record


def verify(workspace, spec, gateway, receipts, evidence=None):
    workspace = Path(workspace).resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="nimagent-oracle-") as directory:
        adapter = Path(directory) / "driver.nim"
        if spec is None:
            adapter.write_text('include "/src/test_public.nim"\necho "PUBLIC_CHECK_COMPLETED"\n')
            data = b""
        else:
            adapter.write_text(driver(spec))
            data = "".join(json.dumps({"op":c["op"],"args":c["args"]}) + "\n" for c in spec["cases"]).encode()
        adapter.chmod(0o644)
        run = confined(gateway, receipts, [(workspace,"/src"),(adapter,"/driver.nim")],
                       ["sh","-ec",'nim c --nimcache:/tmp/cache --out:/tmp/program --path:/src /driver.nim </dev/null >&2 && exec /tmp/program'], data)
        if evidence is not None:
            evidence["operationId"] = run.get("operationId","")
        if run["status"] != "applied" or type(run["exitCode"]) is not int:
            return 2
        if run["timedOut"] or run["outputLimitExceeded"]:
            return 2
        if run["exitCode"] != 0:
            return 1
        stdout = base64.b64decode(run["outputB64"],validate=True)
        if spec is None:
            return int(stdout.splitlines()[-1:] != [b"PUBLIC_CHECK_COMPLETED"])
        return int(not matches(stdout, spec["cases"]))


def preflight(gateway, receipts):
    run = confined(gateway, receipts, [],
                   ["sh","-ec",'test -z "${NIMAGENT_PREFLIGHT_HOST_ONLY:-}" && nim --version'])
    if run["status"] != "applied" or run["exitCode"] != 0 or "Version 2.4.0 [" not in run["output"]:
        raise RuntimeError("Pinned verifier toolchain or environment isolation unavailable")
    spec = {"module":"example","functions":{"square":["int"]},
            "cases":[{"op":"square","args":[7],"expected":49},{"op":"square","args":[3],"expected":9}]}
    with tempfile.TemporaryDirectory(prefix="nimagent-controls-") as directory:
        root = Path(directory)
        root.chmod(0o755)
        for label, source, expected in [
            ("wrong","func square*(x:int): int = x+x",1),
            ("early","quit(0)\nfunc square*(x:int): int = 0",1),
            ("candidate-125","quit(125)\nfunc square*(x:int): int = 0",1),
            ("correct","func square*(x:int): int = x*x",0)]:
            (root / "example.nim").write_text(source + "\n")
            # The campaign uses umask 077; the verifier runs as uid 65534.
            # Only this synthetic source is shared with its read-only mount.
            (root / "example.nim").chmod(0o644)
            if verify(root,spec,gateway,receipts) != expected:
                raise RuntimeError("Oracle control failed: " + label)
    return 0


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--checks", type=Path)
    parser.add_argument("--preflight", action="store_true")
    parser.add_argument("--gateway", type=Path, required=True)
    parser.add_argument("--receipts", type=Path, required=True)
    args = parser.parse_args()
    evidence = {}
    try:
        if args.preflight:
            os.environ["NIMAGENT_PREFLIGHT_HOST_ONLY"] = "synthetic-control"
            rc = preflight(args.gateway,args.receipts)
        else:
            rc = verify(Path.cwd(), json.loads(args.checks.read_text()) if args.checks else None,
                        args.gateway,args.receipts,evidence)
    except (OSError, RuntimeError, ValueError, KeyError, subprocess.TimeoutExpired) as error:
        print(str(error)[:512],file=sys.stderr)
        rc = 2
    evidence["status"] = ("passed","failed","unavailable")[rc]
    print(json.dumps(evidence),flush=True)
    raise SystemExit(rc)

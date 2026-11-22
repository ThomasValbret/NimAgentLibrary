"""Run submitted Nim in an offline container. Expected values stay in this process."""
import argparse
import json
import resource
import subprocess
import tempfile
import uuid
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


def bound_output():
    resource.setrlimit(resource.RLIMIT_FSIZE, (OUTPUT_LIMIT, OUTPUT_LIMIT))


def verify(workspace, spec=None):
    workspace = Path(workspace).resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="nimagent-oracle-") as directory:
        cmd = ["docker","run","--rm","--pull=never","-i","--name"]
        name = "nimagent-oracle-" + uuid.uuid4().hex
        cmd += [name,"--network=none","--read-only","--cap-drop=ALL","--security-opt=no-new-privileges",
                "--user=65534:65534","--memory=512m","--pids-limit=64","--cpus=1",
                "--tmpfs=/tmp:rw,exec,nosuid,nodev,size=200m","-e","HOME=/tmp",
                "--mount",f"type=bind,src={workspace},dst=/src,readonly","-w","/src"]
        source = "/src/test_public.nim"
        data = b""
        if spec is not None:
            adapter = Path(directory) / "driver.nim"
            adapter.write_text(driver(spec))
            adapter.chmod(0o644)
            cmd += ["--mount",f"type=bind,src={adapter},dst=/driver.nim,readonly"]
            source = "/driver.nim"
            data = "".join(json.dumps({"op":c["op"],"args":c["args"]}) + "\n" for c in spec["cases"]).encode()
        cmd += [IMAGE, "timeout", "-k","1","25","sh","-ec",
                'nim c --nimcache:/tmp/cache --out:/tmp/program --path:/src "$1" </dev/null >&2 || exit 10; '
                'test -x /tmp/program || exit 10; exec /tmp/program', "check", source]
        try:
            with tempfile.TemporaryFile() as out:
                rc = subprocess.run(cmd, input=data, stdout=out, stderr=subprocess.DEVNULL,
                                    timeout=35, preexec_fn=bound_output).returncode
                if rc in (124,125,126,127,137) or rc < 0: return 2
                if rc != 0: return 1
                out.seek(0)
                return 0 if spec is None or matches(out.read(OUTPUT_LIMIT), spec["cases"]) else 1
        except OSError:
            return 2
        except subprocess.TimeoutExpired:
            try:
                subprocess.run(["docker","rm","-f",name], stdout=subprocess.DEVNULL,
                           stderr=subprocess.DEVNULL, timeout=8, check=False)
            except (OSError, subprocess.TimeoutExpired):
                pass
            return 2

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--checks", type=Path)
    args = parser.parse_args()
    rc = verify(Path.cwd(), json.loads(args.checks.read_text()) if args.checks else None)
    print(("Test passed", "Test failed", "Oracle unavailable")[rc], flush=True)
    raise SystemExit(rc)

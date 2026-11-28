"""Measure five installed consumers in a Linux network namespace with only loopback.

With Nim 2.4.0 and Nimble on PATH, use a fresh output directory outside the checkout:
    unshare --net -- python3 scripts/qa/compile_control_profiles.py /tmp/control-measurement
The caller may also use Docker --network=none. Compilation is sequential with a fresh
Nim/C cache per row. The OS filesystem cache is not cleared.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import socket
import subprocess
import time

ROOT = Path(__file__).resolve().parents[2]
COMMON = """let probe = newAgent(offline = true)
probe.session.setFact("probe", "42")
doAssert probe.session.getFact("probe") == "42"
"""
PROGRAMS = {
    "selective": ("import nimagent/agent", ""),
    "facade": ("import nimagent", ""),
    "cli": ("import nimagent\nimport nimagent/cli/agentcli",
            'doAssert (waitFor probe.runCliMain(@["--help"])) == 0'),
    "worktools": ("import nimagent\nimport nimagent/tools/work_tools\nimport std/os", """
probe.bindWorkTools(paramStr(1), modifiableFiles = @[], readableFiles = @["note"],
  readablePrefixes = @[])
let read = waitFor probe.dispatchToolCall(
  ToolCall(id: "read", name: WorkReadToolName, arguments: $(%*{"path":"note"})),
  "read note", "probe", decisionSource = "host")
let reply = parseJson(read.rawOutput)
doAssert reply["status"].getStr == "ok" and reply["content"].getStr == "42\\n"
"""),
    "providers": ("import nimagent\nimport std/os", """
doAssert paramCount() == 2
for provider in commandLineParams():
  probe.setProvider(provider, "fixture", baseUrl = "http://127.0.0.1:1", apiKey = "fixture")
  let expected = if provider == "openai": "OpenAICompatible" else: "Anthropic"
  doAssert probe.provider.providerKind() == expected and probe.provider.resolvedModel() == "fixture"
doAssert reservedCount(probe.session.providerPosts) == 0
"""),
}


def run(argv, cwd, env, log):
    started = time.monotonic()
    with log.open("w") as stream:
        result = subprocess.run(argv, cwd=cwd, env=env, stdout=stream, stderr=subprocess.STDOUT,
                                timeout=600)
    if result.returncode:
        raise RuntimeError(f"{argv[0]} exited {result.returncode}: {log}\n{log.read_text()[-1800:]}")
    return time.monotonic() - started


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--packages", type=Path, help="reuse an isolated Nimble directory")
    args = parser.parse_args()
    out = args.output.resolve()
    if out.is_relative_to(ROOT):
        parser.error("output must be outside the checkout")
    interfaces = sorted(name for _, name in socket.if_nameindex())
    if interfaces != ["lo"]:
        parser.error(f"launch in a network namespace with only loopback (found {interfaces})")
    out.mkdir(exist_ok=False, parents=True)
    work = out / "consumer"
    work.mkdir()
    env = {"PATH": os.environ["PATH"], "HOME": str(out / "home"), "TMPDIR": str(out / "tmp"),
           "LANG": "C", "CCACHE_DISABLE": "1", "GIT_CONFIG_NOSYSTEM": "1"}
    Path(env["HOME"]).mkdir()
    Path(env["TMPDIR"]).mkdir()
    toolchain = {}
    for tool in ("nim", "nimble", "cc", "ldd"):
        log = out / f"{tool}-version.log"
        run([tool, "--version"], work, env, log)
        toolchain[tool] = log.read_text().splitlines()[0]
    if not toolchain["nim"].startswith("Nim Compiler Version 2.4.0 ["):
        raise RuntimeError(toolchain["nim"])
    revision = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    packages = args.packages.resolve() if args.packages else out / "packages"
    env["NIMBLE_DIR"] = str(packages)
    if not args.packages:
        packages.mkdir()
        (packages / "packages_official.json").write_text("[]\n")
        run(["nimble", "--useSystemNim", "--offline", f"--nimbleDir:{packages}", "-y", "install"],
            ROOT, env, out / "install.log")
    (installed,) = [p.parent for p in (packages / "pkgs2").glob("nimagent-*/nimagent.nim")]
    # Check even modules never imported by this matrix; a reused package must match HEAD.
    source = subprocess.check_output(["git", "ls-tree", "-r", "-z", revision, "src"],
                                     cwd=ROOT).split(b"\0")
    for entry in filter(None, source):
        metadata, path = entry.decode().split("\t", 1)
        if path.endswith(".nim"):
            data = (installed / Path(path).relative_to("src")).read_bytes()
            oid = hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data).hexdigest()
            assert oid == metadata.split()[2], f"installed file differs: {path}"
    for name, (imports, operation) in PROGRAMS.items():
        (work / f"{name}.nim").write_text(f'{imports}\n{COMMON}{operation.strip()}\necho "OK {name}"\n')
    fixture = out / "fixture"
    fixture.mkdir()
    (fixture / "note").write_text("42\n")
    for cmd in (["init", "-q"], ["add", "note"], ["-c", "user.name=fixture",
                "-c", "user.email=fixture@example.invalid", "commit", "-qm", "fixture"]):
        subprocess.run(["git", *cmd], cwd=fixture, env=env, check=True)

    cases = [(name, "standard") for name in PROGRAMS]
    cases += [("selective", "offline"), ("facade", "offline")]
    report = {"revision": revision, "toolchain": toolchain, "interfaces": interfaces,
              "package": str(installed), "rows": []}
    for name, profile in cases:
        dest = out / f"{name}-{profile}"
        dest.mkdir()
        cache = dest / "cache"
        binary = dest / name
        cmd = ["nim", "c", "-d:release", "-d:ssl", f"-d:nimagentProfile={profile}",
               "--parallelBuild:1", "--processing:filenames", "--listFullPaths:on",
               f"--nimblePath:{packages / 'pkgs2'}", f"--nimcache:{cache}",
               f"--out:{binary}", str(work / f"{name}.nim")]
        log = dest / "compile.log"
        seconds = run(cmd, work, env, log)
        imports = {Path(p).resolve() for p in re.findall(r"import: (.+?\.nim) \[Processing\]", log.read_text())}
        sdk = sorted(str(p.relative_to(installed)) for p in imports if p.is_relative_to(installed))
        assert sdk and "nimagent/agent.nim" in sdk
        assert ("nimagent.nim" in sdk) == (name != "selective"), sdk
        assert not any(p.is_relative_to(ROOT) for p in imports), "source checkout used at compile time"
        (manifest,) = cache.glob("*.json")
        units = json.loads(manifest.read_text())["compile"]
        run(["ldd", str(binary)], work, env, dest / "ldd.log")
        linked = (dest / "ldd.log").read_text()
        assert "not found" not in linked and linked.strip(), linked
        libs = sorted(line.split()[0] for line in linked.splitlines() if line.strip())
        argv = [str(binary)]
        if name == "worktools":
            argv.append(str(fixture))
        if name == "providers":
            argv.extend(["openai", "anthropic"])
        run(argv, work, env, dest / "run.log")
        stdout = (dest / "run.log").read_text()
        assert stdout.splitlines()[-1] == f"OK {name}"
        if name == "cli":
            assert "Compiled NimAgent CLI" in stdout
        row = {"program": name, "profile": profile, "compileCommand": cmd, "runCommand": argv,
               "sourceSha256": sha(work / f"{name}.nim"), "seconds": round(seconds, 3),
               "analyzedModules": len(imports), "analyzedSdkModules": len(sdk), "sdkModules": sdk,
               "compiledCUnits": len(units), "binaryBytes": binary.stat().st_size,
               "ldd": libs, "logSha256": {p: sha(dest / p) for p in ("compile.log", "run.log", "ldd.log")}}
        report["rows"].append(row)
        (out / "receipt.json").write_text(json.dumps(report, indent=2) + "\n")
        print(f"{name} {profile}: {len(sdk)} SDK modules, {seconds:.3f}s, {binary.stat().st_size} bytes", flush=True)


if __name__ == "__main__":
    main()

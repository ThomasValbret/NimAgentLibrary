"""Installed external consumer acceptance for composable work/context/procedure APIs.

No model, server, or third-party Python package. Consumer fixtures use the public
SDK. Source and installed-package locations are separate and the install source
is moved before any compilation. --baseline-only qualifies the starting facade.
"""
import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tarfile
import tempfile
import time

from local_nimble import local_nimble

ROOT = Path(__file__).resolve().parents[1]


def command(args, cwd, env):
    start = time.monotonic()
    result = subprocess.run(list(map(str, args)), cwd=cwd, env=env, text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=240)
    if result.returncode:
        raise AssertionError(f"command failed ({result.returncode}): {args}\n{result.stdout}")
    return result.stdout, round(time.monotonic() - start, 3)


def sdk_imports(source):
    imports = set()
    for line in source.read_text().splitlines():
        if line.startswith("import "):
            imports.update(re.findall(r"\bnimagent(?:/[A-Za-z0-9_/]+)?", line))
    return sorted(imports)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-repo", type=Path, default=ROOT)
    parser.add_argument("--report", type=Path, default=ROOT / "build/Q/wave1-evidence.json")
    parser.add_argument("--baseline-only", action="store_true")
    parser.add_argument("--worktools-only", action="store_true")
    parser.add_argument("--only", choices=["quickstart", "procedure-example", "procedure-contracts", "worktools", "context-only", "context", "composed"])
    args = parser.parse_args()
    source_repo = args.source_repo.resolve()
    env = os.environ.copy()
    for key in list(env):
        if key.endswith("API_KEY") or key.startswith("NIMAGENT_COSTS_"):
            env.pop(key)
    revision, _ = command(["git", "rev-parse", "HEAD"], source_repo, env)
    version, _ = command(["nim", "--version"], source_repo, env)
    evidence = {"revision": revision.strip(), "nim_version": version.splitlines()[0],
                "baseline_only": args.baseline_only, "worktools_only": args.worktools_only, "installed_source_moved": False,
                "real_model_calls": 0, "scope": "deterministic consumer fixtures, no reasoning benchmark",
                "checks": []}
    with tempfile.TemporaryDirectory(prefix="nimagent-wave1-consumer-") as directory:
        directory = Path(directory).resolve()
        assert not directory.is_relative_to(source_repo), "TMPDIR must be outside source checkout"
        source = directory / "install-source"
        source.mkdir()
        archive = subprocess.check_output(["git", "archive", "--format=tar", revision.strip()], cwd=source_repo)
        with tarfile.open(fileobj=io.BytesIO(archive)) as stream:
            stream.extractall(source, filter="data")
        packages = directory / "packages"
        install_log, _ = command([*local_nimble(packages), "-y", "install"], source, env)
        installed = next((packages / "pkgs2").glob("nimagent-*/nimagent.nim")).parent
        retired_source = directory / "install-source-retired"
        source.rename(retired_source)
        evidence["installed_source_moved"] = True
        consumer = directory / "consumer"
        consumer.mkdir()
        assert not consumer.is_relative_to(source_repo)
        for path in (retired_source / "tests/consumers/wave1").glob("*.nim"):
            shutil.copy2(path, consumer / path.name)
        for folder, name in [("examples", "example_procedure_resume.nim"),
                             ("tests", "test_simple_procedures.nim")]:
            origin = retired_source / folder / name
            if origin.exists():
                (consumer / folder).mkdir(exist_ok=True)
                shutil.copy2(origin, consumer / folder / name)
        programs = [("quickstart", "quickstart.nim", "PASS quickstart: 42")]
        if (consumer / "examples/example_procedure_resume.nim").exists():
            programs += [("procedure-example", "examples/example_procedure_resume.nim", "check_backend"),
                         ("procedure-contracts", "tests/test_simple_procedures.nim", "[OK]")]
        if not args.baseline_only:
            programs += [("worktools", "worktools_contracts.nim", "PASS working-tool contracts")]
        if not args.baseline_only and not args.worktools_only:
            # Reuse public entrypoints; context and composition need the integrated candidates.
            programs += [("context-only", "context_only.nim", "PASS context-only"),
                         ("context", "context_contracts.nim", "PASS context contracts"),
                         ("composed", "composed.nim", "PASS composed wave1")]
        if not args.baseline_only and not args.worktools_only:
            assert len(programs) == 7, "Full wave1 qualification requires the procedure example and contracts"
        if args.only:
            programs = [entry for entry in programs if entry[0] == args.only]
            assert programs, "Requested program is not enabled in this phase"
        for profile, flags in [("offline", ["-d:nimagentProfile=offline", "-u:ssl"]),
                               ("standard", ["-d:ssl"])]:
            for name, program, marker in programs:
                path = consumer / program
                assert path.exists(), f"missing consumer: {program}"
                imports = sdk_imports(path)
                assert set(imports) <= {"nimagent", "nimagent/tools/work_tools", "nimagent/context"}, imports
                cache = directory / f"cache-{profile}-{name}"
                binary = consumer / f"{profile}-{name}"
                cmd = ["nim", "c", "--processing:filenames", "--listFullPaths:on", *flags,
                       f"--nimblePath:{packages / 'pkgs2'}", f"--nimcache:{cache}",
                       f"-o:{binary}", program]
                log, compile_seconds = command(cmd, consumer, env)
                output, run_seconds = command([binary], consumer, env)
                assert marker in output, output
                if name == "procedure-contracts":
                    assert output.count("[OK]") == 5 and "[FAILED]" not in output, output
                modules = sorted(set(re.findall(r"import: (.+\.nim) \[Processing\]", log)))
                sdk_modules = sorted(str(Path(p).relative_to(installed)) for p in modules if str(installed) in p)
                assert not any("codezero/agent_app.nim" in p or "nimagent/deep" in p or
                               "nimagent/lab/" in p or "sql_store.nim" in p for p in sdk_modules), sdk_modules
                if name == "context-only":
                    assert not any(p in sdk_modules for p in ["nimagent/agent.nim",
                        "nimagent/core/runtime.nim", "nimagent/core/execution.nim",
                        "nimagent/core/task_runtime.nim"]), sdk_modules
                if profile == "offline":
                    assert not any("httpclient" in p or "openssl" in p for p in modules), modules
                    assert "nimagent/memory/vector_memory.nim" not in sdk_modules, sdk_modules
                linked, _ = command(["ldd", binary], consumer, env)
                if profile == "offline":
                    assert "libssl" not in linked and "libsqlite" not in linked, linked
                entry = {"name": name, "profile": profile, "explicit_sdk_imports": imports,
                         "sdk_module_count": len(sdk_modules), "total_module_count": len(modules),
                         "sdk_modules": sdk_modules, "binary_bytes": binary.stat().st_size,
                         "compile_seconds": compile_seconds, "run_seconds": run_seconds,
                         "output": output.strip(), "linked": linked.strip(), "exit_code": 0,
                         "consumer_sha256": hashlib.sha256(path.read_bytes()).hexdigest()}
                evidence["checks"].append(entry)
                print(f"PASS {profile}/{name}: SDK imports={len(imports)} modules={len(sdk_modules)}/{len(modules)}", flush=True)
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(json.dumps(evidence, indent=2) + "\n")
    print("PASS installed external wave1 consumers:", args.report)


if __name__ == "__main__":
    main()

"""Same installed offline procedure, same release options, one compile-time profile at a time.
Counts distributed files, analyzed modules, generated/compiled C units, linked libraries and bytes.
"""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
from sdk_acceptance import run

from local_nimble import local_nimble

ROOT = Path(__file__).resolve().parents[1]


def main():
    evidence = {"program": "tests/consumers/sdk_convergence/measurement.nim", "profiles": []}
    env = os.environ.copy()
    for key in list(env):
        if key.endswith("API_KEY") or key.startswith("NIMAGENT_COSTS_"):
            env.pop(key)
    with tempfile.TemporaryDirectory(prefix="nimagent-profiles-") as temp:
        temp = Path(temp)
        packages = temp / "packages"
        run([*local_nimble(packages), "-y", "install"], ROOT, env)
        installed = next((packages / "pkgs2").glob("nimagent-*/nimagent.nim")).parent
        files = [p for p in installed.rglob("*") if p.is_file()]
        evidence["distributed_files"] = len(files)
        evidence["distributed_nim_files"] = sum(p.suffix == ".nim" for p in files)
        evidence["distributed_bytes"] = sum(p.stat().st_size for p in files)
        consumer = temp / "consumer"
        consumer.mkdir()
        shutil.copy2(ROOT / evidence["program"], consumer / "measurement.nim")
        profiles = [("standard", []), ("minimal", ["-d:nimagentMinimal"])]
        profiles += [(name, [f"-d:nimagentProfile={name}"]) for name in
                     ["offline", "openai", "ollama", "anthropic", "gemini", "lmstudio", "llamacpp", "cli"]]
        for name, flags in profiles:
            cache = consumer / ("cache-" + name)
            binary = consumer / name
            command = ["nim", "c", "-d:release", "--processing:filenames", "--listFullPaths:on",
                       f"--nimblePath:{packages / 'pkgs2'}", f"--nimcache:{cache}", *flags,
                       f"-o:{binary}", "measurement.nim"]
            log = run(command, consumer, env)
            assert run([str(binary)], consumer, env).strip() == "LOCAL 42"
            modules = sorted(set(re.findall(r"import: (.+\.nim) \[Processing\]", log)))
            sdk_modules = sorted(p for p in modules if str(installed) in p)
            relative = [str(Path(p).relative_to(installed)) for p in sdk_modules]
            assert not any(p.startswith("nimagent/lab/") for p in relative), relative
            manifest = json.loads(next(cache.glob("*.json")).read_text())
            compile_units = [unit[0] for unit in manifest["compile"]]
            linked = run(["ldd", str(binary)], consumer, env)
            if name == "offline":
                assert not any("providers/" in p and p != "nimagent/providers/base.nim" for p in relative), relative
                assert not any("httpclient" in p or "openssl" in p for p in modules), modules
            if name not in ["standard", "minimal", "cli"]:
                assert not any(p in relative for p in ["nimagent/tools/builtin.nim",
                    "nimagent/memory/vector_memory.nim", "nimagent/skills/skill_manager.nim",
                    "nimagent/procedures/release_decision_bench.nim", "nimagent/runtime/journal_http.nim"]), relative
            permitted = {"base"}
            if name in ["standard", "minimal", "cli"]:
                permitted |= {"openai_compatible", "ollama", "anthropic", "gemini", "lmstudio", "llamacpp"}
            elif name != "offline":
                permitted.add(name if name != "openai" else "openai_compatible")
                if name in ["ollama", "lmstudio", "llamacpp"]: permitted.add("openai_compatible")
            # Native Ollama transport metadata is an internal adapter dependency,
            # not a new provider. Keep it excluded from other selective profiles.
            if "ollama" in permitted:
                permitted.add("ollama_metadata")
            parsed_adapters = {Path(p).stem for p in relative if p.startswith("nimagent/providers/")}
            assert parsed_adapters <= permitted, (name, parsed_adapters, permitted)
            if "ollama" in parsed_adapters:
                assert "ollama_metadata" in parsed_adapters, (name, parsed_adapters)
            row = {"profile": name, "command": command, "analyzed_modules": len(modules),
                   "analyzed_sdk_modules": len(sdk_modules), "sdk_modules": relative,
                   "c_units": len(compile_units), "compiled_units": compile_units,
                   "binary_bytes": binary.stat().st_size, "linked": linked}
            evidence["profiles"].append(row)
            print(f"PASS {name}: modules={len(modules)} sdk={len(sdk_modules)} C={len(compile_units)} bytes={binary.stat().st_size}", flush=True)
    report = ROOT / "build/profile-evidence.json"
    report.parent.mkdir(exist_ok=True, parents=True)
    report.write_text(json.dumps(evidence, indent=2) + "\n")
    print("PASS profile measurements:", report)


if __name__ == "__main__":
    main()

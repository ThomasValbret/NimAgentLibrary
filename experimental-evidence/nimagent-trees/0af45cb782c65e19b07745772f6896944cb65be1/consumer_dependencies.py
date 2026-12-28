"""Compile each installed assembly on its own and count SDK imports and C units."""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


def measure(source, output):
    results = []
    with tempfile.TemporaryDirectory(prefix="nimagent-assemblies-") as directory:
        root = Path(directory)
        for name in ["coding", "duration"]:
            shutil.copyfile(source / f"examples/composition/{name}.nim", root / f"{name}.nim")
            entry = root / f"use_{name}.nim"
            factory = 'codingAgent(nil, paramStr(1), @["sample.nim"])' if name == "coding" else "durationAgent(nil)"
            entry.write_text(f"import {name}, nimagent\nimport std/os\nlet agent = {factory}\necho agent.session.sessionId\n")
            for profile in ["minimal", "offline", "standard"]:
                cache = root / f"{name}-{profile}"
                flag = "-d:nimagentMinimal" if profile == "minimal" else f"-d:nimagentProfile={profile}"
                packages = os.environ.get("NIMBLE_DIR")
                dep = f"--nimblePath:{packages}/pkgs2" if packages else f"--path:{source}/src"
                command = ["nim","c",dep,flag,"--processing:filenames","--listFullPaths:on",
                           f"--nimcache:{cache}", f"-o:{root / entry.stem}",str(entry)]
                compilation = subprocess.run(command,cwd=root,text=True,capture_output=True)
                if compilation.returncode:
                    raise RuntimeError(compilation.stderr[-4000:])
                paths = re.findall(r"import: ([^\n]+?) \[Processing\]", compilation.stderr)
                modules = sorted({m.group(1) for p in paths if (m:=re.search(r"/(nimagent(?:/[^@ ]+)?\.nim)$",p))})
                manifest = json.loads(next(cache.glob("*.json")).read_text())
                units = [Path(item[0]).name for item in manifest["compile"]]
                sdk_units = sorted(u for u in units if re.search(r"@[ps]nimagent(?:@s|\.nim\.c$)", u))
                assert modules and sdk_units
                if name == "duration":
                    assert not any("/workspace/" in p or "/codezero/" in p or p.endswith(("/work_tools.nim","/candidate.nim","/confinement.nim","/normalization.nim","/composition.nim","/presets.nim")) for p in modules)
                if not os.environ.get("NIMAGENT_DEPENDENCY_BASELINE"):
                    assert not any("/codezero/" in p for p in modules)
                results.append(dict(consumer=name,profile=profile,sdkImports=len(modules),
                                    sdkCompiledUnits=len(sdk_units),allCompiledUnits=len(units),
                                    workspace=[p for p in modules if "/workspace/" in p or "/codezero/" in p]))
    output.write_text(json.dumps(results,indent=2)+"\n")

if __name__ == "__main__":
    measure(Path(sys.argv[1]).resolve(), Path(sys.argv[2]))

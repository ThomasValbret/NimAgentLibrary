"""Vérifie les imports effectivement analysés par le compilateur."""
import hashlib
from pathlib import Path
import re
import sys

out, checkout = map(Path, sys.argv[1:])
pkg, = (out / "pkg/pkgs2").glob("nimagent-*")
def files(root):
    return {p.relative_to(root): p.read_bytes() for p in root.rglob("*.nim")}
assert files(pkg) == files(out / "archive/src")
print(f"{len(files(pkg))} fichiers Nim identiques au SDK source")
for name in sorted(p.name for p in (out / "bin").iterdir()):
    loaded = {Path(p) for p in re.findall(r"import: (.+?\.nim) \[Processing\]", (out / f"{name}.log").read_text())}
    assert not any(p.is_relative_to(checkout) or p.is_relative_to(out / "archive") or
                   any(part in {"applications", "nimfactory", "nimgraph", "wizard"} for part in p.parts)
                   for p in loaded), name
    modules = {p.relative_to(pkg).as_posix() for p in loaded if p.is_relative_to(pkg)}
    assert "nimagent/core/execution.nim" in modules, name
    assert not modules.intersection({"nimagent/localgit.nim", "nimagent/shell.nim", "nimagent/delegation.nim",
                                     "nimagent/mcp.nim", "nimagent/worktools.nim"}), name
    assert ("nimagent/cli/agentcli.nim" in modules) == (name in {"metronome", "cli_ephemere"}), name
    assert ("nimagent/memory/editable.nim" in modules) == (name == "read_memory"), name
    assert ("nimagent/runtime/journal_sql.nim" in modules) == (name == "reprise_sql"), name
    concrete = {p for p in modules if p.startswith("nimagent/providers/") and p != "nimagent/providers/base.nim"}
    assert concrete == ({"nimagent/providers/openai_compatible.nim"} if name == "metronome" else set()), (name, concrete)
    (out / f"{name}.imports").write_text("\n".join(sorted(modules)) + "\n")
    print(name, len(modules), hashlib.sha256((out / f"{name}.imports").read_bytes()).hexdigest())

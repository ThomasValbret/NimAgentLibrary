#!/usr/bin/env bash
# Install the current clean candidate, compile consumers outside the repository.
set -euo pipefail
repo=$(git rev-parse --show-toplevel)
cd "$repo"
test -z "$(git status --porcelain)"
candidate=$(git rev-parse HEAD)
out=$(mktemp -d "${TMPDIR:-/tmp}/nimagent-local-controls.XXXXXXXX")
echo "Qualification: $out"
echo "$candidate" > "$out/candidate"
unset NIMAGENT_SRC NIMPATH OPENAI_API_KEY ANTHROPIC_API_KEY GEMINI_API_KEY
mkdir "$out/pkg" "$out/src" "$out/bin"
printf '[]\n' > "$out/pkg/packages_official.json"
nimble --offline --useSystemNim --nimbleDir:"$out/pkg" -y install > "$out/install.log" 2>&1
cp tests/consumers/interactive/agent.nim tests/consumers/interactive/sudo_probe.nim tests/consumers/sdk_cli/workspace_host.nim examples/example_compiled_role.nim tests/consumers/sdk_cli/researcher.nim "$out/src/"
cd "$out/src"
for name in embedded fixed researcher workspace_host agent sudo_probe; do
  input=$name
  flag=()
  case "$name" in
    embedded) input=example_compiled_role ;;
    fixed) input=example_compiled_role; flag=(-d:terminalRole) ;;
  esac
  nim c --parallelBuild:4 -d:release -d:ssl --listFullPaths:on --processing:filenames \
    --nimblePath:"$out/pkg/pkgs2" "${flag[@]}" --out:"$out/bin/$name" "$input.nim" > "$out/$name.log" 2>&1
done
python3 - "$out" "$repo" <<'PY'
import hashlib, json, re, sys
from pathlib import Path
out,repo = map(Path,sys.argv[1:])
sys.path.insert(0,str(repo / "tests"))
from consumer_isolation import linked_entrypoints
pkg, = (out/'pkg/pkgs2').glob('nimagent-*')
def sha(p): return hashlib.sha256(p.read_bytes()).hexdigest()
files=list((repo/'src').rglob('*.nim'))
assert all(sha(pkg/p.relative_to(repo/'src'))==sha(p) for p in files)
info={'package':pkg.name, 'source_files':len(files), 'programs':{}}
for exe in sorted((out/'bin').iterdir()):
    paths=[Path(p) for p in re.findall(r'(?:import|include): (.+?\.nim) \[Processing\]',(out/(exe.name+'.log')).read_text())]
    assert not any(p.is_relative_to(repo) for p in paths)
    modules={str(p.relative_to(pkg)) for p in paths if p.is_relative_to(pkg)}
    assert modules or exe.name=='sudo_probe'  # include-only consumer on compiler versions without include hints
    assert ('nimagent/workspace/localgit.nim' in modules) == (exe.name in {'workspace_host','agent'})
    # Standard exposes shell constructors, but unused native effects must not
    # link into consumers. The include-only probe still has no shell module.
    shell_expected = exe.name in {'workspace_host','agent'}
    shell_symbols = linked_entrypoints(exe, ['attachShell','newShellTool','shellModule','inspectionShellModule'])
    assert bool(shell_symbols) == shell_expected, (exe.name, shell_symbols)
    if exe.name == 'sudo_probe':
        assert 'nimagent/tools/shell.nim' not in modules
    elif shell_expected:
        assert 'nimagent/tools/shell.nim' in modules
    assert ('nimagent/cli/agentcli.nim' in modules) == (exe.name not in {'embedded','sudo_probe'})
    info['programs'][exe.name]={'bytes':exe.stat().st_size,'sha256':sha(exe),'sdk_modules':len(modules)}
print(json.dumps(info,indent=2))
(out/'package.json').write_text(json.dumps(info,indent=2)+'\n')
PY
cd "$repo"
# These consumers create their own Git fixtures independent of runner-level filters.
# runGit removes caller-supplied GIT_* variables before each dispatch.
mkdir "$out/fixture-bin"
printf '#!/usr/bin/env bash\nexport GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null\nexec %q "$@"\n'   "$(command -v git)" > "$out/fixture-bin/git"
chmod 700 "$out/fixture-bin/git"
export PATH="$out/fixture-bin:$PATH"
python3 tests/interactive_terminal_acceptance.py "$out/bin/agent" "$out/bin/sudo_probe" | tee "$out/interactive.log"
python3 tests/local_control_acceptance.py "$out/bin/fixed" "$out/bin/researcher" "$out/bin/workspace_host" | tee "$out/local.log"
python3 tests/workspace_session_acceptance.py "$out/bin/workspace_host" --researcher "$out/bin/researcher" | tee "$out/compatibility.log"
(cd "$out" && sha256sum *.log package.json > logs.sha256)

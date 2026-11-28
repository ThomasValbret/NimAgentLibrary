#!/usr/bin/env bash
set -euo pipefail
src=$(cd "${1:?chemin du clone NimAgentLibrary}" && pwd)
here=$(cd "$(dirname "$0")" && pwd)
q=$(mktemp -d "${TMPDIR:-/tmp}/nimagent-v02-pilote.XXXXXXXX")
echo "EVIDENCE=$q"
rev=4ff0a71e4633d27416b20896d2c0bfd41fa7dd57
mkdir -p "$q"/{source,project,bin,pkg}
git -C "$src" archive "$rev" src nimagent.nimble LICENSE | tar -xf - -C "$q/source"
git -C "$src" show "$rev:tests/explicit_consumers.py" > "$q/explicit_consumers.py"
for name in slate atlas metronome; do
  git -C "$src" show "$rev:tests/consumers/explicit/$name.nim" >"$q/project/$name.nim"
done
# Strengthen the existing Slate consumer with a positive oracle on its backend.
echo 'doAssert agent.storage of MemoryStorageBackend and not agent.storage.isDurable()' >>"$q/project/slate.nim"
cp "$here"/*.nim "$q/project/"
unset NIMPATH NIMAGENT_SRC
export NIMBLE_DIR="$q/pkg"
echo '[]' > "$NIMBLE_DIR/packages_official.json"
nim --version
(cd "$q/source" && nimble --offline --useSystemNim -y install) >"$q/install.log" 2>&1
mv "$q/source" "$q/archive"
cd "$q/project"
for b in slate metronome atlas office cli_ephemere read_memory resume_api instantane reprise_sql; do
  profile=offline
  if [[ $b == metronome ]]; then profile=openai; fi
  nim c -d:nimagentProfile="$profile" --parallelBuild:4 --listFullPaths:on --processing:filenames \
    --nimblePath:"$q/pkg/pkgs2" --nimcache:"$q/cache/$b" -o:"$q/bin/$b" "$b.nim" >"$q/$b.log" 2>&1
done
python3 "$q/explicit_consumers.py" "$q" "$q/archive"
"$q/bin/office"
"$q/bin/cli_ephemere" --help >"$q/help.txt"
grep -q -- '--unit' "$q/help.txt"
if grep -Eq -- '--provider|--model|--interactive|--workspace' "$q/help.txt"; then exit 1; fi
"$q/bin/cli_ephemere" --unit=heures | grep -F heures
rc=0
"$q/bin/cli_ephemere" --unit=semaines >"$q/denied.txt" 2>&1 || rc=$?
test "$rc" = 64
grep -F 'Value refused' "$q/denied.txt"
"$q/bin/read_memory" "$q/corpus" "$q/sessions"
mv "$q/corpus" "$q/corpus-hors-ligne"
"$q/bin/resume_api" "$q/sessions" "$q/corpus"
"$q/bin/instantane" "$q/instantane.json" save
"$q/bin/instantane" "$q/instantane.json" load
"$q/bin/reprise_sql" "$q/sql" write
"$q/bin/reprise_sql" "$q/sql" read
python3 "$here/imports.py" "$q" "$src"

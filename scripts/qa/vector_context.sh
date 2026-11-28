#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
repo=$(pwd -P)
out=$(mktemp -d "${TMPDIR:-/tmp}/nimagent-vector-context.XXXXXXXX")
echo "Installed consumer and compiler log: $out"
export NIMBLE_DIR="$out/pkg"
unset NIMPATH NIMAGENT_SRC
mkdir -p "$out/project" "$NIMBLE_DIR"
echo '[]' >"$NIMBLE_DIR/packages_official.json"
nimble --offline --useSystemNim -y install >"$out/install.log" 2>&1
cp tests/consumers/context/vector_decision.nim "$out/project/"
cd "$out/project"
pkg=$(nimble --offline path nimagent | tail -1)
[[ "$pkg" == "$NIMBLE_DIR"/pkgs2/nimagent-* ]]
cmp "$repo/src/nimagent/memory/vector_memory.nim" "$pkg/nimagent/memory/vector_memory.nim"
nim c -d:nimagentProfile=offline -d:withRag --parallelBuild:4 --nimcache:"$out/cache" \
  --processing:filenames --listFullPaths:on --nimblePath:"$NIMBLE_DIR/pkgs2" \
  vector_decision.nim >"$out/build.log" 2>&1
grep -Fq "$pkg/nimagent/memory/vector_memory.nim" "$out/build.log"
./vector_decision

#!/usr/bin/env bash
# The graph checkout is an input to this external qualification only.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../../.." && pwd)
graph=$(cd "${1:?Pass the local NimGraph checkout}" && pwd)
test "$(git -C "$graph" rev-parse HEAD)" = 436d079f1a172d6732a9be5f2cf93b32d309e608
test -z "$(git -C "$graph" diff HEAD --name-only -- src tests/test_core_standalone.nim)"
out=$(mktemp -d "${TMPDIR:-/tmp}/nimagent-interop.XXXXXXXX")
echo "Evidence $out"
git -C "$repo" rev-parse HEAD
nim --version
unset NIMAGENT_SRC NIMPATH
mkdir -p "$out/packages" "$out/consumer"
export NIMBLE_DIR="$out/packages"
echo '[]' > "$NIMBLE_DIR/packages_official.json"
(cd "$repo" && nimble --useSystemNim --offline -y install) >"$out/install.log" 2>&1
cd "$out/consumer"
package=$(nimble --offline path nimagent | tail -n 1)
case "$package" in "$NIMBLE_DIR"/pkgs2/*) ;; *) echo "Unexpected package $package"; exit 1 ;; esac
echo "Installed package $package"
cp "$repo"/tests/interop/nimgraph/{agent_worker,node_probe}.nim .
cp "$repo"/tests/{test_context_roles,test_context_selection_api}.nim .
cp "$repo/tests/consumers/wave1/composed.nim" .
sha256sum *.nim
for program in test_context_selection_api test_context_roles composed agent_worker; do
  nim c -d:nimagentProfile=offline --nimblePath:"$NIMBLE_DIR/pkgs2" \
    --nimcache:"$out/cache-$program" "$program.nim" >"$out/$program.build" 2>&1
  if [[ "$program" != agent_worker ]]; then "./$program" | tee "$out/$program.run"; fi
done
nim c --path:"$graph/src" --nimcache:"$out/cache-node" node_probe.nim >"$out/node.build" 2>&1
./node_probe "$PWD/agent_worker" "$out/storage" | tee "$out/node.run"
nim c -r --path:"$graph/src/core" --nimcache:"$out/cache-graph" --out:"$out/core_standalone" \
  "$graph/tests/test_core_standalone.nim" >"$out/standalone.log" 2>&1
sha256sum "$out"/*.build "$out"/*.run "$out"/standalone.log

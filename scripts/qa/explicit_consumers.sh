#!/usr/bin/env bash
set -euo pipefail
repo=$(git rev-parse --show-toplevel)
out=$(mktemp -d "${TMPDIR:-/tmp}/nimagent-explicit-package.XXXXXXXX")
echo "Evidence: $out"
cd "$repo"
git rev-parse HEAD > "$out/candidate"
unset NIMPATH NIMAGENT_SRC OPENAI_API_KEY
mkdir -p "$out"/{pkg,bin,project}
printf '[]\n' > "$out/pkg/packages_official.json"
nimble --offline --useSystemNim --nimbleDir:"$out/pkg" -y install > "$out/install.log" 2>&1
cp tests/consumers/{explicit,composition}/*.nim "$out/project/"
cd "$out/project"
for target in slate:offline metronome:openai atlas:offline office:offline pick_operations:offline records:offline; do
  name=${target%:*}
  nim c -d:nimagentProfile="${target#*:}" -d:release --parallelBuild:4 \
    --processing:filenames --listFullPaths:on --nimblePath:"$out/pkg/pkgs2" \
    -o:"$out/bin/$name" "$name.nim" > "$out/$name.log" 2>&1
done
nim c -d:nimagentProfile=offline --nimblePath:"$out/pkg/pkgs2" -o:"$out/bin/history_export" history_export.nim > "$out/history_export.log" 2>&1
"$out/bin/history_export" "$out/history" write
"$out/bin/history_export" "$out/history" read
python3 "$repo/tests/explicit_consumers.py" "$out" "$repo" | tee "$out/consumer.log"
(cd "$out" && sha256sum *.log project/*.nim bin/* > hashes)

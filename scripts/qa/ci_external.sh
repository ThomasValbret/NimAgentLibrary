#!/usr/bin/env bash
# Run from a trusted VPS checkout with Docker. Only the selected commit and
# its reachable history enter the container. Evidence stays in a fresh directory.
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ ${1:-} != --inside ]]; then
  [[ -z $(git status --porcelain) ]] || { echo "Commit the candidate first"; exit 1; }
  out=$(mktemp -d "${TMPDIR:-/tmp}/nimagent-a1-ci.XXXXXXXX")
  mkdir "$out/work"
  chmod 777 "$out/work" # isolated by the mode-0700 parent on the VPS
  git bundle create "$out/candidate.bundle" HEAD
  chmod 444 "$out/candidate.bundle"
  echo "Evidence directory $out/work/receipt"
  exec docker run --rm --network none --user 65534:65534 --cap-drop ALL \
    --security-opt no-new-privileges --read-only --pids-limit 256 --cpus 4 --memory 6g \
    --tmpfs /tmp:rw,nosuid,nodev,size=2g --mount "type=bind,src=$out/work,dst=/work" \
    --mount "type=bind,src=$out/candidate.bundle,dst=/candidate.bundle,readonly" \
    -e HOME=/work/home -e NIMBLE_DIR=/work/nimble -w /work \
    nimlang/nim@sha256:e35e49da9bb8a5d4562f9c4f8afc1945c9cdeb525b2a9b3e76431d0556ac0c8f \
    bash -ec 'mkdir -p "$HOME"; git init -q source; cd source; git fetch -q /candidate.bundle HEAD;
      git checkout -q --detach FETCH_HEAD; exec bash scripts/qa/ci_external.sh --inside'
fi

sha=$(git rev-parse HEAD)
receipt=/work/receipt
mkdir -p "$receipt" /work/consumer "$NIMBLE_DIR"
summary=$receipt/summary.md
printf '# NimAgent A1 %s\n\n' "$sha" >"$summary"
fails=0
step() {
  local name=$1 rc=0 status=PASS
  shift
  printf '%q ' "$@" >"$receipt/$name.log"
  printf '\n' >>"$receipt/$name.log"
  "$@" >>"$receipt/$name.log" 2>&1 || rc=$?
  if ((rc)); then status=FAIL; fails=$((fails+1)); fi
  printf '%s %s exit=%d\n' "$status" "$name" "$rc" | tee -a "$summary"
}

step checkout bash -ec 'git rev-parse HEAD; git status --porcelain; test -z "$(git status --porcelain)"'
step toolchain bash -ec 'command -v nim nimble cc; nim --version; nimble --version; cc --version; nim --version | grep -F "Version 2.4.0 ["'
step network bash -ec 'id; test "$(id -u)" -ne 0; ls /sys/class/net; test "$(ls /sys/class/net)" = lo'
step whitespace git diff --check 06aa6d80cf33da5f49e6245dc984bfb70a4bf59d HEAD
for suite in test_autonomy_goals test_simple_procedures test_sdk_simple_api test_run_result; do
  step "$suite" nim c -r --path:src "-o:/work/$suite" "tests/$suite.nim"
done
# The SDK has only the system compiler as a required Nimble dependency.
# An empty local package catalogue keeps Nimble's initial index refresh offline.
printf '[]\n' >"$NIMBLE_DIR/packages_official.json"
step install nimble --useSystemNim --offline -y install
for example in simple durable; do
  cp "examples/example_autonomy_$example.nim" /work/consumer/
done
cd /work/consumer
for profile in offline standard openai; do
  for example in simple durable; do
    step "${profile}_$example" nim c --processing:filenames --listFullPaths:on "--nimblePath:$NIMBLE_DIR/pkgs2" \
      "-d:nimagentProfile=$profile" "-o:/work/${profile}_$example" "example_autonomy_$example.nim"
  done
done
step installed_simple /work/offline_simple
step durable_process_one /work/offline_durable start /work/store-demo
step durable_process_two /work/offline_durable resume /work/store-demo
cd /work/source
step examples nimble --useSystemNim --offline -y examples
echo "SKIPPED live inference (deterministic campaign only)" >>"$summary"
exit "$fails"

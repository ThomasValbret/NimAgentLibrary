#!/usr/bin/env bash
# Trusted host launcher, using the same pinned no-network Docker recipe as A1.
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ ${1:-} != --inside ]]; then
  [[ -z $(git status --porcelain) ]] || { echo "Commit candidate first"; exit 1; }
  out=$(mktemp -d "${TMPDIR:-/tmp}/nimagent-integration-ci.XXXXXXXX")
  mkdir "$out/work"
  chmod 777 "$out/work" # host parent is private
  git bundle create "$out/source.bundle" HEAD
  chmod 444 "$out/source.bundle"
  echo "Receipts: $out/work/integration-receipt"
  # Only pinned public toolchain files enter the image. No build context or
  # repository instructions execute during image preparation.
  image=$(docker build --network none --quiet - <<'DOCKERFILE'
FROM python:3.11-slim-bookworm@sha256:a83ba18aef0f865b1a4a611c2cf460fe446f2795673bbb9fe43be570439e3b39 AS python
FROM nimlang/nim@sha256:e35e49da9bb8a5d4562f9c4f8afc1945c9cdeb525b2a9b3e76431d0556ac0c8f
COPY --from=python /usr/local /usr/local
COPY --from=python /usr/lib/x86_64-linux-gnu/libsqlite3.so.0* /usr/lib/x86_64-linux-gnu/
DOCKERFILE
  )
  exec docker run --rm --read-only --network none --user 65534:65534 --cap-drop ALL \
    --security-opt no-new-privileges --pids-limit 256 --memory 6g --cpus 4 \
    --tmpfs /tmp:rw,nosuid,nodev,size=2g --mount "type=bind,src=$out/source.bundle,dst=/source.bundle,readonly" \
    --mount "type=bind,src=$out/work,dst=/work" -e TMPDIR=/work/tmp -e HOME=/work/home -e NIMBLE_DIR=/work/packages -w /work \
    "$image" \
    bash -ec 'mkdir "$HOME" "$TMPDIR"; git init -q source; cd source; git fetch -q /source.bundle HEAD;
      git checkout -q --detach FETCH_HEAD; exec bash scripts/qa/integration_ci.sh --inside'
fi
receipts=/work/integration-receipt
mkdir -p "$receipts" "$NIMBLE_DIR" /work/consumer
git rev-parse HEAD >"$receipts/summary"
step() {
  local name=$1 rc=0
  shift
  printf '%q ' "$@" >"$receipts/$name.log"
  printf '\n' >>"$receipts/$name.log"
  "$@" >>"$receipts/$name.log" 2>&1 || rc=$?
  sha256sum "$receipts/$name.log" >>"$receipts/logs.sha256"
  if ((rc)); then
    echo "FAIL $name exit=$rc" | tee -a "$receipts/summary"
    tail -15 "$receipts/$name.log"
    exit "$rc"
  fi
  echo "PASS $name exit=0" | tee -a "$receipts/summary"
}
step isolation bash -ec 'test "$(id -u)" = 65534; test "$(ls /sys/class/net)" = lo; test -z "$(git status --porcelain)"'
step toolchain bash -ec 'nim --version; nimble --version; cc --version; git --version; python3 --version; nim --version | grep -F "Version 2.4.0 ["'
step whitespace git diff --check 7a5ae5c635845b37931811fc179fb4ba4f42df7d HEAD
# Lot L1 replaced the proprietary freeze with the Apache-2.0 gate.
step legal python3 scripts/qa/check_apache_license.py
step metadata grep -Ex 'license[[:space:]]*=[[:space:]]*"Apache-2.0"' nimagent.nimble
printf '[]\n' >"$NIMBLE_DIR/packages_official.json"
step sqlite python3 -c 'import sqlite3; print(sqlite3.sqlite_version)'
step exhaustive nimble --useSystemNim --offline -y test
step a1 bash scripts/qa/ci_external.sh --inside
if [[ -f scripts/qa/a2_ci.sh ]]; then
  # Keep the integrated receipt distinct from the A2 child recipe.
  step a2 bash scripts/qa/a2_ci.sh --inside
fi
echo 'SKIPPED live inference: no authorized API budget' >>"$receipts/summary"

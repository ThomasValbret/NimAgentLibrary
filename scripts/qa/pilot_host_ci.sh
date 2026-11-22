#!/usr/bin/env bash
# Host follow-up to integration_ci.sh. Reuse its exact installed-package binaries.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(realpath "${1:?provide the CI work directory printed by integration_ci.sh}")
sha=$(git rev-parse HEAD)
[[ -z $(git status --porcelain) ]]
[[ $(head -1 "$work/integration-receipt/summary") == "$sha" ]]
[[ $(git -c safe.directory="$work/source" -C "$work/source" rev-parse HEAD) == "$sha" ]]
out=$(mktemp -d "${TMPDIR:-/tmp}/nimagent-pilot-host.XXXXXXXX")
echo "Host receipts: $out"
mkdir -m 700 "$out/home"
echo "$sha" >"$out/summary"
step() {
  local label=$1 rc=0
  shift
  printf '%q ' "$@" >"$out/$label.log"
  printf '\n' >>"$out/$label.log"
  env -i PATH=/usr/local/bin:/usr/bin:/bin HOME="$out/home" LC_ALL=C.UTF-8 \
    PYTHONDONTWRITEBYTECODE=1 "$@" >>"$out/$label.log" 2>&1 || rc=$?
  sha256sum "$out/$label.log" >>"$out/logs.sha256"
  if ((rc)); then
    echo "FAIL $label exit=$rc" | tee -a "$out/summary"
    tail -20 "$out/$label.log"
    return "$rc"
  fi
  echo "PASS $label exit=0" | tee -a "$out/summary"
}
step versions docker version --format '{{.Client.Version}} / {{.Server.Version}}'
step image docker image inspect --format '{{.Id}} {{.Os}} {{.Architecture}}' \
  nimlang/nim@sha256:e35e49da9bb8a5d4562f9c4f8afc1945c9cdeb525b2a9b3e76431d0556ac0c8f
step hashes sha256sum "$work/pair" "$work/nimagent-confine"
step confinement python3 "$work/source/tests/confined_process_acceptance.py" "$work/nimagent-confine"
step smoke python3 "$work/consumer/campaign/test_smoke.py" "$work/pair" "$out/development"
echo 'SKIPPED real inference, zero budget' >>"$out/summary"

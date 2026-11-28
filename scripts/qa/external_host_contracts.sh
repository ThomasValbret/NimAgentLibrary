#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$(mktemp -d "${TMPDIR:-/tmp}/nimagent-host-qualification.XXXXXXXX")
echo "Evidence $out"
mkdir -p "$out/pkg" "$out/consumer" "$out/state/approvals"
export NIMBLE_DIR="$out/pkg"
unset NIMAGENT_SRC NIMPATH
git rev-parse HEAD
nim --version
nimble --version
echo '[]' >"$out/pkg/packages_official.json"
nimble --useSystemNim --offline -y install >"$out/install.log" 2>&1
cp tests/consumers/external_hosts/*.nim tests/consumers/sdk_async/void_alias.nim tests/provider_attempt_receipts.py "$out/consumer/"
cd "$out/consumer"
pkg=$(nimble --offline path nimagent | tail -n 1)
case "$pkg" in "$NIMBLE_DIR"/pkgs2/*) ;; *) exit 1 ;; esac
echo "Installed $pkg"
sha256sum *.nim *.py
for b in void_alias invocation approvals receipts; do
  profile=offline
  if [[ "$b" == receipts ]]; then profile=openai; fi
  nim c -d:nimagentProfile=$profile --nimblePath:"$out/pkg/pkgs2" --nimcache:"$out/cache-$b" "$b.nim" >"$out/$b.build" 2>&1
done
./void_alias >"$out/legacy.run"
./invocation >"$out/invocation.run"
./approvals "$out/state/approvals" create >"$out/approval-create.run"
./approvals "$out/state/approvals" resume >"$out/approval-resume.run"
python3 provider_attempt_receipts.py "$PWD/receipts" "$out/state" >"$out/receipts.run"
sha256sum "$out"/*.run

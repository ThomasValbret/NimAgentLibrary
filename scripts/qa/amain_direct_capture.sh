#!/usr/bin/env bash
# HTTPS-direct A-main with optional private exchange capture (no proxy).
# Requires: authorized key under CAMPAIGN/.keys/, Nim 2.4+, envelope still valid.
# Each launch writes a distinct evidence directory and keeps prior trials.
# Usage: from a source checkout that contains the repair journey sources.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CAMPAIGN="${NIMAGENT_QUAL_DIR:-/opt/NimAgentLibrary-qualification/20261119-postv3-api}"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
OUT="${NIMAGENT_CAPTURE_OUT:-$CAMPAIGN/R/amain-direct-capture-$STAMP}"
WS="$CAMPAIGN/workspace/A-main-direct-capture-$STAMP"
KEY_FILE=""
for candidate in "$CAMPAIGN/.keys/openai_api_key" "$CAMPAIGN/.keys/OPENAI_API_KEY" "$CAMPAIGN/.openai_api_key"; do
  if [[ -f "$candidate" ]]; then KEY_FILE="$candidate"; break; fi
done
NIM="${NIM:-/root/.choosenim/toolchains/nim-2.4.0/bin/nim}"
export PATH="$(dirname "$NIM"):$PATH"

if [[ -z "$KEY_FILE" ]]; then
  echo "missing key under $CAMPAIGN/.keys/ — ask Quentin for an authorized envelope" >&2
  exit 2
fi

PACKAGE_SHA="$(git -C "$ROOT" rev-parse HEAD)"
mkdir -p "$CAMPAIGN/R" "$CAMPAIGN/workspace" "$OUT"
chmod 700 "$OUT" 2>/dev/null || true

rm -rf "$WS"
python3 "$ROOT/tests/wave3_verify.py" prepare --case A-main --root "$WS"
# work tools require a real Git checkout (same as prior campaign workspaces).
git -C "$WS" init -q
git -C "$WS" config user.email "qa@localhost"
git -C "$WS" config user.name "qa"
git -C "$WS" add -A
git -C "$WS" commit -q -m "A-main fixture"
VERIFY_WRAPPER="$OUT/verify_a_main.py"
cat >"$VERIFY_WRAPPER" <<PY
import subprocess, sys
r = subprocess.run([sys.executable, "$ROOT/tests/wave3_verify.py",
                    "verify-a", "--case", "A-main", "--root", "$WS"])
sys.exit(r.returncode)
PY

PKG="$OUT/packages"
mkdir -p "$PKG"
( cd "$ROOT" && nimble --nimbleDir:"$PKG" -y install )

CONSUMER="$OUT/consumer"
mkdir -p "$CONSUMER"
for f in journey_api_provider.nim example_usage_repair.nim repair_stop_report.nim; do
  cp "$ROOT/examples/$f" "$CONSUMER/"
done
mv "$CONSUMER/example_usage_repair.nim" "$CONSUMER/repair.nim"

nim c -d:ssl -d:nimagentProfile=openai \
  --nimblePath:"$PKG/pkgs2" --nimcache:"$OUT/nimcache" \
  -o:"$OUT/repair" "$CONSUMER/repair.nim"

export OPENAI_API_KEY="$(cat "$KEY_FILE")"
export NIMAGENT_CAMPAIGN_PROVIDER=openai
export NIMAGENT_API_MODEL="${NIMAGENT_API_MODEL:-gpt-4o-mini}"
export OPENAI_BASE_URL="${OPENAI_BASE_URL:-https://api.openai.com/v1}"
if [[ -n "${NIMAGENT_API_TEMPERATURE:-}" ]]; then
  export NIMAGENT_API_TEMPERATURE
  TEMP_META="$NIMAGENT_API_TEMPERATURE"
else
  unset NIMAGENT_API_TEMPERATURE || true
  TEMP_META="(unset)"
fi
export NIMAGENT_API_MAX_TOKENS="${NIMAGENT_API_MAX_TOKENS:-4096}"
export NIMAGENT_API_MAX_POSTS="${NIMAGENT_API_MAX_POSTS:-8}"

CAPTURE="$OUT/exchanges.jsonl"
# Private artefact: create empty file mode 0600 before the binary appends.
umask 077
: >"$CAPTURE"
chmod 600 "$CAPTURE"
export NIMAGENT_CAPTURE_EXCHANGES="$CAPTURE"

REQUEST="$(cat "$WS/request.txt")"
python3 - <<PY
import json
from pathlib import Path
Path("$OUT/meta.json").write_text(json.dumps({
  "package_sha": "$PACKAGE_SHA",
  "model": "$NIMAGENT_API_MODEL",
  "base_url": "$OPENAI_BASE_URL",
  "temperature": "$TEMP_META",
  "transport": "https-direct",
  "key_file": ".keys/(private)",
  "capture_scrub": "Authorization lines and sk-* prefixes only; other secrets may remain",
  "capture_permissions": "0600",
}, indent=2) + "\n")
PY

set +e
"$OUT/repair" "$WS" "project/catalog.py" "$VERIFY_WRAPPER" "$REQUEST" \
  >"$OUT/stdout.txt" 2>"$OUT/stderr.txt"
bin_ec=$?
set -e
echo "binary_exit=$bin_ec" | tee "$OUT/exit.txt"

# Independent verifier on the workspace after the journey (host gate).
set +e
python3 "$ROOT/tests/wave3_verify.py" verify-a --case A-main --root "$WS" \
  >"$OUT/independent_verify.stdout" 2>"$OUT/independent_verify.stderr"
ind_ec=$?
set -e
echo "independent_verify_exit=$ind_ec" | tee -a "$OUT/exit.txt"

stop_kind="$(grep -E '^RepairStop: kind=' "$OUT/stdout.txt" | tail -1 | sed 's/^RepairStop: kind=//;s/ .*//')"
echo "stop_kind=${stop_kind:-unknown}" | tee -a "$OUT/exit.txt"

# Scrub check: no raw long sk- material in the private capture.
final_ec=0
if [[ "$bin_ec" -ne 0 ]]; then
  final_ec=1
fi
if [[ "$ind_ec" -ne 0 ]]; then
  echo "independent verifier rejected the workspace after the journey" | tee -a "$OUT/exit.txt"
  final_ec=1
fi
if [[ "${stop_kind:-}" != "verified" ]]; then
  echo "repair stop kind is not verified (rsCompleted alone is not enough)" | tee -a "$OUT/exit.txt"
  final_ec=1
fi
if [[ -s "$CAPTURE" ]] && grep -E 'sk-[A-Za-z0-9_-]{20,}' "$CAPTURE" >/dev/null 2>&1; then
  echo "CAPTURE LEAKED KEY MATERIAL" >&2
  final_ec=3
fi
chmod 600 "$CAPTURE" 2>/dev/null || true
echo "wrote $OUT (package $PACKAGE_SHA) final_exit=$final_ec"
# Point a stable symlink at the latest run without deleting priors.
ln -sfn "$(basename "$OUT")" "$CAMPAIGN/R/amain-direct-capture-latest"
exit "$final_ec"

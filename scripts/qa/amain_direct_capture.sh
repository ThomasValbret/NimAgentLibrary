#!/usr/bin/env bash
# HTTPS-direct A-main with redacted exchange capture (no proxy).
# Requires: authorized OPENAI_API_KEY, Nim 2.4+, envelope still valid.
# Usage: from a source checkout that contains the repair journey sources.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CAMPAIGN="${NIMAGENT_QUAL_DIR:-/opt/NimAgentLibrary-qualification/20261119-postv3-api}"
WS="$CAMPAIGN/workspace/A-main-direct-capture"
OUT="$CAMPAIGN/R/amain-direct-capture"
KEY_FILE="$CAMPAIGN/.openai_api_key"
NIM="${NIM:-/root/.choosenim/toolchains/nim-2.4.0/bin/nim}"
export PATH="$(dirname "$NIM"):$PATH"

if [[ ! -f "$KEY_FILE" ]]; then
  echo "missing key file $KEY_FILE — ask Quentin for an authorized envelope" >&2
  exit 2
fi

PACKAGE_SHA="$(git -C "$ROOT" rev-parse HEAD)"
mkdir -p "$OUT" "$CAMPAIGN/workspace"
rm -rf "$WS"
python3 "$ROOT/tests/wave3_verify.py" prepare --case A-main --root "$WS"
# work tools require a real Git checkout (same as prior campaign workspaces).
git -C "$WS" init -q
git -C "$WS" config user.email "qa@localhost"
git -C "$WS" config user.name "qa"
git -C "$WS" add -A
git -C "$WS" commit -q -m "A-main fixture"
cat >"$CAMPAIGN/workspace/verify_a_main_capture.py" <<PY
import subprocess, sys
r = subprocess.run([sys.executable, "$ROOT/tests/wave3_verify.py",
                    "verify-a", "--case", "A-main", "--root", "$WS"])
sys.exit(r.returncode)
PY

PKG="$CAMPAIGN/workspace/packages-capture"
rm -rf "$PKG"
mkdir -p "$PKG"
( cd "$ROOT" && nimble --nimbleDir:"$PKG" -y install )

CONSUMER="$CAMPAIGN/workspace/consumer-capture"
rm -rf "$CONSUMER"
mkdir -p "$CONSUMER"
for f in journey_api_provider.nim example_usage_repair.nim repair_stop_report.nim; do
  cp "$ROOT/examples/$f" "$CONSUMER/"
done
# Installed-package consumer: rename example to repair.nim
mv "$CONSUMER/example_usage_repair.nim" "$CONSUMER/repair.nim"

nim c -d:ssl -d:nimagentProfile=openai \
  --nimblePath:"$PKG/pkgs2" --nimcache:"$OUT/nimcache" \
  -o:"$OUT/repair" "$CONSUMER/repair.nim"

export OPENAI_API_KEY="$(cat "$KEY_FILE")"
export NIMAGENT_CAMPAIGN_PROVIDER=openai
export NIMAGENT_API_MODEL="${NIMAGENT_API_MODEL:-gpt-4o-mini}"
export OPENAI_BASE_URL="${OPENAI_BASE_URL:-https://api.openai.com/v1}"
# Temperature: omit unless NIMAGENT_API_TEMPERATURE is set (empty = provider default).
if [[ -n "${NIMAGENT_API_TEMPERATURE:-}" ]]; then
  export NIMAGENT_API_TEMPERATURE
  TEMP_META="$NIMAGENT_API_TEMPERATURE"
else
  unset NIMAGENT_API_TEMPERATURE || true
  TEMP_META="(unset)"
fi
export NIMAGENT_API_MAX_TOKENS="${NIMAGENT_API_MAX_TOKENS:-4096}"
export NIMAGENT_API_MAX_POSTS="${NIMAGENT_API_MAX_POSTS:-8}"
export NIMAGENT_CAPTURE_EXCHANGES="$OUT/exchanges.jsonl"
: >"$NIMAGENT_CAPTURE_EXCHANGES"

REQUEST="$(cat "$WS/request.txt")"
echo "{\"package_sha\":\"$PACKAGE_SHA\",\"model\":\"$NIMAGENT_API_MODEL\",\"base_url\":\"$OPENAI_BASE_URL\",\"temperature\":\"$TEMP_META\",\"transport\":\"https-direct\"}" \
  >"$OUT/meta.json"

set +e
"$OUT/repair" "$WS" "project/catalog.py" "$CAMPAIGN/workspace/verify_a_main_capture.py" "$REQUEST" \
  >"$OUT/stdout.txt" 2>"$OUT/stderr.txt"
ec=$?
set -e
echo "exit=$ec" | tee "$OUT/exit.txt"
# Confirm scrub: no raw sk-proj material
if grep -E 'sk-[A-Za-z0-9_-]{20,}' "$NIMAGENT_CAPTURE_EXCHANGES" >/dev/null 2>&1; then
  echo "CAPTURE LEAKED KEY MATERIAL" >&2
  exit 3
fi
echo "wrote $OUT (package $PACKAGE_SHA)"

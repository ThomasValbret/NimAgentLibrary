#!/usr/bin/env bash
# HTTPS-direct A-main with optional private exchange capture (no proxy).
# Key: NIMAGENT_CAMPAIGN_API_KEY_FILE (explicit) or CAMPAIGN/.keys/openai_api_key only.
# Does not search /opt/.keys. Destination must be https://api.openai.com/v1.
# Each launch creates a non-colliding evidence directory; refuses an existing OUT.
# Usage: from a source checkout that contains the repair journey sources.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CAMPAIGN="${NIMAGENT_QUAL_DIR:-/opt/NimAgentLibrary-qualification/20261119-postv3-api}"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
NIM="${NIM:-/root/.choosenim/toolchains/nim-2.4.0/bin/nim}"
export PATH="$(dirname "$NIM"):$PATH"
umask 077

REQUIRED_BASE_URL="https://api.openai.com/v1"
AUTHORIZED_ENVELOPE_EUR="3"

# 1) Destination: fix to OpenAI direct or refuse a different inherited value — before any key load.
if [[ -n "${OPENAI_BASE_URL:-}" && "${OPENAI_BASE_URL}" != "$REQUIRED_BASE_URL" ]]; then
  echo "refuse incompatible OPENAI_BASE_URL=${OPENAI_BASE_URL}; HTTPS-direct recipe requires ${REQUIRED_BASE_URL}" >&2
  exit 2
fi
export OPENAI_BASE_URL="$REQUIRED_BASE_URL"

# 2) Key: explicit campaign designation, else only the campaign dedicated .keys file.
KEY_FILE=""
if [[ -n "${NIMAGENT_CAMPAIGN_API_KEY_FILE:-}" ]]; then
  KEY_FILE="$NIMAGENT_CAMPAIGN_API_KEY_FILE"
  if [[ ! -f "$KEY_FILE" ]]; then
    echo "refuse missing explicitly designated campaign key file: $KEY_FILE" >&2
    exit 2
  fi
else
  KEY_FILE="$CAMPAIGN/.keys/openai_api_key"
  if [[ ! -f "$KEY_FILE" ]]; then
    echo "refuse missing campaign key: $KEY_FILE (set NIMAGENT_CAMPAIGN_API_KEY_FILE or place the key there)" >&2
    exit 2
  fi
fi

mkdir -p "$CAMPAIGN/R" "$CAMPAIGN/workspace"
chmod 700 "$CAMPAIGN/R" 2>/dev/null || true

if [[ -n "${NIMAGENT_CAPTURE_OUT:-}" ]]; then
  OUT="$NIMAGENT_CAPTURE_OUT"
  if [[ -e "$OUT" ]]; then
    echo "refuse existing evidence directory: $OUT" >&2
    exit 2
  fi
  mkdir "$OUT"
else
  # mktemp guarantees a unique path; no collision with concurrent launches.
  OUT="$(mktemp -d "$CAMPAIGN/R/amain-direct-capture-${STAMP}-XXXXXX")"
fi
chmod 700 "$OUT"
WS="$CAMPAIGN/workspace/$(basename "$OUT")"
if [[ -e "$WS" ]]; then
  echo "refuse existing workspace: $WS" >&2
  exit 2
fi

PACKAGE_SHA="$(git -C "$ROOT" rev-parse HEAD)"
bin_ec=127
ind_ec=127
stop_kind="missing"
final_verdict="incomplete"
final_ec=1

write_verdict() {
  # Always persist host statuses before exiting (crash / missing RepairStop included).
  umask 077
  {
    echo "binary_exit=$bin_ec"
    echo "independent_verify_exit=$ind_ec"
    echo "stop_kind=$stop_kind"
    echo "final_verdict=$final_verdict"
    echo "final_exit=$final_ec"
    echo "package_sha=$PACKAGE_SHA"
    echo "out=$OUT"
  } >"$OUT/exit.txt"
  chmod 600 "$OUT/exit.txt" 2>/dev/null || true
  python3 - <<PY
import json
from pathlib import Path
Path("$OUT/verdict.json").write_text(json.dumps({
  "binary_exit": $bin_ec,
  "independent_verify_exit": $ind_ec,
  "stop_kind": "$stop_kind",
  "final_verdict": "$final_verdict",
  "final_exit": $final_ec,
  "package_sha": "$PACKAGE_SHA",
}, indent=2) + "\n")
Path("$OUT/verdict.json").chmod(0o600)
PY
  echo "wrote $OUT (package $PACKAGE_SHA) final_exit=$final_ec final_verdict=$final_verdict"
  ln -sfn "$(basename "$OUT")" "$CAMPAIGN/R/amain-direct-capture-latest" 2>/dev/null || true
}

on_exit() {
  local ec=$?
  if [[ ! -f "$OUT/exit.txt" ]]; then
    final_ec=$ec
    if [[ "$final_ec" -eq 0 ]]; then final_ec=1; fi
    final_verdict="aborted"
    write_verdict
  fi
}
trap on_exit EXIT

python3 "$ROOT/tests/wave3_verify.py" prepare --case A-main --root "$WS"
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
chmod 600 "$VERIFY_WRAPPER"

PKG="$OUT/packages"
mkdir -p "$PKG"
( cd "$ROOT" && nimble --nimbleDir:"$PKG" -y install )

CONSUMER="$OUT/consumer"
mkdir -p "$CONSUMER"
for f in journey_api_provider.nim example_usage_repair.nim repair_stop_report.nim capture_scrub.nim; do
  cp "$ROOT/examples/$f" "$CONSUMER/"
done
mv "$CONSUMER/example_usage_repair.nim" "$CONSUMER/repair.nim"

nim c -d:ssl -d:nimagentProfile=openai \
  --nimblePath:"$PKG/pkgs2" --nimcache:"$OUT/nimcache" \
  -o:"$OUT/repair" "$CONSUMER/repair.nim"

# Key loaded only after destination and key-path checks above.
export OPENAI_API_KEY="$(cat "$KEY_FILE")"
export NIMAGENT_CAMPAIGN_PROVIDER=openai
export NIMAGENT_API_MODEL="${NIMAGENT_API_MODEL:-gpt-4o-mini}"
export OPENAI_BASE_URL="$REQUIRED_BASE_URL"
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
: >"$CAPTURE"
chmod 600 "$CAPTURE"
export NIMAGENT_CAPTURE_EXCHANGES="$CAPTURE"

REQUEST="$(cat "$WS/request.txt")"
python3 - <<PY
import json
from pathlib import Path
p = Path("$OUT/meta.json")
p.write_text(json.dumps({
  "package_sha": "$PACKAGE_SHA",
  "model": "$NIMAGENT_API_MODEL",
  "base_url": "$REQUIRED_BASE_URL",
  "temperature": "$TEMP_META",
  "transport": "https-direct",
  "authorized_envelope_eur": float("$AUTHORIZED_ENVELOPE_EUR"),
  "authorized_envelope_note": "Quentin temporary grant envelope for this campaign (documentation)",
  "monetary_limit_enforced_by_script": False,
  "monetary_limit_note": "This script does not meter or stop spend; the 3 EUR figure is the authorized envelope only",
  "technical_limits_applied": {
    "OPENAI_BASE_URL": "$REQUIRED_BASE_URL",
    "NIMAGENT_API_MODEL": "$NIMAGENT_API_MODEL",
    "NIMAGENT_API_MAX_TOKENS": int("$NIMAGENT_API_MAX_TOKENS"),
    "NIMAGENT_API_MAX_POSTS": int("$NIMAGENT_API_MAX_POSTS"),
    "NIMAGENT_API_TEMPERATURE": "$TEMP_META",
    "key_resolution": "NIMAGENT_CAMPAIGN_API_KEY_FILE or CAMPAIGN/.keys/openai_api_key only",
  },
  "capture_scrub": "Authorization lines and sk-* prefixes only; other secrets may remain",
  "capture_permissions": "0600",
}, indent=2) + "\n")
p.chmod(0o600)
PY

set +e
"$OUT/repair" "$WS" "project/catalog.py" "$VERIFY_WRAPPER" "$REQUEST" \
  >"$OUT/stdout.txt" 2>"$OUT/stderr.txt"
bin_ec=$?
set -e
chmod 600 "$OUT/stdout.txt" "$OUT/stderr.txt" 2>/dev/null || true

set +e
python3 "$ROOT/tests/wave3_verify.py" verify-a --case A-main --root "$WS" \
  >"$OUT/independent_verify.stdout" 2>"$OUT/independent_verify.stderr"
ind_ec=$?
set -e
chmod 600 "$OUT/independent_verify.stdout" "$OUT/independent_verify.stderr" 2>/dev/null || true

if grep -E '^RepairStop: kind=' "$OUT/stdout.txt" >/dev/null 2>&1; then
  stop_kind="$(grep -E '^RepairStop: kind=' "$OUT/stdout.txt" | tail -1 | sed 's/^RepairStop: kind=//;s/ .*//')"
else
  stop_kind="missing"
fi

final_ec=0
final_verdict="verified"
if [[ "$bin_ec" -ne 0 ]]; then
  final_ec=1
  final_verdict="binary_failed"
fi
if [[ "$ind_ec" -ne 0 ]]; then
  final_ec=1
  final_verdict="independent_verify_failed"
fi
if [[ "$stop_kind" != "verified" ]]; then
  final_ec=1
  if [[ "$stop_kind" == "missing" ]]; then
    final_verdict="repair_stop_missing"
  else
    final_verdict="repair_not_verified"
  fi
fi
if [[ -s "$CAPTURE" ]] && grep -E 'sk-[A-Za-z0-9_-]{20,}' "$CAPTURE" >/dev/null 2>&1; then
  echo "CAPTURE LEAKED KEY MATERIAL" >&2
  final_ec=3
  final_verdict="capture_leak"
fi
chmod 600 "$CAPTURE" 2>/dev/null || true

write_verdict
trap - EXIT
exit "$final_ec"

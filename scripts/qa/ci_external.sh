#!/usr/bin/env bash
# Independent CI recipe for NimAgentLibrary (no GitHub-hosted runners required).
# Runs on a clean checkout in an isolated environment. Does not touch production
# secrets, Chiasme containers, or paid provider APIs.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"

RECEIPT_DIR="${NIMAGENT_CI_RECEIPT_DIR:-$ROOT/build/ci-external}"
mkdir -p "$RECEIPT_DIR"
RECEIPT="$RECEIPT_DIR/receipt.jsonl"
SUMMARY="$RECEIPT_DIR/summary.md"
: > "$RECEIPT"

export PATH="${NIMAGENT_NIM_BIN:-/root/.choosenim/toolchains/nim-2.4.0/bin}:$PATH"
export TMPDIR="${NIMAGENT_CI_TMPDIR:-/tmp/nimagent-ci-external-$$}"
mkdir -p "$TMPDIR"
NIMBLE_DIR="${NIMAGENT_CI_NIMBLE_DIR:-$TMPDIR/nimble}"
export NIMBLE_DIR
mkdir -p "$NIMBLE_DIR"

SHA="$(git rev-parse HEAD 2>/dev/null || echo unknown)"
DIRTY="$(git status --porcelain 2>/dev/null | wc -l | tr -d ' ')"
NIM_VER="$(nim --version 2>/dev/null | head -1 || echo 'nim missing')"

record() {
  local name="$1" status="$2" code="$3" log="$4" note="${5:-}"
  printf '{"sha":"%s","step":"%s","status":"%s","exit":%s,"log":"%s","note":"%s"}\n' \
    "$SHA" "$name" "$status" "$code" "$log" "$note" >> "$RECEIPT"
}

run_step() {
  local name="$1"
  shift
  local log="$RECEIPT_DIR/${name}.log"
  echo "=== $name ===" | tee "$log"
  set +e
  "$@" >>"$log" 2>&1
  local code=$?
  set -e
  if [[ $code -eq 0 ]]; then
    echo "PASS $name"
    record "$name" "PASS" "$code" "$log" ""
  else
    echo "FAIL $name exit=$code"
    record "$name" "FAIL" "$code" "$log" ""
    return "$code"
  fi
}

{
  echo "# CI externe NimAgent"
  echo
  echo "- SHA: \`$SHA\`"
  echo "- worktree dirty files: $DIRTY"
  echo "- toolchain: $NIM_VER"
  echo "- PATH nim: $(command -v nim || echo missing)"
  echo "- TMPDIR: $TMPDIR"
  echo "- started: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo
} > "$SUMMARY"

FAILS=0

run_step "toolchain_nim_2_4" bash -c 'nim --version | head -1 | grep -q "2.4.0"' || FAILS=$((FAILS+1))
run_step "git_diff_check" git diff --check || FAILS=$((FAILS+1))
run_step "test_autonomy_goals" nim c -r --path:src -d:ssl \
  -o:"$RECEIPT_DIR/test_autonomy_goals" tests/test_autonomy_goals.nim || FAILS=$((FAILS+1))
run_step "test_simple_procedures" nim c -r --path:src -d:ssl \
  -o:"$RECEIPT_DIR/test_simple_procedures" tests/test_simple_procedures.nim || FAILS=$((FAILS+1))
run_step "test_sdk_simple_api" nim c -r --path:src -d:ssl \
  -o:"$RECEIPT_DIR/test_sdk_simple_api" tests/test_sdk_simple_api.nim || FAILS=$((FAILS+1))
run_step "test_run_result" nim c -r --path:src -d:ssl \
  -o:"$RECEIPT_DIR/test_run_result" tests/test_run_result.nim || FAILS=$((FAILS+1))

run_step "example_autonomy_simple" nim c -r --path:src -d:ssl \
  -o:"$RECEIPT_DIR/example_autonomy_simple" examples/example_autonomy_simple.nim || FAILS=$((FAILS+1))
run_step "example_autonomy_durable" nim c -r --path:src -d:ssl \
  -o:"$RECEIPT_DIR/example_autonomy_durable" examples/example_autonomy_durable.nim || FAILS=$((FAILS+1))

# Profiles: offline facade compile + standard facade compile + openai profile compile
run_step "profile_offline_facade" nim c --path:src -d:nimagentNoNetwork -u:ssl \
  -o:"$RECEIPT_DIR/facade_offline" examples/example_autonomy_simple.nim || FAILS=$((FAILS+1))
run_step "profile_standard_facade" nim c --path:src -d:ssl \
  -o:"$RECEIPT_DIR/facade_standard" examples/example_autonomy_simple.nim || FAILS=$((FAILS+1))
run_step "profile_openai_compile" nim c --path:src -d:ssl -d:nimagentProfile=openai \
  -o:"$RECEIPT_DIR/facade_openai" examples/example_autonomy_simple.nim || FAILS=$((FAILS+1))

# Isolated consumer install (git archive → nimble develop path outside tree)
CONSUMER="$TMPDIR/consumer"
PKG="$TMPDIR/pkg"
rm -rf "$CONSUMER" "$PKG"
mkdir -p "$CONSUMER" "$PKG"
run_step "isolated_package_archive" bash -c "
  git archive --format=tar HEAD | tar -C '$PKG' -xf -
  cd '$PKG'
  nimble develop -y --nimbleDir:'$NIMBLE_DIR'
" || FAILS=$((FAILS+1))

cat > "$CONSUMER/consumer.nim" <<'EOF'
import std/options
import nimagent
llmTool "Adds two integers":
  proc add(a, b: int): int = a + b
proc main() =
  let agent = newAgent(offline = true, tools = [addTool()])
  doAssert agent.tools.hasTool("add")
  let g = agent.startGoal("consumer goal")
  doAssert g.requested == "consumer goal"
  doAssert agent.getGoal(g.id).isSome
main()
EOF
cat > "$CONSUMER/nimble.lock" <<'EOF'
EOF
run_step "isolated_consumer_compile" bash -c "
  cd '$CONSUMER'
  nim c --path:'$PKG/src' -d:ssl -o:'$RECEIPT_DIR/consumer' consumer.nim
" || FAILS=$((FAILS+1))

# Provider call guard: autonomy suite must not touch network (already offline/scripted)
run_step "no_provider_in_deterministics" bash -c '
  grep -R "api.openai.com\|api.anthropic.com\|generativelanguage.googleapis.com" \
    tests/test_autonomy_goals.nim examples/example_autonomy_simple.nim \
    examples/example_autonomy_durable.nim >/dev/null 2>&1 && exit 1 || exit 0
' || FAILS=$((FAILS+1))

{
  echo
  echo "## Steps"
  echo
  echo "| Step | Status | Exit |"
  echo "|---|---|---|"
  while IFS= read -r line; do
    step=$(echo "$line" | sed -n 's/.*"step":"\([^"]*\)".*/\1/p')
    status=$(echo "$line" | sed -n 's/.*"status":"\([^"]*\)".*/\1/p')
    code=$(echo "$line" | sed -n 's/.*"exit":\([0-9]*\).*/\1/p')
    echo "| $step | $status | $code |"
  done < "$RECEIPT"
  echo
  echo "## Limits"
  echo
  echo "- Deterministic fixtures do not measure real LLM quality."
  echo "- GitHub-hosted runners are not used; \`runner_id=0\` is not treated as a test failure."
  echo "- No paid provider API calls are made by this recipe."
  echo "- Temporary artefacts under \`$RECEIPT_DIR\` and \`$TMPDIR\` are not versioned proofs."
  echo
  if [[ $FAILS -eq 0 ]]; then
    echo "**Verdict: PASS** on SHA \`$SHA\`"
  else
    echo "**Verdict: FAIL** ($FAILS step(s)) on SHA \`$SHA\`"
  fi
  echo
  echo "- finished: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
} >> "$SUMMARY"

echo "Receipt: $RECEIPT"
echo "Summary: $SUMMARY"
exit "$FAILS"

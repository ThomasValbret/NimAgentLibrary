#!/usr/bin/env bash
# Trusted host launcher, using the same pinned no-network Docker recipe as A1.
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ ${1:-} != --inside ]]; then
  [[ -z $(git status --porcelain) ]] || { echo "Commit candidate first"; exit 1; }
  out=$(mktemp -d "${TMPDIR:-/tmp}/nimagent-a2-ci.XXXXXXXX")
  mkdir "$out/work"
  chmod 777 "$out/work" # host parent is private
  git bundle create "$out/source.bundle" HEAD
  chmod 444 "$out/source.bundle"
  echo "Receipts: $out/work/receipts"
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
      git checkout -q --detach FETCH_HEAD; exec bash scripts/qa/a2_ci.sh --inside'
fi
receipts=/work/receipts
mkdir -p "$receipts" "$NIMBLE_DIR" /work/consumer
git rev-parse HEAD >"$receipts/summary"
step() {
  local name=$1 rc=0
  shift
  printf '%q ' "$@" >"$receipts/$name.log"
  printf '\n' >>"$receipts/$name.log"
  "$@" >>"$receipts/$name.log" 2>&1 || rc=$?
  if ((rc)); then
    echo "FAIL $name exit=$rc" | tee -a "$receipts/summary"
    tail -15 "$receipts/$name.log"
    exit "$rc"
  fi
  echo "PASS $name exit=0" | tee -a "$receipts/summary"
}
step isolation bash -ec 'id; ls /sys/class/net; test "$(id -u)" != 0; test "$(ls /sys/class/net)" = lo; cp /bin/true "$TMPDIR/exec-probe"; "$TMPDIR/exec-probe"; test -z "$(git status --porcelain)"'
step compiler bash -ec 'nim --version; nimble --version; python3 --version; git --version; nim --version | grep -F "Version 2.4.0 ["'
step diff git diff --check 7a5ae5c635845b37931811fc179fb4ba4f42df7d HEAD
for suite in test_work_tools test_code_zero test_core_and_cli; do
  step "$suite" nim c -r --path:src "-o:/work/$suite" "tests/$suite.nim"
done
step benchmark nim c -r -d:nimAllocStats --path:src -o:/work/bench tests/test_editing_comparison.nim "$receipts/rows.json"
printf '[]\n' >"$NIMBLE_DIR/packages_official.json"
step install nimble --offline --useSystemNim -y install
step consumer_dependencies python3 scripts/qa/consumer_dependencies.py /work/source "$receipts/dependencies.json"
cp tests/accept_provider_turn.nim tests/accept_usage_projection.nim /work/consumer/
cp tests/consumers/sdk_capabilities/main.nim /work/consumer/usage_bridge.nim
cp examples/composition/*.nim tests/test_installed_composition.nim tests/accept_composed_editor.nim tests/accept_behavior_{resume,switch}.nim tests/accept_{corrective,normalized}_lookup.nim /work/consumer/
cd /work/consumer
package=("--nimblePath:$NIMBLE_DIR/pkgs2" "-d:nimagentProfile=offline")
step provider_turn_build nim c -d:ssl "--nimblePath:$NIMBLE_DIR/pkgs2" accept_provider_turn.nim
step provider_turn_recovery python3 /work/source/scripts/qa/provider_turns.py ./accept_provider_turn
step usage_projection_build nim c "${package[@]}" --listFullPaths:on --processing:filenames accept_usage_projection.nim
step usage_projection_no_http bash -ec '! grep -E "import: .*/(httpclient|net)\.nim " "$1"' _ "$receipts/usage_projection_build.log"
step usage_projection_record ./accept_usage_projection record /work/usage-queue
step usage_projection_drain ./accept_usage_projection drain /work/usage-queue
for profile in offline openai standard; do
  step "usage_bridge_$profile" nim c -r "--nimblePath:$NIMBLE_DIR/pkgs2" "-d:nimagentProfile=$profile" usage_bridge.nim
done
step b3_installed_lookup nim c -r "${package[@]}" accept_normalized_lookup.nim
step b3_installed_build nim c "${package[@]}" progressive.nim
step corrective_editor nim c "${package[@]}" corrective_editor.nim
step corrective_lookup nim c -r "${package[@]}" accept_corrective_lookup.nim
step b3_replay_build nim c "${package[@]}" -o:/work/b3-replay /work/source/examples/comparison/replay_normalization.nim
step b3_mechanics python3 /work/source/examples/comparison/test_normalization_replay.py /work/b3-replay
step b3_fixture_controls python3 /work/source/examples/comparison/test_normalization_controls.py /work/b3-replay "$receipts/b3-controls.json"
step corrective_resume_build nim c "${package[@]}" accept_behavior_resume.nim
step corrective_start ./accept_behavior_resume start /work/corrective-store
step corrective_resume ./accept_behavior_resume resume /work/corrective-store
git init -q /work/corrective-seed
printf 'repeated\nrepeated\n' >/work/corrective-seed/sample.txt
git -C /work/corrective-seed add sample.txt
git -C /work/corrective-seed -c user.name=Fixture -c user.email=fixture@invalid commit -qm fixture
step b3_installed_consumer ./progressive /work/corrective-seed
step composed_editor_build nim c "${package[@]}" accept_composed_editor.nim
for strategy in hashline patch; do
  git clone -q --no-hardlinks /work/corrective-seed "/work/composed-$strategy"
  for phase in write reopen; do
    step "composed_${strategy}_$phase" ./accept_composed_editor "$phase" "$strategy" "/work/composed-$strategy" "/work/composed-store-$strategy"
  done
done
step corrective_switch nim c -r "${package[@]}" accept_behavior_switch.nim /work/corrective-seed
for flag in -d:nimagentMinimal -d:nimagentProfile=offline -d:nimagentProfile=standard -d:nimagentProfile=openai; do
  step "adaptive_${flag#-d:}" nim c -r "--nimblePath:$NIMBLE_DIR/pkgs2" "$flag" adaptive.nim
done
git init -q /work/seed
printf 'func answer*(): int = 40\n' >/work/seed/sample.nim
printf 'import sample\ndoAssert answer() == 42, "fixture wrong answer"\n' >/work/seed/test_answer.nim
git -C /work/seed add sample.nim test_answer.nim
git -C /work/seed -c user.name=Fixture -c user.email=fixture@invalid commit -qm fixture
step red_oracle bash -ec '
  nim c --hints:off -o:/work/red /work/seed/test_answer.nim
  rc=0; /work/red >/work/red.log 2>&1 || rc=$?
  test "$rc" -eq 1; grep -F "fixture wrong answer" /work/red.log'
for profile in offline standard openai; do
  git clone -q --no-hardlinks /work/seed "/work/$profile"
  step "consumer_$profile" nim c -r "--nimblePath:$NIMBLE_DIR/pkgs2" "-d:nimagentProfile=$profile" \
    test_installed_composition.nim "/work/$profile" /work
  step "oracle_$profile" nim c -r --hints:off "-o:/work/oracle-$profile" "/work/$profile/test_answer.nim"
done
step durable_cli python3 -c '
import json, subprocess
def command(op, *args, code=0):
    r = subprocess.run(["./test_installed_composition", "--cli", "/work/cli-storage", "--goal", op, *args],
                       capture_output=True, text=True)
    assert r.returncode == code, (r.stdout, r.stderr)
    return json.loads(r.stdout)
goal = command("start", "Convert two hours")
ident = goal["id"]
assert command("list")[0]["id"] == ident
assert command("advance", ident)["message"] == "120"
assert command("show", ident)["phase"] == "completed_unverified"
assert command("cancel", ident, code=4)["attainment"] == "cancelled"
assert command("advance", ident, code=4)["attainment"] == "cancelled"
'
step prepare_openai nim c -r "--nimblePath:$NIMBLE_DIR/pkgs2" -d:nimagentProfile=openai \
  prepare_comparison.nim /work/seed sample.nim "change sample" fixture-model /work/prepared
step verify_preparation python3 -c '
import json, pathlib, sys
text=pathlib.Path(sys.argv[1]).read_text()
rows=json.loads(text[text.index("\n[\n"):])
a,b=rows
assert a["model"]==b["model"]=="fixture-model" and a["base"]==b["base"]
assert a["session"]!=b["session"] and a["workspace"]!=b["workspace"] and a["sends"]==b["sends"]==0
assert [x["function"]["name"] for x in a["schema"]]==[x["function"]["name"] for x in b["schema"]]
' "$receipts/prepare_openai.log"
step openai_wire nim c -r -d:ssl --path:/work/source/src -o:/work/wire /work/source/tests/test_providers_protocol.nim
cp -r /work/source/examples/comparison /work/consumer/campaign
cd /work/consumer/campaign
step installed_campaign nim c -d:ssl -d:nimagentProfile=openai "--nimblePath:$NIMBLE_DIR/pkgs2" -o:/work/pair pair.nim
step campaign_preparation python3 test_prepare.py /work/pair
step campaign_rolling_budget python3 test_rolling_budget.py
step oracle_status python3 test_oracle_status.py
step installed_confinement nim c "--nimblePath:$NIMBLE_DIR/pkgs2" -o:/work/nimagent-confine confinement_cli.nim

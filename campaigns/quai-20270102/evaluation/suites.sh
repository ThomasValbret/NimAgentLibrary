#!/bin/bash
set -euo pipefail
src=$(realpath "$1")
out=$(realpath "$2")
test "$(git -C "$src" rev-parse HEAD)" = 7d8af1aa3ead10208aec5b5240f386e64a3aacd9
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
git -C "$src" archive HEAD -- src tests config.nims | tar -xf - -C "$d"
cd "$d"
mkdir -p home build/tests
export HOME="$d/home"
ip link set lo up
for name in mission_trace_replay catalogue_coverage cognitive_procedures normalization adaptation work_tools multimodel_deliberation procedural_learning progressive_composition runtime_composition context_selection_deep autonomy_goals task_context_v1 diagnostic_export_privacy;do
 code=0
 timeout 180 nim c --parallelBuild:2 --hints:off --warnings:off -d:ssl --path:src --nimcache:"$d/cache" -o:build/tests/test_"$name" -r tests/test_"$name".nim > "$out/$name.txt" 2>&1 || code=$?
 printf '%s\t%s\t%s\n' "$name" "$code" "$(grep -cF '[OK]' "$out/$name.txt" || true)"
done

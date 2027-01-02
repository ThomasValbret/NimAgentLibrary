#!/bin/bash
set -eu
cd "$(dirname "$0")"
sdk=${SDK:-/home/work/NimAgentLibraryWork/NimAgentLibrary}
test "$(git -C "$sdk" rev-parse HEAD)" = 7d8af1aa3ead10208aec5b5240f386e64a3aacd9
mkdir -p bin
for a in temoin plan methodes finalisation progressif declare hashline; do
  nim c --parallelBuild:6 --path:"$sdk/src" --hints:off --warnings:off -d:ssl -d:withDiagnostics --nimcache:"$PWD/cache" -o:"bin/$a" "agents/$a.nim"
done
for a in interface_tui interface_cli; do
  nim c --parallelBuild:6 --path:"$sdk/src" --hints:off --warnings:off -d:ssl -d:withCli --nimcache:"$PWD/cache/cli" -o:"bin/$a" "agents/$a.nim"
done

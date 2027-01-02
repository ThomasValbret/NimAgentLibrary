#!/bin/bash
set -eu
cd "$(dirname "$0")"
sdk=${SDK:-/home/work/NimAgentLibraryWork/NimAgentLibrary}
test "$(git -C "$sdk" rev-parse HEAD)" = 7d8af1aa3ead10208aec5b5240f386e64a3aacd9
mkdir -p bin
for file in agents/*.nim recette/relire.nim; do
  out=bin/$(basename "$file" .nim)
  nim c --parallelBuild:6 --path:"$sdk/src" --hints:off --warnings:off -d:ssl -d:withDiagnostics --nimcache:"$PWD/cache/core" -o:"$out" "$file"
  sha256sum "$out"
done

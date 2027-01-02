#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
sdk=${SDK:-/home/work/NimAgentLibraryWork/NimAgentLibrary}
test "$(git -C "$sdk" rev-parse HEAD)" = 7d8af1aa3ead10208aec5b5240f386e64a3aacd9
mkdir -p bin
nim c --parallelBuild:6 --path:"$sdk/src" --hints:off --warnings:off -d:ssl -d:withDiagnostics --nimcache:"$PWD/cache/core" -o:bin/rapport_deep recette/rapport_deep.nim

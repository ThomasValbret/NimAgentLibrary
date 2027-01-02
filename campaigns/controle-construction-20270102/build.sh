#!/bin/bash
set -eu
cd "$(dirname "$0")"
sdk=${SDK:-/home/work/NimAgentLibraryWork/NimAgentLibrary}
test "$(git -C "$sdk" rev-parse HEAD)" = 7d8af1aa3ead10208aec5b5240f386e64a3aacd9
mkdir -p bin
for file in agents/limite agents/etendu agents/veille agents/direct agents/direct_court agents/profil agents/luna recette/relire agents/interface_cli agents/interface_tui; do
  opt=withDiagnostics
  cache=core
  if [[ "$file" == agents/interface* ]]; then opt=withCli; cache=cli; fi
  nim c --parallelBuild:6 --path:"$sdk/src" --hints:off --warnings:off -d:ssl -d:"$opt" --nimcache:"$PWD/cache/$cache" -o:"bin/$(basename "$file")" "$file.nim"
  sha256sum "bin/$(basename "$file")"
done

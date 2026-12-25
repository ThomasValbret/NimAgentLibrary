#!/usr/bin/env bash
# The official previous-version download page links to this release.
# https://nim-lang.org/install.html (Linux x86_64, Nim 2.4.0)
set -euo pipefail
test "$(uname -s)" = Linux
test "$(uname -m)" = x86_64
revision=14991af742d0833503741fd9a0918133d1bcf8a4
asset=nim-2.4.0-linux_x64.tar.xz
base="https://github.com/nim-lang/nightlies/releases/download/2026-10-28-version-2-4-$revision"
root=$(mktemp -d "${RUNNER_TEMP:?}/nimagent-nim-2.4.0.XXXXXX")
trap 'rm -rf -- "$root"' EXIT
download() {
  curl --fail --location --retry 3 --retry-all-errors --connect-timeout 10 \
    --max-time 120 --retry-max-time 240 --output "$2" "$1"
}
# SHA-256 from the official GitHub release asset metadata (same release
# and commit as the verified macOS downloads). Pin locally so a missing
# checksum asset or replaced binary cannot silently change the toolchain.
digest=23c1c83d9031c498a2b3ad0bce153b8905710d04eb5922cf8ebd8f9d12125743
download "$base/$asset" "$root/$asset"
printf '%s  %s\n' "$digest" "$root/$asset" | sha256sum --check
mkdir "$root/toolchain"
tar -xf "$root/$asset" -C "$root/toolchain" --strip-components=1
bin="$root/toolchain/bin"
test -x "$bin/nim"
test -x "$bin/nimble"
test -f "$root/toolchain/lib/system.nim"
version=$("$bin/nim" --version)
printf '%s\n' "$version"
grep -Eq '^Nim Compiler Version 2\.4\.0 \[Linux: amd64\]' <<< "$version"
grep -Fx "git hash: $revision" <<< "$version"
"$bin/nimble" --version
mkdir -p "$HOME/.nimble/bin"
printf '%s\n' "$HOME/.nimble/bin" "$bin" >> "${GITHUB_PATH:?}"
rm -f -- "$root/$asset"
trap - EXIT

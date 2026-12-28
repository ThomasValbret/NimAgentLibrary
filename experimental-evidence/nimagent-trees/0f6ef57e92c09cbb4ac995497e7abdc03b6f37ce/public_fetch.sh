#!/usr/bin/env bash
# Linux, Nim 2.4, libcurl.so.4 with asynchronous DNS, OpenSSL, iproute2, Python 3.
# Requires permission to create a network and mount namespace.
set -euo pipefail
cd "$(dirname "$0")/../.."
qa=$(mktemp -d)
trap 'rm -rf "$qa"' EXIT
nim c --path:src -o:"$qa/probe" tests/web_fetch_probe.nim
unshare --mount --net --propagation private python3 tests/public_fetch_fixture.py "$qa"

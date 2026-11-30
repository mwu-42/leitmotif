#!/bin/bash
# leitmotif's checks, headless: Sources/Core, Sources/PC and Tests/ built into one program and run on a synthetic
# Messages database made in a scratch folder. Nothing here reads the real chat.db, asks for a
# permission, or sends a message (sending is a dry run).
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build/test
# Never the last good build's binary: if this doesn't compile, the checks fail.
rm -f build/test/leitmotif-tests
compiled=0
# shellcheck disable=SC2046
swiftc -Onone -j "$(sysctl -n hw.ncpu)" -swift-version 5 -parse-as-library \
    -target "$(uname -m)-apple-macos26.0" \
    $(find Sources/Core Sources/PC Tests -name '*.swift' | sort) \
    -o build/test/leitmotif-tests > build/test/compile.log 2>&1 || compiled=$?
grep -v -E "warning: '(NSArchiver|archivedData)" build/test/compile.log | grep -E 'error|warning' || true
[[ $compiled -eq 0 && -x build/test/leitmotif-tests ]] || { echo "✗ the checks didn't compile"; exit 1; }
scratch=$(mktemp -d "${TMPDIR:-/tmp}/leitmotif-tests.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
LEITMOTIF_HOME="$scratch/home" LEITMOTIF_CHATDB="$scratch/chat.db" build/test/leitmotif-tests

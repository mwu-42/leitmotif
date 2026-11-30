#!/bin/bash
# leitmotif's checks, headless: Sources/Core and Tests/ built into one program and run on a synthetic
# Messages database made in a scratch folder. Nothing here reads the real chat.db, asks for a
# permission, or sends a message (sending is a dry run).
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build/test
# shellcheck disable=SC2046
swiftc -Onone -swift-version 5 -parse-as-library \
    -target "$(uname -m)-apple-macos26.0" \
    $(find Sources/Core Tests -name '*.swift' | sort) \
    -o build/test/leitmotif-tests 2>&1 | grep -v -E "warning: '(NSArchiver|archivedData)" | grep -E 'error|warning' || true
[[ -x build/test/leitmotif-tests ]] || exit 1
scratch=$(mktemp -d "${TMPDIR:-/tmp}/leitmotif-tests.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
LEITMOTIF_HOME="$scratch/home" LEITMOTIF_CHATDB="$scratch/chat.db" build/test/leitmotif-tests

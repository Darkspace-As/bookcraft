#!/usr/bin/env bash
# Linux SwiftPM only. The test process uses _exit on its own private fixtures.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
swift build -j 5 --product bookcraft
bin="$(swift build --show-bin-path)"
swiftc -parse-as-library -I "$bin/Modules" -I Sources/CZlib Scripts/check-interruption.swift "$bin"/BookCore.build/*.o -lz -o "$work/check"
status=0
"$work/check" interrupt "$work" || status=$?
if [[ "$status" != 86 ]]; then
    echo "Expected the fixture to interrupt itself after persisting the running job, got $status." >&2
    exit 1
fi
"$work/check" recover "$work"

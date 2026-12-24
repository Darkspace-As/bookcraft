#!/usr/bin/env bash
# Linux SwiftPM. To compare with a checkout that predates visualReader, copy
# both benchmark files into that checkout and pass --legacy.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
flags=(-D REUSABLE)
if [[ "${1:-}" == "--legacy" ]]; then flags=(); fi
swift --version
swift build -c release -j 5 --product bookcraft
bin="$(swift build -c release --show-bin-path)"
swiftc -O "${flags[@]}" -I "$bin/Modules" -I Sources/CZlib Scripts/benchmark-reading.swift "$bin"/BookCore.build/*.o -lz -o "$work/reading"
"$work/reading"

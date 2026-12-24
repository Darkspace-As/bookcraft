#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
swift --version
swift build -c release --product bookcraft
bin="$(swift build -c release --show-bin-path)"
swiftc -O -I "$bin/Modules" -I Sources/CZlib Scripts/benchmark-refinement.swift "$bin"/BookCore.build/*.o -lz -o "$work/benchmark"
echo "operation trial value seconds"
"$work/benchmark"

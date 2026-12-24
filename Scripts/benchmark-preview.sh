#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build
bin="$(swift build --show-bin-path)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
swiftc -I "$bin/Modules" -I Sources/CZlib Scripts/BenchmarkPreview.swift "$bin"/BookCore.build/*.o -lz -o "$scratch/bench"
"$scratch/bench"

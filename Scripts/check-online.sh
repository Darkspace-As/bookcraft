#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build
bin="$(swift build --show-bin-path)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
swiftc -parse-as-library -I "$bin/Modules" -I Sources/CZlib Scripts/OnlineChecks.swift "$bin"/BookCore.build/*.o -lz -o "$scratch/check"
"$scratch/check" "$@"

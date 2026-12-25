#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build
bin="$(swift build --show-bin-path)"
scratch="$(mktemp -d ./.bookcraft-online.XXXXXXXX)"
trap 'rm -rf "$scratch"' EXIT
swiftc -parse-as-library -I "$bin/Modules" -I Sources/CZlib Scripts/OnlineChecks.swift "$bin"/BookCore.build/*.o -lz -o "$scratch/check"
# Temporary products contain live metadata. Never upload them or retain failed samples.
unset BOOKCRAFT_CHECK_PRODUCTS
if [[ -n "${EPUBCHECK_JAR:-}" ]]; then
  export BOOKCRAFT_CHECK_PRODUCTS="$scratch"
fi
status=0
"$scratch/check" "$@" || status=$?
if [[ -n "${EPUBCHECK_JAR:-}" ]]; then
  for sample in "$scratch"/*.epub; do
    [[ -f "$sample" ]] || continue
    echo "Checking $(basename "$sample")"
    java -jar "$EPUBCHECK_JAR" "$sample" || status=1
  done
fi
exit "$status"

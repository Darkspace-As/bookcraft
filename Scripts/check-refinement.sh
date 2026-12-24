#!/usr/bin/env bash
# Additional integration fixture using Linux SwiftPM object files.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -n "${EPUBCHECK_JAR:-}" ]]; then
  checker=(java -jar "$EPUBCHECK_JAR")
else
  checker=(epubcheck)
fi
"${checker[@]}" --version
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
swift build --product bookcraft
bin="$(swift build --show-bin-path)"
swiftc -I "$bin/Modules" -I Sources/CZlib Scripts/check-refinement.swift "$bin"/BookCore.build/*.o -lz -o "$out/check"
printf '原创正文\n最新网址\n其他内容\n' > "$out/original.txt"
"$bin/bookcraft" "$out/original.txt" "$out/original.epub"
python3 Scripts/fixture-epub.py make "$out/original.epub" "$out/notes.epub"
"$out/check" "$out/notes.epub" "$out/refined.epub"
"${checker[@]}" "$out/refined.epub"

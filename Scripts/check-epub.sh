#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -n "${EPUBCHECK_JAR:-}" ]]; then
  checker=(java -jar "$EPUBCHECK_JAR")
elif command -v epubcheck >/dev/null 2>&1; then
  checker=(epubcheck)
else
  echo 'EPUBCheck not installed; independent EPUB validation cannot run.' >&2
  exit 1
fi
"${checker[@]}" --version
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
printf '第一章\n山间 & <雨>。\n第二章\n正文。\n第三章\n结束。\n' > "$tmp/input.txt"
printf '{"chaptersPerVolume":2,"detectChapters":true,"trimTrailingWhitespace":false,"collapseBlankLines":false,"joinWrappedLines":false,"replacements":[],"script":"none"}' > "$tmp/plan.json"
printf '{"typography":{"indent":2,"lineHeight":1.8,"paragraphSpacing":0.6},"frontPages":[{"theme":"classic","subtitle":"原创测试","imprint":"BookCraft","foreground":"#223344","background":"#F6EFE1","sealText":"原创典藏","sealColor":"#A44236","componentSpacing":0.8}],"infoPage":{"synopsis":"测试简介","edition":"测试版","showChapterCount":true}}' > "$tmp/design.json"
swift build --product bookcraft
cli="$(swift build --show-bin-path)/bookcraft"
"$cli" "$tmp/input.txt" "$tmp/basic.epub"
"$cli" "$tmp/input.txt" "$tmp/volumes.epub" --plan="$tmp/plan.json" --confirm-changes
"$cli" "$tmp/input.txt" "$tmp/designed.epub" --plan="$tmp/plan.json" --confirm-changes --design="$tmp/design.json"
"$cli" "$tmp/designed.epub" "$tmp/preserved.epub"
cmp "$tmp/designed.epub" "$tmp/preserved.epub"
python3 Scripts/fixture-epub.py make "$tmp/basic.epub" "$tmp/notes.epub"
"$cli" "$tmp/notes.epub" "$tmp/notes-designed.epub" --design="$tmp/design.json"
python3 Scripts/fixture-epub.py verify "$tmp/notes.epub" "$tmp/notes-designed.epub"
for file in basic volumes designed preserved notes notes-designed; do
  echo "Checking $file.epub"
  "${checker[@]}" "$tmp/$file.epub"
done

#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift --version
swift test
if [[ "$(uname -s)" == Darwin ]]; then
  xcodebuild -version
  xcodebuild -project BookCraft.xcodeproj -scheme BookCraft -configuration Debug -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
else
  swiftc -frontend -parse App/*.swift
  echo 'Apple SDK build unavailable on this platform; NOT an iOS build pass.'
fi
if command -v epubcheck >/dev/null 2>&1; then
  tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
  printf '第一章\n正文\n' > "$tmp/input.txt"
  swift run bookcraft "$tmp/input.txt" "$tmp/output.epub" --front-page
  epubcheck "$tmp/output.epub"
else
  echo 'EPUBCheck unavailable; independent EPUB conformance gate remains open.'
fi

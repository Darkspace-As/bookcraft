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
if [[ -n "${EPUBCHECK_JAR:-}" ]] || command -v epubcheck >/dev/null 2>&1; then
  bash Scripts/check-epub.sh
else
  echo 'EPUBCheck unavailable locally; independent conformance runs in a separate CI job.'
fi

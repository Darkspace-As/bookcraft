#!/usr/bin/env bash
set -euo pipefail
app="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
mkdir -p "$2"; out="$(cd "$2" && pwd)"
plist="$app/Info.plist"
test -d "$app"; test -f "$plist"
read_plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$plist"; }
[[ "$(read_plist CFBundleIdentifier)" == com.darkspace.bookcraft ]]
[[ "$(read_plist CFBundleShortVersionString)" == 1.0.7 ]]
[[ "$(read_plist CFBundleVersion)" == 107 ]]
[[ "$(read_plist MinimumOSVersion)" == 17.0 ]]
exe="$(read_plist CFBundleExecutable)"
[[ "$(lipo -archs "$app/$exe")" == arm64 ]]
test -f "$app/PrivacyInfo.xcprivacy"
test -f "$app/Assets.car"
[[ "$(read_plist UIFileSharingEnabled)" == true ]]
[[ "$(read_plist LSSupportsOpeningDocumentsInPlace)" == true ]]
/usr/libexec/PlistBuddy -c "Print :CFBundleDocumentTypes:0:LSItemContentTypes:0" "$plist" | grep -x org.idpf.epub-container
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
mkdir "$work/Payload"
ditto "$app" "$work/Payload/BookCraft.app"
# This is an unsigned archive, not an App Store or signed distribution IPA.
ipa="$out/BookCraft-1.0.7-unsigned.ipa"
test ! -e "$ipa"
(cd "$work" && zip -qry "$ipa" Payload)
unzip -tq "$ipa"
unzip -Z1 "$ipa" | grep -x 'Payload/BookCraft.app/Info.plist' >/dev/null
(cd "$out" && shasum -a 256 BookCraft-1.0.7-unsigned.ipa > SHA256SUMS.txt)
printf 'Version: 1.0.7 (107)\nBundle: com.darkspace.bookcraft\nMinimum iOS: 17.0\nArchitecture: arm64\nSigning: unsigned; requires compatible signing before installation\nCommit: %s\n' "$(git rev-parse HEAD)" > "$out/BUILD-INFO.txt"
ls -lh "$out"

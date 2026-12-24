#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname -s)" == Darwin ]] || { echo 'Apple simulator runtime required' >&2; exit 1; }
work="$(mktemp -d)"
created=""
cleanup() {
  if [[ -n "$created" ]]; then
    xcrun simctl shutdown "$created" || true
    xcrun simctl delete "$created" || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT
# Use an isolated simulator instead of erasing or modifying a user's existing device.
xcrun simctl list runtimes -j > "$work/runtimes.json"
xcrun simctl list devicetypes -j > "$work/types.json"
runtime="$(python3 - "$work/runtimes.json" <<'PY'
import json,sys
runtimes=[r for r in json.load(open(sys.argv[1]))['runtimes'] if r.get('isAvailable') and r['identifier'].startswith('com.apple.CoreSimulator.SimRuntime.iOS-')]
runtimes=[r for r in runtimes if r['version'].split('.')[0]=='26']
assert runtimes, 'No available iOS 26 simulator runtime'
print(max(runtimes,key=lambda r: tuple(map(int,r['version'].split('.'))))['identifier'])
PY
)"
type="$(python3 - "$work/types.json" <<'PY'
import json,sys
for t in json.load(open(sys.argv[1]))['devicetypes']:
    if t['name']=='iPhone 16':
        print(t['identifier']); break
else:
    raise SystemExit('iPhone 16 simulator type unavailable')
PY
)"
created="$(xcrun simctl create 'BookCraft CI smoke' "$type" "$runtime")"
xcrun simctl boot "$created"
xcrun simctl bootstatus "$created" -b
xcodebuild -project BookCraft.xcodeproj -scheme BookCraft -configuration Release -destination "id=$created" -derivedDataPath "$work/simulator" CODE_SIGNING_ALLOWED=NO build
app="$work/simulator/Build/Products/Release-iphonesimulator/BookCraft.app"
test -d "$app"
xcrun simctl install "$created" "$app"
xcrun simctl launch "$created" com.darkspace.bookcraft --bookcraft-import-smoke --bookcraft-picker-smoke
# Check that the application has not immediately exited or crashed.
sleep 5
xcrun simctl spawn "$created" launchctl list | grep -E '^[[:space:]]*[1-9][0-9]*[[:space:]].*UIKitApplication:com\.darkspace\.bookcraft' >/dev/null
xcrun simctl io "$created" screenshot "$work/launch.png"
data="$(xcrun simctl get_app_container "$created" com.darkspace.bookcraft data)"
logs="$data/Library/Application Support/BookCraftLogs"
for attempt in $(seq 1 40); do
  if [[ -f "$logs/import-smoke.txt" && -f "$logs/activity.txt" ]] && grep -q '原生文件选择器已显示' "$logs/activity.txt"; then break; fi
  sleep 1
done
if [[ -f "$logs/activity.txt" ]]; then cat "$logs/activity.txt"; fi
grep -x PASS "$logs/import-smoke.txt"
grep -q '导入入口点击' "$logs/activity.txt"
grep -q '原生文件选择器已显示' "$logs/activity.txt"
xcrun simctl io "$created" screenshot "$work/picker.png"
if [[ -n "${BOOKCRAFT_UI_CAPTURE_DIR:-}" ]]; then
  mkdir -p "$BOOKCRAFT_UI_CAPTURE_DIR"
  cp "$work/launch.png" "$work/picker.png" "$BOOKCRAFT_UI_CAPTURE_DIR/"
fi
echo 'In-app import/export diagnostic and native picker presentation passed. This launch-argument test is not an automated tap or external-file selection test.'
# The independent device build no longer needs the simulator's memory or CPU.
xcrun simctl shutdown "$created"
xcrun simctl delete "$created"
created=""
# Verify the release device compilation without creating a signed archive or IPA.
xcodebuild -project BookCraft.xcodeproj -scheme BookCraft -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$work/device" CODE_SIGNING_ALLOWED=NO build
echo 'Unsigned device Release build succeeded; signing and installation remain separate.'

if [[ -n "${BOOKCRAFT_PACKAGE_DIR:-}" ]]; then
  bash Scripts/package-ios.sh "$work/device/Build/Products/Release-iphoneos/BookCraft.app" "$BOOKCRAFT_PACKAGE_DIR"
fi

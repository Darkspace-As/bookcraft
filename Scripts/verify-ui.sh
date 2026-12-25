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
out="${BOOKCRAFT_UI_CAPTURE_DIR:?set a new capture directory}"
mkdir -p "$out"
status=0
extra=()
if [[ "${BOOKCRAFT_OBSERVE_QIMAO:-false}" == true ]]; then
  extra+=('OTHER_SWIFT_FLAGS=$(inherited) -D OBSERVE_QIMAO')
fi
xcodebuild test -project BookCraft.xcodeproj -scheme BookCraft -configuration Debug \
  -destination "id=$created" -derivedDataPath "$work/debug" -parallel-testing-enabled NO ONLY_ACTIVE_ARCH=YES \
  ${extra[@]+"${extra[@]}"} -resultBundlePath "$work/UI.xcresult" || status=$?
if [[ -d "$work/UI.xcresult" ]]; then
  xcrun xcresulttool export attachments --path "$work/UI.xcresult" --output-path "$out/screens"
fi
# A negative site observation is a genuine result. A missing observation
# means the simulator never ran the requested check.
if [[ "$status" == 0 && "${BOOKCRAFT_OBSERVE_QIMAO:-false}" == true ]]; then
  if ! grep -r -a -q 'QIMAO_LIVE_OBSERVATION 1809361:' "$out/screens" ||
     ! grep -r -a -q 'QIMAO_INDEX_OBSERVATION 1809361:' "$out/screens" ||
     ! grep -r -a -q 'QIMAO_OUTSIDE_OBSERVATION 222767:' "$out/screens"; then
    echo 'Missing simulator observation for the requested public work.' >&2
    exit 1
  fi
fi
exit "$status"

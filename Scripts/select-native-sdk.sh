#!/usr/bin/env bash
set -euo pipefail
# Fail closed if the runner cannot build the native iOS 26 appearance.
selected="$(python3 - <<'PY'
import glob,re
paths=[]
for p in glob.glob('/Applications/Xcode_26*.app'):
    m=re.fullmatch(r'/Applications/Xcode_(26(?:\.\d+){0,2})\.app',p)
    if m:
        paths.append((tuple(map(int,m.group(1).split('.'))),p))
if not paths:
    raise SystemExit('Xcode 26 SDK unavailable on this runner')
print(max(paths)[1]+'/Contents/Developer')
PY
)"
sudo xcode-select -s "$selected"
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version | grep -E '^26(\.|$)'
xcrun --sdk iphonesimulator --show-sdk-version | grep -E '^26(\.|$)'

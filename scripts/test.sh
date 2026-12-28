#!/bin/bash
# アプリのテストを、使えるシミュレーターで動かす。使い方: scripts/test.sh [シミュレーターの ID]
set -euo pipefail
cd "$(dirname "$0")/.."
device=${1:-$(xcrun simctl list devices available -j | python3 -c '
import json, sys
runtimes = json.load(sys.stdin)["devices"]
phones = [d["udid"] for name in sorted(runtimes) if "iOS" in name for d in runtimes[name] if "iPhone" in d["name"]]
print(phones[-1] if phones else "")')}
[ -n "$device" ] || { echo "iPhone のシミュレーターがありません。" >&2; exit 1; }
xcodebuild test -project WebClassMobile.xcodeproj -scheme WebClassMobile -destination "id=$device" \
  -derivedDataPath "${DERIVED_DATA:-build/test}" CODE_SIGNING_ALLOWED=NO

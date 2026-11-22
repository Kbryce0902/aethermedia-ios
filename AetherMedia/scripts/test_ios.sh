#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != "Darwin" ]] || ! command -v xcodebuild >/dev/null; then
  echo "iOS simulator tests require a Mac with full Xcode." >&2
  exit 1
fi
if [[ -n "${AETHER_SIMULATOR_ID:-}" ]]; then
  destination="id=$AETHER_SIMULATOR_ID"
else
  destination="id=$(xcrun simctl list devices available --json | python3 -c '
import json,sys
catalog=json.load(sys.stdin)["devices"]
for runtime, devices in reversed(list(catalog.items())):
    if "iOS" not in runtime: continue
    phones=[d for d in devices if d.get("isAvailable") and d["name"].startswith("iPhone")]
    if phones:
        print(phones[0]["udid"]);sys.exit(0)
sys.exit("No available iPhone simulator. Install one in Xcode > Settings > Components.")
')"
fi
mkdir -p build
scheme=AetherMedia
if [[ "${1:-}" == "--playback-flow" ]]; then
  scheme=AetherMediaPlaybackFlow
  python3 scripts/playback_fixture_server.py > build/playback-fixture-server.log 2>&1 &
  fixture_pid=$!
  trap 'kill "$fixture_pid" 2>/dev/null || true' EXIT
  ready=0
  for _ in {1..20}; do
    if curl --fail --silent --range 0-15 http://127.0.0.1:18764/controls.mkv --output /dev/null; then
      ready=1
      break
    fi
    sleep 0.2
  done
  if [[ "$ready" != "1" ]] || ! kill -0 "$fixture_pid" 2>/dev/null; then
    cat build/playback-fixture-server.log >&2
    exit 1
  fi
fi
# Result bundle paths must be new; keep earlier runs intact.
result_path="build/${scheme}-$(date +%Y%m%d-%H%M%S).xcresult"
xcodebuild -project AetherMedia.xcodeproj -scheme "$scheme" \
  -configuration Debug -destination "$destination" \
  -derivedDataPath build/DerivedData -resultBundlePath "$result_path" \
  -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO test

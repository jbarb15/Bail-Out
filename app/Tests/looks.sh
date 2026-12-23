#!/bin/bash
# Pictures of the app's screens in a simulated iPad.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/looks
id=$(xcrun simctl list devices available -j | python3 -c "
import json, sys
all = [d for r, l in json.load(sys.stdin)['devices'].items() if 'iOS' in r for d in l if 'iPad' in d['name']]
all.sort(key=lambda d: ('Air' not in d['name'], '11' not in d['name']))
print(all[0]['udid'])")
xcrun simctl boot "$id" || true
xcrun simctl bootstatus "$id" -b >/dev/null
xcrun simctl install "$id" build/sim/Build/Products/Debug-iphonesimulator/BailOut.app
for look in setup ready live asking trouble settings; do
  SIMCTL_CHILD_BAIL_LOOK=$look xcrun simctl launch --terminate-running-process "$id" app.bailout.taptest >/dev/null
  sleep 3
  xcrun simctl io "$id" screenshot --type=jpeg "build/looks/$look.jpg" >/dev/null
done
# The natural voice, for real: downloaded, unpacked, and a few sentences said into files.
home=$(xcrun simctl get_app_container "$id" app.bailout.taptest data)
SIMCTL_CHILD_BAIL_LOOK=voice xcrun simctl launch --terminate-running-process "$id" app.bailout.taptest >/dev/null
for _ in $(seq 90); do [ -f "$home/Documents/voice.txt" ] && break; sleep 2; done
cat "$home/Documents/voice.txt"
cp "$home"/Documents/voice* build/looks/
xcrun simctl spawn "$id" launchctl list | grep -c bailout
ls -la build/looks

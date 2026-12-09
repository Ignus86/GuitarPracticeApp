#!/usr/bin/env bash
# Builds the app and runs unit + UI tests on the newest available iPad simulator.
# Usage: scripts/ci/ios-test.sh   (run from repo root, after `xcodegen generate`)
set -euo pipefail

UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
devices = json.load(sys.stdin)["devices"]
def version(runtime):
    m = re.search(r"iOS-(\d+)-(\d+)", runtime)
    return (int(m.group(1)), int(m.group(2))) if m else (0, 0)
ipads = [(version(rt), d["name"], d["udid"])
         for rt, ds in devices.items() if "iOS" in rt
         for d in ds if d["name"].startswith("iPad")]
if not ipads:
    sys.exit("No iPad simulator available")
ipads.sort(key=lambda t: (t[0], "Pro" in t[1]))
print(ipads[-1][2])
')
echo "Using simulator $UDID"

rm -rf build/TestResults.xcresult

FORMATTER="cat"
if command -v xcbeautify >/dev/null 2>&1; then
  FORMATTER="xcbeautify --renderer github-actions"
fi

xcodebuild test \
  -project GuitarPractice.xcodeproj \
  -scheme GuitarPractice \
  -destination "id=$UDID" \
  -derivedDataPath build/DerivedData \
  -resultBundlePath build/TestResults.xcresult \
  CODE_SIGN_IDENTITY="-" \
  | $FORMATTER

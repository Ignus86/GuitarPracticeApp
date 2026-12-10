#!/usr/bin/env bash
# Builds the app and runs unit + UI tests on an iPad simulator whose iOS runtime
# is supported by the selected Xcode (runtime version <= iphonesimulator SDK version).
# Usage: scripts/ci/ios-test.sh   (run from repo root, after `xcodegen generate`)
set -euo pipefail

SDK_VERSION=$(xcrun --sdk iphonesimulator --show-sdk-version)
echo "iphonesimulator SDK: $SDK_VERSION"

UDID=$(xcrun simctl list devices available -j | SDK_VERSION="$SDK_VERSION" python3 -c '
import json, os, re, sys
sdk = tuple(int(x) for x in os.environ["SDK_VERSION"].split(".")[:2])
devices = json.load(sys.stdin)["devices"]
def version(runtime):
    m = re.search(r"iOS-(\d+)-(\d+)", runtime)
    return (int(m.group(1)), int(m.group(2))) if m else (0, 0)
ipads = [(version(rt), d["name"], d["udid"])
         for rt, ds in devices.items() if "iOS" in rt and version(rt) <= sdk
         for d in ds if d["name"].startswith("iPad")]
if not ipads:
    sys.exit("No iPad simulator available for SDK %s" % os.environ["SDK_VERSION"])
ipads.sort(key=lambda t: (t[0], "Pro" in t[1]))
v, name, udid = ipads[-1]
print("Using %s (iOS %d.%d)" % (name, *v), file=sys.stderr)
print(udid)
')

rm -rf build/*.xcresult

FORMATTER="cat"
if command -v xcbeautify >/dev/null 2>&1; then
  FORMATTER="xcbeautify --renderer github-actions"
fi

COMMON=(-project GuitarPractice.xcodeproj -scheme GuitarPractice -destination "id=$UDID" -derivedDataPath build/DerivedData)

xcodebuild build-for-testing "${COMMON[@]}" | $FORMATTER

# Unit tests: no retries, a failure is a real failure.
xcodebuild test-without-building "${COMMON[@]}" -only-testing:GuitarPracticeTests \
  -resultBundlePath build/UnitTests.xcresult | $FORMATTER

# UI tests: up to 3 runs, because hosted simulators occasionally refuse to launch the app.
xcodebuild test-without-building "${COMMON[@]}" -only-testing:GuitarPracticeUITests \
  -retry-tests-on-failure -test-iterations 3 \
  -resultBundlePath build/UITests.xcresult | $FORMATTER

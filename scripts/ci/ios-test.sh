#!/usr/bin/env bash
# Builds the app and runs unit + UI tests on an iPad simulator, a launch smoke test on an iPhone simulator,
# and a device build without signing. Simulators are picked among those whose iOS runtime is supported by
# the selected Xcode (runtime version <= iphonesimulator SDK version).
# Usage: scripts/ci/ios-test.sh   (run from repo root, after `xcodegen generate`)
set -euo pipefail

SDK_VERSION=$(xcrun --sdk iphonesimulator --show-sdk-version)
echo "iphonesimulator SDK: $SDK_VERSION"

# Newest available simulator whose name starts with $1 (iPad: prefers non-Pro for speed).
pick() {
  xcrun simctl list devices available -j | SDK_VERSION="$SDK_VERSION" PREFIX="$1" python3 -c '
import json, os, re, sys
sdk = tuple(int(x) for x in os.environ["SDK_VERSION"].split(".")[:2])
prefix = os.environ["PREFIX"]
devices = json.load(sys.stdin)["devices"]
def version(runtime):
    m = re.search(r"iOS-(\d+)-(\d+)", runtime)
    return (int(m.group(1)), int(m.group(2))) if m else (0, 0)
found = [(version(rt), d["name"], d["udid"])
         for rt, ds in devices.items() if "iOS" in rt and version(rt) <= sdk
         for d in ds if d["name"].startswith(prefix)]
if not found:
    sys.exit("No %s simulator available for SDK %s" % (prefix, os.environ["SDK_VERSION"]))
found.sort(key=lambda t: (t[0], "Pro" in t[1]))
v, name, udid = found[-1]
print("Using %s (iOS %d.%d)" % (name, *v), file=sys.stderr)
print(udid)
'
}

IPAD=$(pick iPad)
IPHONE=$(pick iPhone)

rm -rf build/*.xcresult

FORMATTER="cat"
if command -v xcbeautify >/dev/null 2>&1; then
  FORMATTER="xcbeautify --renderer github-actions"
fi

BASE=(-project GuitarPractice.xcodeproj -scheme GuitarPractice -derivedDataPath build/DerivedData)
COMMON=("${BASE[@]}" -destination "id=$IPAD")

xcodebuild build-for-testing "${COMMON[@]}" | $FORMATTER

# Unit tests: no retries, a failure is a real failure.
xcodebuild test-without-building "${COMMON[@]}" -only-testing:GuitarPracticeTests \
  -resultBundlePath build/UnitTests.xcresult | $FORMATTER

# UI tests: up to 3 runs, because hosted simulators occasionally refuse to launch the app.
xcodebuild test-without-building "${COMMON[@]}" -only-testing:GuitarPracticeUITests \
  -retry-tests-on-failure -test-iterations 3 \
  -resultBundlePath build/UITests.xcresult | $FORMATTER

# iPhone: the app must work there too (smoke test: launch and import flow).
xcodebuild test "${BASE[@]}" -destination "id=$IPHONE" \
  -only-testing:GuitarPracticeUITests/LaunchUITests \
  -retry-tests-on-failure -test-iterations 3 \
  -resultBundlePath build/iPhoneTests.xcresult | $FORMATTER

# Device build (arm64, Release like TestFlight, no signing): the code paths used only on a real iPad must compile.
xcodebuild build "${BASE[@]}" -configuration Release -destination "generic/platform=iOS" CODE_SIGNING_ALLOWED=NO | $FORMATTER
plutil -lint scripts/ci/ExportOptions.plist

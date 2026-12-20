#!/bin/bash
# Build and verify an ad-hoc signed FieldCam Simulator app, launch it on a real iOS Simulator with
# FieldCam's deterministic simulated sensor channel, run the XCUITest flow, then validate the ZIP
# the UI test produced through the real capture pipeline.
#
# Runs on macOS with Xcode. Simulator signing is ad-hoc ("Sign to Run Locally"); this is not a
# device/App Store signing identity.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

DERIVED_DATA="${DERIVED_DATA:-DerivedData}"
OUT="artifacts/simulator"
RESULT_BUNDLE="$OUT/FieldCamUITests.xcresult"
rm -rf "$OUT"
mkdir -p "$OUT"

echo "== Selecting an available iPhone Simulator =="
SIM_LINE="$(xcrun simctl list devices available | grep -E '^[[:space:]]+iPhone' | head -n 1 || true)"
if [ -z "$SIM_LINE" ]; then
  echo "No available iPhone Simulator found. Available devices:" >&2
  xcrun simctl list devices available >&2 || true
  exit 1
fi
SIM_UDID="$(printf '%s\n' "$SIM_LINE" | sed -E 's/.*\(([0-9A-Fa-f-]{36})\).*/\1/')"
if ! printf '%s' "$SIM_UDID" | grep -Eq '^[0-9A-Fa-f-]{36}$'; then
  echo "Could not parse simulator UDID from: $SIM_LINE" >&2
  exit 1
fi
echo "Selected simulator: $SIM_LINE"
echo "Simulator UDID: $SIM_UDID"
xcodebuild -version | tee "$OUT/xcode-version.log"
swift --version | tee "$OUT/swift-version.log"

xcrun simctl boot "$SIM_UDID" 2>/dev/null || true
xcrun simctl bootstatus "$SIM_UDID" -b

echo "== Building ad-hoc signed FieldCam for the Simulator =="
set -o pipefail
xcodebuild \
  -project FieldCam.xcodeproj \
  -scheme FieldCam \
  -configuration Debug \
  -destination "platform=iOS Simulator,id=$SIM_UDID" \
  -derivedDataPath "$DERIVED_DATA" \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=YES \
  CODE_SIGNING_ALLOWED=YES \
  build 2>&1 | tee "$OUT/xcodebuild-signed.log"

APP="$DERIVED_DATA/Build/Products/Debug-iphonesimulator/FieldCam.app"
if [ ! -d "$APP" ]; then
  echo "Expected signed app bundle at $APP" >&2
  exit 1
fi

echo "== Verifying the code signature =="
codesign --verify --deep --strict --verbose=2 "$APP" 2>&1 | tee "$OUT/codesign-verify.log"
codesign -dvvv "$APP" > "$OUT/codesign-info.log" 2>&1 || true
codesign -d --entitlements :- "$APP" > "$OUT/codesign-entitlements.plist" 2>&1 || true
if ! grep -q 'Signature=adhoc' "$OUT/codesign-info.log"; then
  echo "Expected an ad-hoc signed simulator build; see $OUT/codesign-info.log" >&2
  cat "$OUT/codesign-info.log" >&2
  exit 1
fi
ditto -c -k --keepParent "$APP" "$OUT/FieldCam-simulator-adhoc-signed.zip"
shasum -a 256 "$OUT/FieldCam-simulator-adhoc-signed.zip" | tee "$OUT/FieldCam-simulator-adhoc-signed.zip.sha256"

echo "== Installing and launching the signed app with the simulated sensor channel =="
xcrun simctl uninstall "$SIM_UDID" com.fieldcam.app >/dev/null 2>&1 || true
xcrun simctl install "$SIM_UDID" "$APP"
SIMCTL_CHILD_FIELDCAM_SIMULATION=1 \
SIMCTL_CHILD_FIELDCAM_SIM_SCENARIO=walk \
SIMCTL_CHILD_FIELDCAM_SIM_SEED=24680 \
SIMCTL_CHILD_FIELDCAM_SIM_RATE=20 \
SIMCTL_CHILD_FIELDCAM_SIM_LAT=10.7769 \
SIMCTL_CHILD_FIELDCAM_SIM_LON=106.7009 \
SIMCTL_CHILD_FIELDCAM_SIM_NOISE=1.0 \
xcrun simctl launch "$SIM_UDID" com.fieldcam.app | tee "$OUT/simctl-launch.log"
sleep 6
xcrun simctl io "$SIM_UDID" screenshot "$OUT/simulator-camera-simulated.png" >/dev/null 2>&1 || true
xcrun simctl terminate "$SIM_UDID" com.fieldcam.app >/dev/null 2>&1 || true

echo "== Running XCUITest (signed app, live simulator, simulated sensor channel) =="
set +e
xcodebuild \
  -project FieldCam.xcodeproj \
  -scheme FieldCam \
  -configuration Debug \
  -destination "platform=iOS Simulator,id=$SIM_UDID" \
  -destination-timeout 180 \
  -derivedDataPath "$DERIVED_DATA" \
  -only-testing:FieldCamUITests \
  -parallel-testing-enabled NO \
  -resultBundlePath "$RESULT_BUNDLE" \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=YES \
  CODE_SIGNING_ALLOWED=YES \
  test 2>&1 | tee "$OUT/xcodebuild-uitest.log"
TEST_STATUS=${PIPESTATUS[0]}
set -e
echo "xcodebuild test exit status: $TEST_STATUS"

if [ -d "$RESULT_BUNDLE" ]; then
  if xcrun xcresulttool get test-results summary --path "$RESULT_BUNDLE" --format json > "$OUT/uitest-summary.json" 2> "$OUT/xcresulttool-summary.err"; then
    echo "Wrote $OUT/uitest-summary.json"
  else
    echo "WARNING: could not summarize xcresult; see $OUT/xcresulttool-summary.err" >&2
  fi
  rm -rf "$OUT/uitest-attachments"
  xcrun xcresulttool export attachments --path "$RESULT_BUNDLE" --output-path "$OUT/uitest-attachments" > "$OUT/xcresulttool-attachments.log" 2>&1 || \
    echo "WARNING: could not export xcresult attachments; see $OUT/xcresulttool-attachments.log" >&2
else
  echo "WARNING: xcodebuild did not produce $RESULT_BUNDLE" >&2
fi

if [ "$TEST_STATUS" -ne 0 ]; then
  xcrun simctl spawn "$SIM_UDID" log show --last 10m --style compact \
    --predicate 'process == "FieldCam" OR process == "FieldCamUITests-Runner" OR process == "FieldCamUITests"' \
    > "$OUT/simulator-fieldcam-log.txt" 2>&1 || true
  FAILED_CONTAINER="$(xcrun simctl get_app_container "$SIM_UDID" com.fieldcam.app data 2>/dev/null || true)"
  if [ -n "$FAILED_CONTAINER" ] && [ -d "$FAILED_CONTAINER/Documents/FieldCam" ]; then
    rm -rf "$OUT/app-container-library"
    cp -R "$FAILED_CONTAINER/Documents/FieldCam" "$OUT/app-container-library"
  fi
  echo "UI tests failed (xcodebuild exit $TEST_STATUS). Evidence is under $OUT." >&2
  exit "$TEST_STATUS"
fi

echo "== Copying and validating the capture written inside the Simulator app container =="
CONTAINER="$(xcrun simctl get_app_container "$SIM_UDID" com.fieldcam.app data)"
if [ -d "$CONTAINER/Documents/FieldCam" ]; then
  rm -rf "$OUT/app-container-library"
  cp -R "$CONTAINER/Documents/FieldCam" "$OUT/app-container-library"
  printf '%s\n' "$CONTAINER" > "$OUT/app-container-path.txt"
else
  echo "No Documents/FieldCam in app container: $CONTAINER" >&2
  find "$CONTAINER" -maxdepth 4 -print >&2 || true
  exit 1
fi
python3 Tools/validate_simulator_capture.py \
  --library "$OUT/app-container-library" \
  --scenario walk \
  --seed 24680 \
  --rate 20 \
  --report "$OUT/simulator-capture-validation.json" \
  --copy-latest "$OUT/FieldCam-simulated-walk-capture.zip" \
  2>&1 | tee "$OUT/simulator-capture-validation.log"

echo "Simulator build, code-signature check, UI test, and simulated-capture validation passed."

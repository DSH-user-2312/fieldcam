#!/bin/bash
# Build and verify ad-hoc signed FieldCam Simulator apps, run the separate FieldCamVirtualDevice
# app with its deterministic virtual devices, execute the XCUITest flow, then validate the ZIP the
# test produced through the app's normal capture pipeline.
#
# FieldCam (production) and FieldCamVirtualDevice share app sources but use different device
# backends. The production target contains no simulator engine; only the virtual target is driven
# by FIELDCAM_VDEV_* launch-environment configuration.
#
# Runs on macOS with Xcode. Simulator signing is ad-hoc ("Sign to Run Locally"); this is not a
# device/App Store signing identity.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

DERIVED_DATA="${DERIVED_DATA:-DerivedData}"
OUT="artifacts/simulator"
RESULT_BUNDLE="$OUT/FieldCamUITests.xcresult"
PRODUCTION_BUNDLE_ID="com.fieldcam.app"
VIRTUAL_BUNDLE_ID="com.fieldcam.app.virtual"
rm -rf "$OUT"
mkdir -p "$OUT"

echo "== Selecting an iPhone 12 Pro Max Simulator =="
# Match the physical test phone when the runner image already offers that simulator.
SIM_LINE="$(xcrun simctl list devices available | grep -E '^[[:space:]]+iPhone 12 Pro Max \(' | head -n 1 || true)"
if [ -z "$SIM_LINE" ]; then
  echo "No existing iPhone 12 Pro Max simulator; creating one with the installed iOS runtime."
  DEVICE_TYPE_ID="$(xcrun simctl list devicetypes | grep -F 'iPhone 12 Pro Max (' | sed -nE 's/.*\(([^)]+)\).*/\1/p' | head -n 1 || true)"
  RUNTIME_ID="$(xcrun simctl list runtimes available | grep -E '^iOS ' | awk '{for(i=1;i<=NF;i++) if($i ~ /^com\.apple\.CoreSimulator\.SimRuntime\.iOS/) {print $i; exit}}' || true)"
  if [ -n "$DEVICE_TYPE_ID" ] && [ -n "$RUNTIME_ID" ]; then
    CREATED_UDID="$(xcrun simctl create "FieldCam iPhone 12 Pro Max" "$DEVICE_TYPE_ID" "$RUNTIME_ID" 2>/dev/null || true)"
    if printf '%s' "$CREATED_UDID" | grep -Eq '^[0-9A-Fa-f-]{36}$'; then
      echo "Created iPhone 12 Pro Max simulator $CREATED_UDID with $RUNTIME_ID"
      SIM_LINE="    iPhone 12 Pro Max ($CREATED_UDID) (Shutdown)"
    fi
  fi
fi
if [ -z "$SIM_LINE" ]; then
  echo "WARNING: iPhone 12 Pro Max simulator is unavailable; falling back to the first available iPhone." >&2
  SIM_LINE="$(xcrun simctl list devices available | grep -E '^[[:space:]]+iPhone' | head -n 1 || true)"
fi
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
echo "Selected simulator: $SIM_LINE" | tee "$OUT/simulator-selection.txt"
echo "Simulator UDID: $SIM_UDID" | tee -a "$OUT/simulator-selection.txt"
xcodebuild -version | tee "$OUT/xcode-version.log"
swift --version | tee "$OUT/swift-version.log"

xcrun simctl boot "$SIM_UDID" 2>/dev/null || true
xcrun simctl bootstatus "$SIM_UDID" -b

echo "== Building ad-hoc signed production and virtual apps for testing =="
set -o pipefail
xcodebuild \
  -project FieldCam.xcodeproj \
  -scheme FieldCam \
  -configuration Debug \
  -destination "platform=iOS Simulator,id=$SIM_UDID" \
  -derivedDataPath "$DERIVED_DATA" \
  -parallel-testing-enabled NO \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=YES \
  CODE_SIGNING_ALLOWED=YES \
  build-for-testing 2>&1 | tee "$OUT/xcodebuild-signed.log"

APP="$DERIVED_DATA/Build/Products/Debug-iphonesimulator/FieldCam.app"
VIRTUAL_APP="$DERIVED_DATA/Build/Products/Debug-iphonesimulator/FieldCamVirtualDevice.app"
for bundle in "$APP" "$VIRTUAL_APP"; do
  if [ ! -d "$bundle" ]; then
    echo "Expected signed app bundle at $bundle" >&2
    exit 1
  fi
done

echo "== Verifying both code signatures =="
: > "$OUT/codesign-verify.log"
: > "$OUT/codesign-info.log"
for entry in "FieldCam=$APP" "FieldCamVirtualDevice=$VIRTUAL_APP"; do
  name="${entry%%=*}"
  bundle="${entry#*=}"
  {
    echo "== $name =="
    codesign --verify --deep --strict --verbose=2 "$bundle"
  } >> "$OUT/codesign-verify.log" 2>&1
  {
    echo "== $name =="
    codesign -dvvv "$bundle"
    echo "-- entitlements --"
    codesign -d --entitlements :- "$bundle" 2>&1 || true
  } >> "$OUT/codesign-info.log" 2>&1
done
if [ "$(grep -c 'Signature=adhoc' "$OUT/codesign-info.log" || true)" -lt 2 ]; then
  echo "Expected both simulator apps to be ad-hoc signed; see $OUT/codesign-info.log" >&2
  cat "$OUT/codesign-info.log" >&2
  exit 1
fi
ditto -c -k --keepParent "$APP" "$OUT/FieldCam-simulator-adhoc-signed.zip"
ditto -c -k --keepParent "$VIRTUAL_APP" "$OUT/FieldCamVirtualDevice-simulator-adhoc-signed.zip"
shasum -a 256 "$OUT/FieldCam-simulator-adhoc-signed.zip" > "$OUT/FieldCam-simulator-adhoc-signed.zip.sha256"
shasum -a 256 "$OUT/FieldCamVirtualDevice-simulator-adhoc-signed.zip" > "$OUT/FieldCamVirtualDevice-simulator-adhoc-signed.zip.sha256"
cat "$OUT/FieldCam-simulator-adhoc-signed.zip.sha256" "$OUT/FieldCamVirtualDevice-simulator-adhoc-signed.zip.sha256" | tee "$OUT/signed-apps.sha256"

echo "== Installing both apps; launching the virtual app with deterministic virtual devices =="
xcrun simctl uninstall "$SIM_UDID" "$PRODUCTION_BUNDLE_ID" >/dev/null 2>&1 || true
xcrun simctl uninstall "$SIM_UDID" "$VIRTUAL_BUNDLE_ID" >/dev/null 2>&1 || true
xcrun simctl install "$SIM_UDID" "$APP"
xcrun simctl install "$SIM_UDID" "$VIRTUAL_APP"
SIMCTL_CHILD_FIELDCAM_DISABLE_CRASH_PROMPT=1 \
SIMCTL_CHILD_FIELDCAM_VDEV_SCENARIO=walk \
SIMCTL_CHILD_FIELDCAM_VDEV_SEED=24680 \
SIMCTL_CHILD_FIELDCAM_VDEV_RATE=20 \
SIMCTL_CHILD_FIELDCAM_VDEV_LAT=10.7769 \
SIMCTL_CHILD_FIELDCAM_VDEV_LON=106.7009 \
SIMCTL_CHILD_FIELDCAM_VDEV_NOISE=1.0 \
xcrun simctl launch "$SIM_UDID" "$VIRTUAL_BUNDLE_ID" | tee "$OUT/simctl-launch.log"
sleep 6
xcrun simctl io "$SIM_UDID" screenshot "$OUT/simulator-virtual-device-camera.png" >/dev/null 2>&1 || true
xcrun simctl terminate "$SIM_UDID" "$VIRTUAL_BUNDLE_ID" >/dev/null 2>&1 || true

echo "== Running XCUITest without rebuilding (virtual app, live simulator, virtual devices) =="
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
  test-without-building 2>&1 | tee "$OUT/xcodebuild-uitest.log"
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
    --predicate 'process == "FieldCam" OR process == "FieldCamVirtualDevice" OR process == "FieldCamUITests-Runner" OR process == "FieldCamUITests"' \
    > "$OUT/simulator-fieldcam-log.txt" 2>&1 || true
  FAILED_CONTAINER="$(xcrun simctl get_app_container "$SIM_UDID" "$VIRTUAL_BUNDLE_ID" data 2>/dev/null || true)"
  if [ -n "$FAILED_CONTAINER" ] && [ -d "$FAILED_CONTAINER/Documents/FieldCam" ]; then
    rm -rf "$OUT/app-container-library"
    cp -R "$FAILED_CONTAINER/Documents/FieldCam" "$OUT/app-container-library"
  fi
  echo "UI tests failed (xcodebuild exit $TEST_STATUS). Evidence is under $OUT." >&2
  exit "$TEST_STATUS"
fi

echo "== Copying and validating the capture written inside the virtual app's container =="
CONTAINER="$(xcrun simctl get_app_container "$SIM_UDID" "$VIRTUAL_BUNDLE_ID" data)"
if [ -d "$CONTAINER/Documents/FieldCam" ]; then
  rm -rf "$OUT/app-container-library"
  cp -R "$CONTAINER/Documents/FieldCam" "$OUT/app-container-library"
  printf '%s\n' "$CONTAINER" > "$OUT/app-container-path.txt"
else
  echo "No Documents/FieldCam in virtual app container: $CONTAINER" >&2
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

echo "Both signed builds, signatures, virtual-device UI test, and capture validation passed."

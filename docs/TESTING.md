# FieldCam testing and verification

This page separates **what was actually executed** from **what still requires a Mac/iPhone**.
FieldCam's app code could not be built with Xcode in this workspace.

## Summary of results

| Gate | Result | Evidence |
|---|---|---|
| Swift core unit tests | **16/16 passed** | [`artifacts/verification/swift-test.log`](../artifacts/verification/swift-test.log) |
| Deterministic capture harness | **151/151 checks passed** | [`artifacts/verification/harness-run.log`](../artifacts/verification/harness-run.log), [`verification-report.json`](../artifacts/simtest/verification-report.json) |
| Independent artifact validator | **541/541 checks passed** | [`artifacts/verification/validator-run.log`](../artifacts/verification/validator-run.log), [`validation-report.json`](../artifacts/simtest/validation-report.json) |
| Swift syntax parse, app + core | **40/40 files, exit code 0** | [`swift-parse-check.log`](../artifacts/verification/swift-parse-check.log) |
| Xcode project structural check | **29/29 checks passed** | [`xcode-project-check.log`](../artifacts/verification/xcode-project-check.log), [`xcode-project-check.json`](../artifacts/verification/xcode-project-check.json) |
| Browser preview interaction smoke test | **8/8 groups passed, no page errors** | [`preview-smoke.log`](../artifacts/verification/preview-smoke.log) |
| Browser preview screenshot render | **14 PNGs, no page errors** | [`preview-screenshots.log`](../artifacts/verification/preview-screenshots.log), [`docs/screenshots/`](screenshots/) |
| Native Xcode build (`xcodebuild`) | **Not run — no macOS/Xcode/iOS SDK in this environment** | — |
| iPhone/simulator functional test | **Not run** | — |
| App Store/TestFlight validation | **Not run** | — |

All executed checks ran on **Windows 11 x86_64 with Swift 6.4.4**. Reports were generated
2026-12-20 UTC (local timezone Asia/Saigon at the time of the run). The harness regenerates
capture UUIDs and timestamps each run; values in the logs are from that run.

## Environment and commands

The temporary Swift install used here lives outside the repository. Put its toolchain, runtime and
Windows SDK on `PATH` before running Swift commands:

```powershell
$tc  = 'C:\Users\Dell\AppData\Local\Programs\Swift\Toolchains\6.4.4+Asserts\usr\bin'
$rt  = 'C:\Users\Dell\AppData\Local\Programs\Swift\Runtimes\6.4.4\usr\bin'
$sdk = 'C:\Users\Dell\AppData\Local\Programs\Swift\Platforms\6.4.4\Windows.platform\Developer\SDKs\Windows.sdk'
$env:Path = "$tc;$rt;$env:Path"
$env:SDKROOT = $sdk
```

Run from the repository root (`D:\image\fieldcam` here):

```powershell
# 1. Core package tests
swift test --package-path FieldCamCore

# 2. Rebuild the five capture fixtures and reports
swift run --package-path FieldCamCore fieldcam-simtest --output artifacts\simtest `
  --photo DemoMedia\simulated-landscape-photo.jpg `
  --video DemoMedia\simulated-landscape-video.mp4 `
  --thumbnail DemoMedia\simulated-landscape-thumbnail.jpg

# 3. Independently validate the generated artifacts
python Tools\validate_artifacts.py --artifacts artifacts\simtest

# 4. Refresh the sample pack from that library
python Tools\export_sample_captures.py

# 5. Syntax-only parse of the 40 app/core files (not a type check)
$files = @(Get-ChildItem FieldCam,FieldCamCore\Sources\FieldCamCore -Recurse -Filter *.swift | ForEach-Object { $_.FullName })
swiftc -parse @files

# 6. Regenerate and structurally check the Xcode project
python Tools\generate_xcodeproj.py
python Tools\check_xcode_project.py   # needs the Python 'pbxproj' package

# 7. Regenerate the browser preview and its QA artifacts
python Tools\generate_preview.py
npm install --prefix .tools\preview-node playwright-core --no-fund --no-audit
node Tools\preview_smoke_test.js
node Tools\capture_preview_screenshots.js
```

`swiftc -parse` checks syntax only. It does not resolve SwiftUI/UIKit/AVFoundation symbols, type-check
the code, evaluate property wrappers, compile the Xcode project, or run anything.

## 1. FieldCamCore unit tests

`swift test` executed 16 XCTest cases with zero failures; the full test log is archived. Test names:

| Area | Tests |
|---|---|
| Hashing/compression/ZIP | `testSHA256Vectors`, `testCRC32CheckValue`, `testDeflateInflateRoundTrips`, `testInflateRejectsTruncatedStream`, `testZipRoundTripAcrossMethods`, `testZipRejectsInvalidAndDuplicatePaths` |
| Simulator/sample store | `testSimulatorDeterminismAndRanges`, `testScenarioDifferentiation`, `testSampleStoreWindowingAndPruning`, `testPostureClassifier` |
| Capture builder | `testBuilderGatesTogglesAndClampsWindow`, `testBuilderStoresVideoAndAllData`, `testBuilderAllTogglesOffAndValidation` |
| Library/export | `testLibraryLifecycleAndExportAll`, `testLibraryRecoversFromCorruptIndex` |
| Formatting | `testTitleAndFileComponentFormatting` |

The core is compiled with Swift 6.4.4 in Swift 5 language mode on Windows. It uses only Foundation
APIs; it does not import UIKit/AVFoundation/CoreLocation/CoreMotion. This proves the pure logic and
byte formats, not Apple-platform runtime behavior.

## 2. Capture harness

`fieldcam-simtest` creates a fresh `artifacts/simtest/library` on every run and checks 151 properties
of the simulator, capture builder, ZIP writer/reader, library, rename/delete flow and export bundle.
It generated five captures:

| Capture | Kind | Scenario / data | Notes |
|---|---|---|---|
| Simulated walking loop - photo | photo | walk, all data on | 1.85 s window, 38 samples/stream |
| Simulated walking loop - GPS and sensors off | photo | walk, orientation only | GPS and motion files absent; headings/attitudes present |
| Simulated city drive - video | video | drive, all data on | 4 s window, 0 roll, 81 samples/stream |
| Simulated handheld still - renamed | photo | still | renamed in library index to exercise rename semantics |
| Simulated camera-only photo - all data toggles off | photo | walk, recorders off | no data files; README/manifest/media/thumbnail remain |

Key harness assertions include deterministic simulated values/ranges, clear separation between
walk/drive/still motion, strict timestamp ordering, inclusive capture-window clipping, 1 ms builder
tolerance, toggle gating, ZIP round-trips, library recovery, rename/blank-title rejection, export-to-
Photos timestamping, export-all membership/size/catalog and byte-identical embedded capture archives.

All 151 check results are listed in `verification-report.json`. The log's last line is
`151/151 checks passed. Report: ...`.

## 3. Independent Python validator

`Tools/validate_artifacts.py` deliberately shares no code with the Swift writer. It uses only Python's
standard library (`zipfile`, `csv`, `hashlib`, `json`, `datetime`) and checks 541 conditions across
the five captures and export bundle, including:

- every archive opens in Python `zipfile` and passes `testzip()` CRC checks;
- member paths are safe/unique, methods are only store/deflate, no encryption;
- every manifest media/data/thumbnail SHA-256 and byte size matches the actual bytes;
- README/manifest presence, video content and thumbnail file presence;
- expected headers and row counts for all CSV tables, finite numeric fields, parseable timestamps
  and in-window samples;
- JSON counts/units and manifest summaries agree with the rows;
- toggle combinations produce the expected presence/absence of data files;
- GeoJSON track and point features, CSV/JSON/GeoJSON consistency;
- export-all bytes equal the sum of included capture sizes, embedded archives are byte-identical
  to originals, catalog rows and manifest entries match capture metadata, and export ZIP bytes
  equal the recorded result;
- the sample library's newest-first ordering, record metadata, and rename behavior.

Current result: `541/541 checks passed. Result: PASS.` The report is
`artifacts/simtest/validation-report.json`. It must be run after each fresh harness run because it
reads `verification-report.json`; the harness report is regenerated as part of the same run.

## 4. Swift syntax parse

`swiftc -parse` over the **40 app + core files** (28 + 12) returned exit code 0 with no diagnostics.
The archived log records the command and exit code. This is the only compiler-level verification
performed on the iOS code.

Two other Swift files (the CLI harness `FieldCamSimTest/main.swift` and the XCTest source) are
compiled by `swift test`/`swift run` rather than included in the 40-file parse count.

## 5. Xcode project structure

`Tools/generate_xcodeproj.py` wrote `FieldCam.xcodeproj`; the project parser imported it and
`Tools/check_xcode_project.py` passed **29/29** structural checks, including:

- one native target named FieldCam of type application;
- a source build phase containing 40 unique files matching the 28 app + 12 core Swift files on disk;
- resources exactly `Assets.xcassets` and `PrivacyInfo.xcprivacy`; `Info.plist` referenced through
  `INFOPLIST_FILE` rather than copied;
- the group hierarchy resolves all 40 Swift source references, both resource references and
  `Info.plist` to existing project-relative files. This check was added after the first CI run
  caught an orphaned `Resources` group; see the CI history;
- three build phases, a shared scheme that builds/launches FieldCam.app;
- iOS 17.0 deployment target, Swift 5.0, iPhone family 1, bundle id `com.fieldcam.app`, automatic
  signing, empty development team, generated Info.plist disabled;
- parseable Info.plist with all five usage strings, Files sharing visibility, portrait-only and
  arm64 requirement;
- parseable privacy manifest with tracking off and the UserDefaults/FileTimestamp/DiskSpace
  required-reason entries.

The check report is `artifacts/verification/xcode-project-check.json`. **Passing a project-file
structure check is not the same as a successful Xcode build.**

## 6. Browser preview QA

`Tools/generate_preview.py` embeds the current harness data and media into a single self-contained
HTML file. Headless Edge (Chromium) via Playwright then rendered 14 screenshots at 390×844 and one
1440×1000 overview. `preview_smoke_test.js` exercised:

1. camera toggles/controls (flash, timer, zoom, flip, exposure);
2. photo shutter producing a preview capture;
3. video record start/stop producing a video preview capture;
4. library rendering every record plus video filter and search;
5. selection mode and selection bar;
6. detail tabs and the raw-file modal;
7. Settings and Simulation Lab rendering;
8. export-all toast.

All groups passed and the page-error listener captured no errors. The QA runs a mock UI, not the
native app, and its captures live only in browser memory.

## 7. Not verified here / required bring-up

There is no `xcodebuild` log, no simulator screenshot and no device run in this repository. In
particular, these remain unverified:

- SwiftUI/AVFoundation/CoreLocation/CoreMotion/MapKit/Charts/Photos type checking and linking;
- real camera preview orientation, focus/exposure, flash/torch, lens switching and zoom clamping;
- microphone permission/audio capture, 60 s recording limits and interruption/background handling;
- real sensor permissions, timestamps, barometer availability and sample rates;
- ZIP/save/share/Files-app behavior under iOS sandboxing and real storage pressure;
- Photos add-only authorization and actual asset creation;
- Swift 6 concurrency/sendability warnings and main-thread behavior under the actual SDK;
- simulated live rendering/H.264 encoding performance on Apple hardware;
- App Store privacy/export compliance and signing.

## 8. Xcode bring-up and manual test checklist

Use this on a Mac with Xcode 15+ (iOS 17 SDK). Reproduce the checklist from a clean derived-data
folder and keep the first build log; do not treat the checkboxes below as already passed.

### Build and launch

- [ ] Open `FieldCam.xcodeproj`; verify there are no Swift-package resolution errors.
- [ ] Build the FieldCam scheme for an iPhone 17/16/15 simulator without signing.
- [ ] Fix any compiler errors/warnings; record the first successful build log.
- [ ] Run on a physical iPhone 12 or later with a development team; verify all five usage prompts
      can be reached.
- [ ] Verify launch in Photo mode, portrait-only UI, dark appearance and tab bar behavior.
- [ ] Relaunch and verify Video mode returns to Photo while persisted settings survive.
- [ ] On the simulator, verify Simulator Mode auto-enables and can be disabled/re-enabled.
- [ ] Verify `-FieldCamSimulation` and `FIELDCAM_SIMULATION=1/0` launch behavior.

### Camera

- [ ] Grant camera permission, deny it once, and re-enable it in Settings; confirm guidance/errors.
- [ ] Capture a photo; confirm shutter feedback, thumbnail update, library entry and toast.
- [ ] Switch front/back; verify preview, mirroring, available zoom chips and lens names.
- [ ] Test pinch zoom and every zoom chip within per-lens caps.
- [ ] Tap focus/expose; verify reticle and device configuration where supported.
- [ ] Adjust exposure bias; verify visible result and that it resets/resumes sensibly.
- [ ] Cycle flash auto/on/off in Photo mode; verify capture metadata and flash behavior.
- [ ] Set self-timer 3 s and 10 s; cancel by changing tabs if supported; verify countdown/capture.
- [ ] Toggle rule-of-thirds grid and live HUD.
- [ ] Switch to Video; start/stop; verify recording pill, timer, red shutter state and resulting MP4.
- [ ] Test video with Flash On (torch) and Off.
- [ ] Test microphone allow and deny; confirm videos still work and `hasAudio` is accurate.
- [ ] Confirm recording stops/saves at the 60 s hardware limit (simulator mode limits at 30 s).
- [ ] Background the app/interruption during a recording; verify it finalizes or reports an error
      without losing the library.
- [ ] Switch tabs during countdown/recording and confirm the view model pauses/resumes safely.

### Sensors and capture packaging

- [ ] Allow location; verify GPS and heading HUD values update outdoors.
- [ ] Deny location; verify the app remains usable and enabled location produces no files.
- [ ] Toggle GPS, Orientation and Sensors independently; capture each combination.
- [ ] Verify heading/attitude readouts (roll, pitch, posture) react to device movement.
- [ ] Test CoreMotion availability and barometer presence/absence; verify missing channels are
      absent/null rather than zero-filled.
- [ ] Verify sample-rate choices (10/20/50 Hz) change delivered record counts.
- [ ] Inspect a real capture ZIP in Files or a desktop: manifest options/device/camera, README,
      media, data files, SHA-256 list, and only the enabled data streams.
- [ ] Verify pre-roll/post-roll windows contain no data outside the manifest window.
- [ ] Confirm simulated captures are clearly marked `source: simulated` and SIMULATED in UI.
- [ ] Confirm no network traffic is generated by the app (no network code is present).

### Library, viewer and exports

- [ ] Grid order newest-first; thumbnails load; search and each filter chip behave.
- [ ] Select mode, multi-select, share and delete confirmation.
- [ ] Rename validation (empty reject, trimming, 120-character boundary); old archive title vs new
      library title; export-all uses the new title.
- [ ] Delete removes library entry and cached thumbnail; previously exported bundles remain.
- [ ] Open each detail tab for a capture with all data; verify map, compass, charts, stats and
      raw Files previews.
- [ ] Open captures with partial/disabled data and verify empty-state messaging.
- [ ] Video detail plays and photos zoom; share ZIP/media works from the share sheet.
- [ ] Save photo and video to Photos (add-only allow, deny, then grant in Settings); verify
      `exportedToPhotosAt` and the Saved state.
- [ ] Export All Data as ZIP; verify the export contains README/export_manifest/catalog/snapshots;
      compare embedded capture bytes with originals.
- [ ] Confirm the Documents/FieldCam folder is visible and usable in the Files app.
- [ ] Force an unreadable index / missing archive in a simulator build and verify recovery and
      diagnostics.

### Simulation Lab

- [ ] Enable Simulator Mode; verify live feed values, scenario switching, seed/base changes, rate
      and noise controls.
- [ ] Generate a test photo and a test video; confirm both are saved to the library and labelled
      simulated.
- [ ] Open lab-generated captures in the viewer; verify map/charts/files reflect the simulation.
- [ ] Switch Simulator Mode off on a device; confirm hardware paths resume (and there is a clear
      fallback on the simulator).

### Privacy and release

- [ ] Verify the built app's Info.plist usage strings and privacy manifest are present.
- [ ] Confirm no tracking or data collection; review App Store privacy answers.
- [ ] Decide on a distribution bundle identifier, signing team, version/build and optional license.
- [ ] Run Instruments/leaks on capture/export/video paths; profile large libraries and low disk.

## 9. Browser preview details

Re-run the browser QA with the commands above. It needs Node.js, the installed Microsoft Edge (or
another Chromium/Edge selected with `EDGE_PATH`) and the one-time `playwright-core` install under
`.tools/preview-node/` (ignored by Git). The scripts print written screenshot paths and smoke-test
results; any page error is reported and makes the smoke test exit non-zero.

The design preview is not an iOS simulator and cannot validate native rendering, gestures,
permissions or file-system behavior.

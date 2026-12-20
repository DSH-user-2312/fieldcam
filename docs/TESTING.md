# FieldCam testing and verification

This page separates **what has been executed** from **what still requires a physical device or
manual runtime validation**. GitHub Actions on macOS compiles, ad-hoc signs and runs the iOS app on
an iPhone Simulator with XCUITest and the deterministic simulated sensor channel; the Windows
environment used for local checks has no Xcode/iOS SDK. Physical-device behavior remains open.

## Summary of results

| Gate | Result | Evidence |
|---|---|---|
| Swift core unit tests | **16/16 passed** (Windows, and macOS CI) | [`artifacts/verification/swift-test.log`](../artifacts/verification/swift-test.log) |
| Deterministic capture harness | **151/151 checks passed** | [`artifacts/verification/harness-run.log`](../artifacts/verification/harness-run.log), [`verification-report.json`](../artifacts/simtest/verification-report.json) |
| Independent artifact validator | **541/541 checks passed** | [`artifacts/verification/validator-run.log`](../artifacts/verification/validator-run.log), [`validation-report.json`](../artifacts/simtest/validation-report.json) |
| Swift syntax parse, app + core + UI test | **41/41 files, exit code 0** | [`swift-parse-check.log`](../artifacts/verification/swift-parse-check.log) |
| Xcode project structural check | **40/40 checks passed** | [`xcode-project-check.log`](../artifacts/verification/xcode-project-check.log), [`xcode-project-check.json`](../artifacts/verification/xcode-project-check.json) |
| Browser preview interaction smoke test | **8/8 groups passed, no page errors** | [`preview-smoke.log`](../artifacts/verification/preview-smoke.log) |
| Browser preview screenshot render | **14 PNGs, no page errors** | [`preview-screenshots.log`](../artifacts/verification/preview-screenshots.log), [`docs/screenshots/`](screenshots/) |
| Native Xcode build (`xcodebuild`) | **Passed in GitHub Actions** — ad-hoc signed Debug build for iPhone 16 Pro Simulator (Xcode 16.4 / Swift 6.1.2); the earlier unsigned generic-simulator build also passed | [simulator summary](../artifacts/verification/simulator-run-summary.md), [signed build log](../artifacts/verification/simulator-xcodebuild-signed.log) |
| Signed Simulator runtime test | **Passed** — iPhone 16 Pro Simulator, iOS 18.5; XCUITest 1/1, capture validation 18/18 | [simulator summary](../artifacts/verification/simulator-run-summary.md), [UI test summary](../artifacts/verification/simulator-uitest-summary.json), [capture validation](../artifacts/verification/simulator-capture-validation.log) |
| Physical iPhone functional test | **Not run** | — |
| App Store/TestFlight validation | **Not run** | — |

Most core checks ran locally on **Windows 11 x86_64 with Swift 6.4.4**. The GitHub Actions
`macos-15` job (Xcode 16.4, Apple Swift 6.1.2, Python 3.15.3) repeats the core tests, harness and
validator and runs the signed-simulator build/UI test. The latest runtime run is
[#50622120784](https://github.com/Minh123lc/fieldcam/actions/runs/50622120784) (2026-12-20 UTC;
local timezone Asia/Saigon at the time). Reports were generated 2026-12-20 UTC. The harness
regenerates capture UUIDs and timestamps each run; values in the logs are from that run.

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

# 5. Syntax-only parse of the 41 app/core/UI-test files (not a type check)
$files = @(Get-ChildItem FieldCam,FieldCamCore\Sources\FieldCamCore,FieldCamUITests -Recurse -Filter *.swift | ForEach-Object { $_.FullName })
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

On macOS with Xcode and an iOS Simulator runtime installed, the signed runtime test is one
command:

```bash
bash Tools/run_simulator_tests.sh
```

It writes generated evidence to `artifacts/simulator/` (ignored by Git); the selected evidence
from CI is archived under [`artifacts/verification/`](../artifacts/verification/README.md).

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
byte formats, not Apple-platform runtime behavior. The same 16 tests also passed in the macOS 15
GitHub Actions job with Xcode 16.4 / Swift 6.1.2.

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

`swiftc -parse` over the **41 files** (28 app + 12 core + 1 UI test) returned exit code 0 with no
diagnostics. The archived log records the command and exit code. It is a local syntax-only check;
full compile and link verification of the app and UI-test bundle is the macOS CI job described in
section 10.

The UI-test source is included in the 41-file parse. The CLI harness (`FieldCamSimTest/main.swift`)
and core XCTest sources are compiled by `swift test`/`swift run` rather than included in that parse
count; CI compiles the UI test through the Xcode UI-test target.

## 5. Xcode project structure

`Tools/generate_xcodeproj.py` wrote `FieldCam.xcodeproj`; the project parser imported it and
`Tools/check_xcode_project.py` passed **40/40** structural checks, including:

- two native targets: FieldCam (application) and FieldCamUITests (UI-testing bundle) with a target
  dependency on FieldCam;
- an app source build phase containing 40 unique files matching the 28 app + 12 core Swift files on
  disk, and a UI-test source phase containing the one `FieldCamUITests/FieldCamSimulationUITests.swift`
  file;
- resources exactly `Assets.xcassets` and `PrivacyInfo.xcprivacy`; `Info.plist` referenced through
  `INFOPLIST_FILE` rather than copied;
- the group hierarchy resolves all 40 Swift source references, both resource references and
- `Info.plist` — plus the UI test source — to existing project-relative files. The group-path
  checks were added after the first CI run caught an orphaned `Resources` group; see the CI history;
- three build phases on each target; a shared scheme that builds/launches FieldCam.app and has
  FieldCamUITests in its TestAction with `parallelizable = "NO"`;
- iOS 17.0 deployment target, Swift 5.0, iPhone family 1, bundle id `com.fieldcam.app`, automatic
  signing, empty development team, generated Info.plist disabled; UI-test target settings
  `TEST_TARGET_NAME = FieldCam`, `PRODUCT_BUNDLE_IDENTIFIER = com.fieldcam.app.uitests`, generated
  Info.plist enabled;
- parseable Info.plist with all five usage strings, Files sharing visibility, portrait-only and
  arm64 requirement;
- parseable privacy manifest with tracking off and the UserDefaults/FileTimestamp/DiskSpace
  required-reason entries.

The check report is `artifacts/verification/xcode-project-check.json`. The successful CI build
(section 10) is the complementary proof that these references and the UI-test target actually compile
in Xcode.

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

## 7. What the signed Simulator test proves — and what it does not

The signed runtime run in section 11 boots an iPhone 16 Pro Simulator (iOS 18.5), installs and
launches an ad-hoc signed app, and passes an XCUITest. It proves that the app launches in Photo
mode with Simulator Mode active, renders the camera HUD, streams synthetic GPS/heading/motion
values, saves a simulated photo capture, shows it in the Library, opens its detail screen, exposes
the tab bar, and navigates to Settings and Simulation Lab. The capture written by that flow passes
the independent 18-check validator.

It does **not** prove:

- a physical-iPhone build, developer-team signing, device entitlements or App Store validation;
- real camera preview orientation, focus/exposure, flash/torch, lens switching, zoom clamping or
  camera permission flows;
- microphone permission/audio capture, 60 s recording limits, video recording/playback, the
  simulated H.264 renderer or AVFoundation timing/interruption handling;
- real CoreLocation/CoreMotion permissions, timestamps, barometer availability or sample rates;
- Photos add-only authorization/asset creation, Files-app visibility, share sheets or export-all UI;
- background/foreground transitions, a real device-signed launch, App Store privacy/export
  compliance, performance or memory under Instruments;
- other scenarios/devices beyond the one iPhone 16 Pro iOS 18.5 simulated `walk` photo flow.

## 8. Xcode bring-up and manual test checklist

Use this on a Mac with Xcode 15+ (iOS 17 SDK) for runtime bring-up. CI already runs the signed
Simulator photo/navigation flow described in section 11. The checkboxes below remain for
physical-device/hardware checks and manual validation that the automated run did not cover; do not
treat unchecked items as passed. Reproduce them from a clean derived-data folder and keep logs.

### Build and launch

- [ ] Open `FieldCam.xcodeproj`; verify there are no Swift-package resolution errors.
- [x] Build the FieldCam scheme for an iOS Simulator — **CI run 50622120784 builds, ad-hoc signs,
      installs and runs it on iPhone 16 Pro (iOS 18.5)**; also build locally in Xcode UI as a
      sanity check.
- [x] Compile/link errors — none remain in the CI Debug simulator build (one benign AppIntents
      metadata warning); record a local build log when available.
- [ ] Run on a physical iPhone 12 or later with a development team; verify all five usage prompts
      can be reached.
- [ ] Verify launch in Photo mode, portrait-only UI, dark appearance and tab bar behavior on a
      physical device (the simulator UI test already covers launch, dark UI and tab navigation).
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
- [ ] Choose a distribution bundle identifier, signing team and version/build; review the MIT license
      and third-party notices before distribution.
- [ ] Run Instruments/leaks on capture/export/video paths; profile large libraries and low disk.

## 9. Browser preview details

Re-run the browser QA with the commands above. It needs Node.js, the installed Microsoft Edge (or
another Chromium/Edge selected with `EDGE_PATH`) and the one-time `playwright-core` install under
`.tools/preview-node/` (ignored by Git). The scripts print written screenshot paths and smoke-test
results; any page error is reported and makes the smoke test exit non-zero.

The design preview is not an iOS simulator and cannot validate native rendering, gestures,
permissions or file-system behavior.

## 10. macOS GitHub Actions CI

The private repository is at <https://github.com/Minh123lc/fieldcam>. Workflow:
[`.github/workflows/ci.yml`](../.github/workflows/ci.yml), on GitHub-hosted `macos-15` (public
standard runner label), started by pushes to `main`, pull requests and manual dispatch.

First successful compile-only run: [#50618587875](https://github.com/Minh123lc/fieldcam/actions/runs/50618587875),
commit `229b0989e1c62b99252ec2dc6ed55bd0eb13715b`, push event, 2026-12-20. Latest signed-simulator
runtime run: [#50622120784](https://github.com/Minh123lc/fieldcam/actions/runs/50622120784),
commit `0343e6cca7f50c4b6f36aa4f439e1f30ff3f24e3`, all steps green. Toolchain observed in the job:
Xcode 16.4 (build 16F6), Apple Swift 6.1.2, iPhoneSimulator 18.5 SDK and Python 3.15.3.
The single build warning was the benign `appintentsmetadataprocessor` line about no
AppIntents.framework dependency. Everything else is recorded in
[`github-actions-ci-summary.md`](../artifacts/verification/github-actions-ci-summary.md) and
[`github-actions-xcodebuild.log`](../artifacts/verification/github-actions-xcodebuild.log)
(the log ends with `** BUILD SUCCEEDED **`).

Build command used by the first compile-only run (historical):

```bash
xcodebuild -project FieldCam.xcodeproj -scheme FieldCam -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath DerivedData \
  CODE_SIGNING_ALLOWED=NO build
```

The current job also runs, on macOS: the 16 core tests; the fresh five-capture harness and validator
(151/151 and 541/541); the 41-file syntax parse; `generate_xcodeproj.py` followed by
`git diff --exit-code -- FieldCam.xcodeproj` to prove the checked-in project is current; and
`bash Tools/run_simulator_tests.sh` (signed Simulator build, `codesign` verification, simulated-sensor
XCUITest and capture validation; see section 11). It uploads the simulator evidence and both JSON
reports as artifacts. No repository secrets and no Apple Developer signing assets are used — CI
uses ad-hoc Simulator signing only. macOS runner minutes are billed at GitHub's higher macOS
multiplier and are subject to the repository plan's Actions allowance.

### CI-found issues and fixes (why the runner matters)

Four compile-only runs failed before the first green build; all were real defects that a Windows
syntax pass could not detect:

| Run | Defect | Fix commit |
|---|---|---|
| [50617553142](https://github.com/Minh123lc/fieldcam/actions/runs/50617553142) | The generated project's `Resources` group was orphaned, so Xcode resolved `Assets.xcassets` and `PrivacyInfo.xcprivacy` at the repository root and resource copying failed | `4619731`: correct group parent; project checks extended to resolve every file reference through the group tree (26 → 29 then; **40/40** now with the UI-test target checks) |
| [50617807152](https://github.com/Minh123lc/fieldcam/actions/runs/50617807152) | `motionManager.availableAttitudeReferenceFrames()` treated as an instance call; `@MainActor` `deinit` read `loaded`; `InfoRow` calls put `monospaced:` after `icon:` | `0f80b67`: class method call, deinit cleanup removed, explicit `InfoRow` initializer |
| [50618109798](https://github.com/Minh123lc/fieldcam/actions/runs/50618109798) | `Date.FormatStyle.TimeStyle.medium` does not exist; `isStartingRecording` was private but read by the camera view | `65fed22`: `.standard` time style; `private(set)` access |
| [50618348319](https://github.com/Minh123lc/fieldcam/actions/runs/50618348319) | `UIImpactFeedbackGenerator.FeedbackStyle.success` does not exist | `229b098`: use `UINotificationFeedbackGenerator().notificationOccurred(.success)` when haptics are enabled |
| [50618587875](https://github.com/Minh123lc/fieldcam/actions/runs/50618587875) | **Success** | — |

Simulator-specific harness issues found while bringing up the runtime test are recorded in
section 11. The compile-only run above remains the historical first green build; it did not itself
boot a simulator or run the app.

## 11. Signed Simulator runtime test (CI)

Latest run: **[#50622120784](https://github.com/Minh123lc/fieldcam/actions/runs/50622120784)** —
completed/success on 2026-12-20 (push; commit `0343e6c`). Device: **iPhone 16 Pro Simulator, iOS
18.5 (22F77), arm64**. Toolchain: Xcode 16.4 (16F6), Apple Swift 6.1.2, iPhoneSimulator 18.5.
Detailed evidence: [`simulator-run-summary.md`](../artifacts/verification/simulator-run-summary.md).

Command (also the workflow step):

```bash
bash Tools/run_simulator_tests.sh
```

What that script does:

1. finds and boots the first available iPhone Simulator;
2. builds **FieldCam** for that simulator with `CODE_SIGN_IDENTITY=-`, `CODE_SIGNING_REQUIRED=YES`
   and `CODE_SIGNING_ALLOWED=YES` (Xcode's “Sign to Run Locally” ad-hoc simulator signing);
3. runs `codesign --verify --deep --strict` and stores `codesign -dvvv` output;
4. installs and launches the signed app with the deterministic simulated sensor channel and saves a
   simulator screenshot;
5. runs XCUITest target `FieldCamUITests` with `-parallel-testing-enabled NO`, exports the xcresult
   summary and XCTest attachments (and on failure collects simulator logs/container state);
6. copies the app's `Documents/FieldCam` library out of the simulator and runs
   `Tools/validate_simulator_capture.py` against the capture written by the UI test.

Deterministic simulated sensor channel used by the test and manual launch:

```text
FIELDCAM_SIMULATION=1
FIELDCAM_SIM_SCENARIO=walk
FIELDCAM_SIM_SEED=24680
FIELDCAM_SIM_RATE=20
FIELDCAM_SIM_LAT=10.7769
FIELDCAM_SIM_LON=106.7009
FIELDCAM_SIM_NOISE=1.0
```

These `FIELDCAM_SIM_*` overrides are compiled only in `#if DEBUG`; Simulator Mode itself is enabled
by `FIELDCAM_SIMULATION=1` (or the automatic simulator default). The UI test (`FieldCamUITests/`,
`FieldCamSimulationUITests.swift`) asserts:

- camera mode line shows `PHOTO · SIMULATED`; HUD badge is `LIVE SIM FEED`;
- simulated GPS, heading and motion HUD labels exist and the GPS value changes over two seconds;
- the shutter shows a `Photo saved as ZIP …` toast;
- Library shows `1 capture` and a `SIM` badge; opening the capture shows `Capture` and `SIMULATED`;
- the tab bar reaches Settings, then Simulation Lab, which shows `LIVE SIMULATED SENSOR FEED` and
  `Walking loop · seed 24,680` (the seed is formatted through the app's locale-aware formatter; the
  test strips digit grouping before comparing `24680`).

Results:

- **Code signature:** `Signature=adhoc`, `TeamIdentifier=not set`; `codesign --verify --deep
  --strict` reports `valid on disk` and `satisfies its Designated Requirement`. The CI artifact
  `simulator-runtime-evidence` contains `FieldCam-simulator-adhoc-signed.zip` (2,862,843 bytes,
  SHA-256 `68ed23e627cd…`). This is not an iPhone-installable signed IPA.
- **XCUITest:** 1 passed, 0 failed in 30.823 s (result `Passed`, device iPhone 16 Pro / iOS 18.5).
- **Capture written inside the simulator app container:** `DC5A512F-9771-4693-A61E-A1876B724D94.zip`,
  244,705 bytes, created `2026-12-20T12:01:47.546Z`; manifest scenario `walk`, seed `24680`,
  sample rate 20 Hz, base 10.7769/106.7009, GPS/orientation/motion enabled; 36 rows each in
  location, heading, orientation and sensor CSVs; media SHA-256 matches manifest and library record.
- **Independent validator:** **18/18** capture checks passed
  ([`simulator-capture-validation.log`](../artifacts/verification/simulator-capture-validation.log)).
  The archive is [`simulator-simulated-walk-capture.zip`](../artifacts/verification/simulator-simulated-walk-capture.zip).
- **Screenshots:** six XCTest attachments from the simulator are in
  [`docs/screenshots/native/`](screenshots/native/).
- **Evidence files:** [simulator summary](../artifacts/verification/simulator-run-summary.md),
  [signed build log](../artifacts/verification/simulator-xcodebuild-signed.log),
  [signature info](../artifacts/verification/simulator-codesign-info.log),
  [UI test summary](../artifacts/verification/simulator-uitest-summary.json),
  [UI test log](../artifacts/verification/simulator-xcodebuild-uitest.log),
  [capture validation JSON](../artifacts/verification/simulator-capture-validation.json).

### Simulator-test iterations

| Run | Result | Finding / fix |
|---|---|---|
| [50620647861](https://github.com/Minh123lc/fieldcam/actions/runs/50620647861) | Failed | Xcode ran the UI test on an automatic simulator clone before the test could see the camera UI. The scheme now marks the UI test non-parallel and the runner passes `-parallel-testing-enabled NO`; fallback queries and on-failure diagnostics were added. |
| [50621403793](https://github.com/Minh123lc/fieldcam/actions/runs/50621403793) | Failed | The full flow passed except the final seed assertion: the app displays seed `24,680`, while the test looked for `24680`. The assertion now strips digit grouping. |
| [50622120784](https://github.com/Minh123lc/fieldcam/actions/runs/50622120784) | **Passed** | Signed build + signature verification + simulator UI test + 18/18 independent capture validation. |

### Limits of this stage

The signed build is Simulator-only and ad-hoc signed; it cannot be installed on a physical iPhone.
The test exercised one simulated `walk` photo flow. It did not test real camera/microphone/location/
motion hardware, Photos, Files, share sheets, video, export-all, background/foreground transitions,
performance, or App Store/device-signing compliance. Those remain in the checklist in sections 7–8.

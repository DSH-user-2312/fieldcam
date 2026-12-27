# FieldCam testing and verification

This page separates **what has been executed** from **what still requires a physical device or
manual runtime validation**. GitHub Actions on macOS compiles, ad-hoc signs and runs the iOS app on
an iPhone Simulator with XCUITest and a deterministic **virtual device** target; the Windows
environment used for local checks has no Xcode/iOS SDK. Physical-device behavior remains open.

The native app is split into a production target (`FieldCam`, real device services) and a separate
virtual-device target (`FieldCamVirtualDevice`, simulated devices behind the same API). The UI test
runs the virtual target. The production target is compiled, linked, signed and structurally checked
in the same CI run but its hardware paths are not executed there.

## Summary of results

| Gate | Result | Evidence |
|---|---|---|
| Swift core unit tests | **Last full pass: 37/37** in [Codemagic build #16](https://codemagic.io/app/6b2e39b1155c541dfc7bf101/build/6b310ce32ec2fb6a1d45f12e) (macOS, Xcode 16.4) for `d205151`, including the phase-2 depth, phase-3 velocity, pending-recovery, build-progress, storage-budget, diagnostics, cache-cleanup and issue #32 telemetry-ID staging/recovery tests. The current suite defines 38 tests, adding the diagnostic-issue-link regression test; it awaits the next Codemagic run. Build #14 at `ea4c324` previously passed 36 tests; the earlier 1.4.0 release build #8 passed the then 31 tests. The [historical GitHub run](https://github.com/DSH-user-2312/fieldcam/actions/runs/51628426743) passed 22/22 before the phase-1 altitude tests. | Codemagic build #16 log; [`artifacts/verification/swift-test.log`](../artifacts/verification/swift-test.log) (previous 25-test log) |
| Deterministic capture harness | **176/176 checks passed** | [`artifacts/verification/harness-run.log`](../artifacts/verification/harness-run.log), [`verification-report.json`](../artifacts/simtest/verification-report.json) |
| Independent artifact validator | **571/571 checks passed** | [`artifacts/verification/validator-run.log`](../artifacts/verification/validator-run.log), [`validation-report.json`](../artifacts/simtest/validation-report.json) |
| Swift syntax parse, app + virtual device + core + UI test | **68/68 files, exit code 0** in Codemagic build #16 and local parse (local also parses the core test file, 69 total) | [swift-parse-check.log](../artifacts/verification/swift-parse-check.log) (previous local log) |
| Xcode project structural and target-separation check | **66/66 checks passed** | [`xcode-project-check.log`](../artifacts/verification/xcode-project-check.log), [`xcode-project-check.json`](../artifacts/verification/xcode-project-check.json) |
| Browser preview interaction smoke test | **8/8 groups passed, no page errors** | [`preview-smoke.log`](../artifacts/verification/preview-smoke.log) |
| Browser preview screenshot render | **14 PNGs, no page errors** | [`preview-screenshots.log`](../artifacts/verification/preview-screenshots.log), [`docs/screenshots/`](screenshots/) |
| Native Xcode build (`xcodebuild`) | **Passed in Codemagic build #16** — both production and virtual targets built and ad-hoc signed for iPhone 12 Pro Max Simulator (Xcode 16.4 / Swift 6.1.2) | [build #16](https://codemagic.io/app/6b2e39b1155c541dfc7bf101/build/6b310ce32ec2fb6a1d45f12e); [`simulator-run-summary.md`](../artifacts/verification/simulator-run-summary.md) (historical GitHub Actions evidence) |
| Signed virtual-device runtime test | **Passed in Codemagic build #16** — iPhone 12 Pro Max Simulator, iOS 17.5; XCUITests 2/2, capture validation 30/30 | [build #16](https://codemagic.io/app/6b2e39b1155c541dfc7bf101/build/6b310ce32ec2fb6a1d45f12e); earlier GitHub Actions runtime evidence in [`simulator-run-summary.md`](../artifacts/verification/simulator-run-summary.md) |
| Production-app runtime on hardware | **Not run** | — |
| Physical iPhone functional test | **Not run** | — |
| App Store/TestFlight validation | **Not run** | — |

Most core checks ran locally on **Windows 11 x86_64 with Swift 6.4.4**. The GitHub Actions
`macos-15` job (Xcode 16.4, Apple Swift 6.1.2, Python 3.15.3; runner result environment macOS
15.8.3) repeats the core tests, harness and validator and runs the signed virtual-device build/UI
test. The v1.3.0 runtime-evidence run is
[#51628426743](https://github.com/DSH-user-2312/fieldcam/actions/runs/51628426743)
(2026-12-24 UTC; commit `673d043f1738fe45007c782600323189edb9f420`). The harness regenerates
capture UUIDs and timestamps each run; values in logs are from their run.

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

# 5. Syntax-only parse of the 50 app/virtual-device/core/UI-test files (not a type check)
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

`swift test` contains 38 XCTest cases. **The then 37 passed in [Codemagic build #16](https://codemagic.io/app/6b2e39b1155c541dfc7bf101/build/6b310ce32ec2fb6a1d45f12e)** (macOS, Xcode 16.4); the new diagnostic-link test awaits the next Codemagic run. Build #14 at `ea4c324` previously passed 36 tests; the earlier 1.4.0 release build #8 passed the then 31 tests. Test names:

| Area | Tests |
|---|---|
| Hashing/compression/ZIP | `testSHA256Vectors`, `testCRC32CheckValue`, `testDeflateInflateRoundTrips`, `testInflateRejectsTruncatedStream`, `testZipRoundTripAcrossMethods`, `testZipRejectsInvalidAndDuplicatePaths`, `testZip64WriterAndStreamingFileEntryRoundTrip` |
| Simulator/sample store | `testSimulatorDeterminismAndRanges`, `testScenarioDifferentiation`, `testSampleStoreWindowingAndPruning`, `testPostureClassifier` |
| Capture builder | `testBuilderGatesTogglesAndClampsWindow`, `testBuilderStoresVideoAndAllData`, `testBuilderAllTogglesOffAndValidation`, `testBuilderStreamsFileMediaAndTelemetry`, `testPhotoCaptureWindowIncludesLocationArrivingBeforePhotoFinishes` |
| Library/export | `testLibraryLifecycleAndExportAll`, `testLibraryRecoversFromCorruptIndex` |
| Formatting | `testTitleAndFileComponentFormatting` |
| Models / compatibility | `testDeviceInfoDecodesLegacyManifestWithoutAppIdentity`, `testFramePixelCopyFailuresDoNotAllowAppend` |
| GPS-independent estimated velocity | `testEstimatedVelocityDatasetIsSeparateAndSummarized` |
| Reconstructed altitude / derived archive | `testAltitudeFusionIsGPSAnchoredAndSeparate`, `testAltitudeFusionPenalizesInconsistentGPSAnchors`, `testReconstructedAltitudeArchiveInstallPreservesOriginalsAndReplacesDerivedFiles` |
| LiDAR depth storage | `testDepthFrameWriterStreamsAndIndexesFrames`, `testDepthArchiveEntriesAreWrittenOnlyWhenEnabledAndVideo` |
| Reconstructed velocity | `testReconstructedVelocityUsesDepthScaleAndCapsGPSFallback`, `testVelocityArchiveInstallPreservesOriginalsAndMergesSummaryWithAltitude` |
| Crash-safe packaging / progress | `testPendingCaptureRecoversAfterInterruptedPackaging`, `testCaptureBuildReportsMonotonicProgress` |
| Storage budget / recovery preflight | `testStorageBudgetIncludesDepthTelemetryAndSaturates`, `testStorageBudgetForDraftCountsDepthAndTelemetry`, `testStoragePreflightRefusesExpensivePackagingAndPreservesPendingCapture` |
| Local diagnostics / crash detection | `testDiagnosticJournalDetectsAbnormalExitAndBoundsLog` |
| Diagnostic issue link | `testDiagnosticIssueLinkFitsURLBudgetAndKeepsFullReportForClipboard` |
| Cache cleanup | `testCacheClearOnlyRemovesDisposableFiles` |
| Pending telemetry identity | `testPendingTelemetryFilesFollowCaptureIDAndRecoverLegacyNames` |

The core is compiled with Swift 6.4.4 in Swift 5 language mode on Windows. It uses only Foundation
APIs; it does not import UIKit/AVFoundation/CoreLocation/CoreMotion. This proves the pure logic and
byte formats, not Apple-platform runtime behavior. Codemagic build #8 (macOS 15, Xcode 16.4 / Swift 6.1.2) passed all 31 tests then defined. The current
suite defines 38, adding the storage-budget, preflight, diagnostic-journal, cache-cleanup, telemetry-ID staging/recovery and diagnostic-issue-link tests; Codemagic build #16 passed the previous 37 after build #14 passed 36. `SensorSimulator.swift` is part of the core package and the virtual
app target but is excluded from the production app target.

Long-recording pipeline coverage: `testBuilderStreamsFileMediaAndTelemetry` builds the same video
capture twice, once from in-memory samples and once from a file-backed media URL plus JSON-Lines
telemetry logs, and compares the summary, counts, media hash and sidecars (byte-identical CSV and
semantics-equal JSON/GeoJSON). `testZip64WriterAndStreamingFileEntryRoundTrip` forces ZIP64 records
and verifies a stored file entry via both `ZipArchiveReader` APIs and streaming extraction. These
prove the streaming builder/ZIP paths, not real camera recording or an actual >4 GiB file.

## 2. Capture harness

`fieldcam-simtest` creates a fresh `artifacts/simtest/library` on every run and checks 176 properties
of the simulator, capture builder, ZIP writer/reader, library, rename/delete flow and export bundle.
It generated five captures:

| Capture | Kind | Scenario / data | Notes |
|---|---|---|---|
| Simulated walking loop - photo | photo | walk, all data on | 1.85 s window, 38 samples/stream |
| Simulated walking loop - GPS and sensors off | photo | walk, orientation only | GPS and motion files absent; headings/attitudes present |
| Simulated city drive - video | video | drive, all data on | 4 s window, 0 roll, 81 samples/stream |
| Simulated handheld still - renamed | photo | still | renamed in library index to exercise rename semantics |
| Simulated camera-only photo - all data toggles off | photo | walk, recorders off | no data files; README/metadata/manifest/media/thumbnail remain |

Key harness assertions include deterministic simulated values/ranges, clear separation between
walk/drive/still motion, strict timestamp ordering, inclusive capture-window clipping, 1 ms builder
tolerance, toggle gating, ZIP round-trips, library recovery, rename/blank-title rejection, export-to-
Photos timestamping, export-all membership/size/catalog, byte-identical embedded capture archives,
and `metadata.json` app/ZIP identity matching the device info and library record.

All 176 check results are listed in `verification-report.json`. The log's last line is
`176/176 checks passed. Report: ...`.

## 3. Independent Python validator

`Tools/validate_artifacts.py` deliberately shares no code with the Swift writer. It uses only Python's
standard library (`zipfile`, `csv`, `hashlib`, `json`, `datetime`) and checks 571 conditions across
the five captures and export bundle, including:

- every archive opens in Python `zipfile` and passes `testzip()` CRC checks;
- member paths are safe/unique, methods are only store/deflate, no encryption;
- every manifest media/data/thumbnail SHA-256 and byte size matches the actual bytes;
- README/metadata/manifest presence, video content and thumbnail file presence;
- expected headers and row counts for all CSV tables, finite numeric fields, parseable timestamps
  and in-window samples;
- JSON counts/units and manifest summaries agree with the rows;
- toggle combinations produce the expected presence/absence of data files;
- `metadata.json` parses, carries schema version 1, app identity matching `manifest.device`,
  matching ZIP id/file name/capture time, a parseable `exportedAt` not before capture time, and is
  listed in `manifest.files` with role `metadata`;
- GeoJSON track and point features, CSV/JSON/GeoJSON consistency;
- export-all bytes equal the sum of included capture sizes, embedded archives are byte-identical
  to originals, catalog rows and manifest entries match capture metadata, and export ZIP bytes
  equal the recorded result;
- the sample library's newest-first ordering, record metadata, and rename behavior.

Current result: `571/571 checks passed. Result: PASS.` The report is
`artifacts/simtest/validation-report.json`. It must be run after each fresh harness run because it
reads `verification-report.json`; the harness report is regenerated as part of the same run.

## 4. Swift syntax parse

`swiftc -parse` over the **68 files** (47 app + 20 core + 1 UI test) returned exit code 0 with no
diagnostics. The 47 app files are 29 shared app sources + 8 real-device sources + 10 virtual-device
sources; the production target uses 29 + 8 + 19 core = 56, and the virtual target uses 29 + 10 + 20
core = 59. The archived log records the previous command and exit code. It is a local syntax-only check;
full compile and link verification of both apps and the UI-test bundle is the macOS CI job.

The UI-test source is included in the 66-file parse. The CLI harness (`FieldCamSimTest/main.swift`)
and core XCTest sources are compiled by `swift test`/`swift run` rather than included in that parse
count; CI compiles the UI test through the Xcode UI-test target.

## 5. Xcode project structure and target separation

`Tools/generate_xcodeproj.py` wrote `FieldCam.xcodeproj`; the project parser imported it and
`Tools/check_xcode_project.py` passed **66/66** structural checks, including:

- three native targets: production `FieldCam`, virtual `FieldCamVirtualDevice`, and UI-testing
  `FieldCamUITests`, with a target dependency from the UI test to the virtual app;
- production source phase: 56 unique files matching 29 shared app + 8 real-device + 19 core Swift
  files on disk; it excludes the virtual-device backend and `SensorSimulator.swift`;
- virtual source phase: 59 unique files matching 29 shared app + 10 virtual-device + 20 core Swift
  files on disk; it excludes the real-device backend;
- UI-test source phase: the one `FieldCamVirtualDeviceUITests.swift` file;
- resources exactly `Assets.xcassets` and `PrivacyInfo.xcprivacy`; both `Info.plist` files referenced
  through `INFOPLIST_FILE` rather than copied;
- group hierarchy resolves all source and resource references, both Info.plists and the UI test
  source to existing project-relative files (the group-path checks were added after an early CI
  run caught an orphaned `Resources` group);
- three build phases on each target; shared schemes:
  - `FieldCam` builds production, virtual and UI-test targets; its TestAction includes only the UI
    test with `parallelizable = "NO"` and macro-expands `FieldCamVirtualDevice`;
  - `FieldCamVirtualDevice` builds and launches the virtual app and runs the same UI test;
- iOS 17.0 deployment target, Swift 5.0, iPhone family 1; production bundle id `com.fieldcam.app`
  and virtual bundle id `com.fieldcam.app.virtual`; UI-test `TEST_TARGET_NAME =
  FieldCamVirtualDevice`, bundle id `com.fieldcam.app.uitests`, generated Info.plist enabled;
- production and virtual display names are `FieldCam` and `FieldCam Virtual`; both plists are
  parseable with all five usage strings, Files sharing visibility, portrait plus landscape orientations and arm64;
- parseable privacy manifest with tracking off and the UserDefaults/FileTimestamp/DiskSpace
  required-reason entries.

The check report is `artifacts/verification/xcode-project-check.json`. The successful CI build
(section 10) is the complementary proof that these references and both app targets actually compile
and link in Xcode.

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
7. Settings and the browser mock's historical Simulation Lab screen (mock only);
8. export-all toast.

All groups passed and the page-error listener captured no errors. The QA runs a mock UI, not the
native app, and its captures live only in browser memory. The preview's historical Simulation Lab
screen is a browser-only design artifact; neither native app target contains it.

## 7. What the signed virtual-device test proves — and what it does not

The signed runtime run in section 11 boots an iPhone 16 Pro Simulator (iOS 18.5), installs and
launches the ad-hoc signed **FieldCamVirtualDevice** app, and passes an XCUITest. It proves that the
virtual app launches in Photo mode, renders the shared camera HUD from virtual devices, streams
deterministic virtual GPS/heading/motion values that change live, saves a photo capture through the
ordinary shutter/ZIP pipeline, shows it in the Library, opens its detail screen, exposes the tab bar,
reaches Settings, confirms no Simulation Lab exists, and scrolls to an About row identifying
`FieldCam Virtual Device`. The capture written by that flow passes the independent 20-check validator
(including `metadata.json` app identity and ZIP identity/timestamp checks). The UI test remains a
photo flow; the open-ended video, storage-guard and >4 GiB ZIP64 paths have core/syntax coverage
but no long runtime flow.

It does **not** prove:

- a physical-iPhone build, developer-team signing, device entitlements or App Store validation;
- runtime behavior of the production target: real camera preview orientation, focus/exposure,
  flash/torch, lens switching, zoom clamping or camera permission flows;
- microphone permission/audio capture, open-ended hardware video recording, the low-storage stop,
  video playback, the virtual H.264 renderer or AVFoundation timing/interruption handling;
- real CoreLocation/CoreMotion permissions, timestamps, barometer availability or sample rates;
- Photos add-only authorization/asset creation, Files-app visibility, share sheets or export-all UI;
- background/foreground transitions, a real device-signed launch, App Store privacy/export
  compliance, performance or memory under Instruments;
- other scenarios/devices beyond the one iPhone 16 Pro iOS 18.5 virtual `walk` photo flow.

The production app being free of the virtual backend is not inferred from this UI test: it is
enforced by the generated project and verified by the 66-check source-partition check.

## 8. Xcode bring-up and manual test checklist

Use this on a Mac with Xcode 15+ (iOS 17 SDK) for runtime bring-up. CI already runs the signed
virtual-device photo/navigation flow described in section 11. The checkboxes below remain for
physical-device/hardware checks and manual validation that the automated run did not cover; do not
treat unchecked items as passed. Reproduce them from a clean derived-data folder and keep logs.

### Build and launch

- [ ] Open `FieldCam.xcodeproj`; verify there are no Swift-package resolution errors.
- [x] Build the `FieldCam` and `FieldCamVirtualDevice` schemes for an iOS Simulator — **CI run
      50774417293 builds, ad-hoc signs and installs both apps, and runs the virtual app on
      iPhone 16 Pro (iOS 18.5)**;
      also build locally in Xcode UI as a sanity check.
- [x] Compile/link errors — none remain in the CI Debug simulator build for either target (only
      benign AppIntents metadata messages); record a local build log when available.
- [ ] Run the production app on a physical iPhone 12 or later with a development team; verify all
      five usage prompts can be reached.
- [ ] Verify launch in Photo mode, portrait UI, tab bar behavior and the default System appearance
      on a physical device (the simulator virtual-device UI test covers launch and shared tab navigation).
- [ ] With Portrait Orientation Lock enabled, rotate the phone to both landscape sides and back
      while on Camera: the preview, controls and HUD follow the phone using a normal, unrotated
      landscape layout. Labels must stay upright/horizontal; all buttons, HUD, top bar, shutter
      and bottom strip must be visible with no clipping. The preview should be upright and a photo
      taken in landscape saved in the correct orientation. Start a recording, rotate the phone again: UI and recorded
      orientation must stay locked until recording ends, then resume following the phone.
- [ ] Orientation policy: switch from the landscape Camera to Library, Settings, and a capture
      detail/viewer. All three must be portrait-only and return upright immediately. This must also
      hold with system rotation lock OFF. Returning to Camera resumes gravity-driven orientation
      (still landscape if the phone still is).
- [ ] Settings → Appearance: choose Light, Dark and System. Confirm the Library, detail/data
      viewer and Settings screens follow immediately, the choice survives relaunch, and Reset
      preferences returns it to System. Confirm the Camera viewfinder HUD stays dark and readable
      in all three settings; verify light-mode contrast for cards, chart labels, compass dial,
      map badges, toasts and the raw-file viewer.
- [ ] Relaunch and verify Video mode returns to Photo while persisted settings (including the
      appearance choice) survive.
- [ ] Confirm the production target contains no Simulation Lab, no simulation toggle and no
      `FIELDCAM_VDEV_*` handling in a Release build.

### Virtual-device target

- [x] The `FieldCam` target source phase excludes `FieldCam/Devices/Virtual/**` and
      `SensorSimulator.swift`; the `FieldCamVirtualDevice` phase excludes `Devices/Real/**` (66/66
      project checks in CI).
- [x] Both app bundles build, link and verify as `Signature=adhoc`; both have distinct Info.plists,
      bundle IDs and display names.
- [x] `FieldCamVirtualDeviceUITests` launches the virtual app by bundle ID, sees `PHOTO ·
      SIMULATED` / `LIVE SIM FEED`, live-changing virtual GPS, captures a photo, verifies the
      Library/detail `SIMULATED` provenance, and finds no Simulation Lab.
- [ ] Launch the shared `FieldCamVirtualDevice` scheme manually and inspect its Settings About row
      and permission rows; override `FIELDCAM_VDEV_*` values and verify scenario/seed/rate/coordinate
      changes are reflected in the HUD and manifest.
- [ ] Verify a virtual video recording continues past 30 seconds until Stop, that the recording pill
      shows only elapsed time, and that Settings/Library copy says recording continues until Stop or
      low storage.
- [ ] Verify a non-default seed/rate/base coordinate through the virtual app and a capture ZIP.

### Camera

- [ ] Grant camera permission, deny it once, and re-enable it in Settings; confirm guidance/errors.
- [ ] Capture a photo; confirm shutter feedback, thumbnail update, library entry and toast.
- [ ] Switch front/back; verify preview, mirroring, available zoom chips and lens names.
- [ ] Test pinch zoom and every zoom chip within per-lens caps. Hold a pinch at a lens's
      minimum/maximum for 0.2 s: verify it switches to the neighbouring lens (including
      wide ↔ ultra-wide and wide ↔ telephoto) and keeps the requested display zoom. Release early
      to confirm no unintended switch.
- [ ] On a triple-camera iPhone (e.g. iPhone 12 Pro Max), verify the rear lens chips include the
      telephoto's optical factor (0.5×, 1×, 2.5×, 5× on that model), selecting 2.5× switches to
      the telephoto device and adds its dynamic maximum-zoom chip (12.5× on that model). Pinch
      zoom can reach that maximum, and the HUD/manifest zoom readout stays accurate after the
      switch. Confirm front camera and non-telephoto devices keep their previous chip sets.
      In the virtual app, confirm the same rear lens chips and 12.5× telephoto maximum, and that
      Settings → About reports `iPhone 12 Pro Max` while the app identity stays FieldCam Virtual.
- [ ] Confirm the **PHOTO / VIDEO** slider is on the camera screen above the shutter (not in the
      ••• menu). Tap both halves, drag between them, and use VoiceOver's adjustable action; the
      mode line must switch both ways. Photo is the default on every launch, the control is
      disabled while capture is locked, and no Video tile remains in FieldCam Controls.
- [ ] Rotate from portrait to both landscape orientations. In portrait the shutter is
      bottom-centre and the zoom chips/Photo/Video slider sit above the bottom row. In landscape
      the shutter must be vertically centred on the charging-port edge: the left edge when the
      home button/charging port is left, the right edge when it is right. Library, zoom chips,
      Photo/Video slider and flip/snapshot must share one bottom rail (not three stacked central
      rows), with zoom and the slider at the same vertical centre. Open exposure compensation:
      the slider should be a narrow ~360 pt panel, not span the viewfinder or cross the shutter.
      Confirm only one capture button is present, the library and flip (or snapshot) controls
      remain reachable, and the landscape gradients no longer darken most of the screen. While
      recording, the shutter stays on the locked recording orientation.
- [ ] Play a video with audio: the in-app 64-band spectrum is large (96 pt) and readable.
      Render a video with the Audio spectrum field: the bottom spectrum strip is twice the old
      height (60 units at 1080-wide base) without covering the data chips. Confirm the FieldCam
      app logo is in the top-left corner of the rendered photo and video (not in the bottom
      data-overlay header chip and not moving with the live camera HUD).
- [ ] Enable FieldCam Controls (••• menu) → Night mode (long exposure) in Photo mode: the mode line
      shows NIGHT. Take photos in low light with the phone steady; verify the photo is brighter /
      lower-noise than Night off and that the normal camera exposure returns after capture. The
      plan targets up to 3 s (use a tripod for very long exposures); the active format may limit it.
      Confirm Video mode ignores it and that the setting survives relaunch.
- [ ] Inspect a captured photo's EXIF UserComment: contains FieldCam version, camera position/lens,
      zoom, flash, resolution, Night mode state, and aperture / focal length / shutter speed / ISO
      when present. Verify GPS EXIF remains correct.
- [ ] Start video recording; verify the front/rear switch becomes a camera snapshot button (icon
      changes). Tap it: confirm a new photo ZIP is saved, the movie continues, its recording
      pill/timer still runs, and stopping afterwards produces a valid video covering the whole
      recording. Confirm the flip button returns after stop and the shutter is busy only while the
      photo saves.
- [ ] On iOS 17.2+ press Volume Up and Volume Down in Photo mode: each takes a photo and the system volume does not change. In Video mode each starts and then stops recording. Cancel a self-timer countdown with a volume press; confirm buttons do nothing while a capture is finalizing.
- [ ] While recording, leave the phone untouched past the Auto-Lock interval and confirm the
      screen does not dim or lock during recording or finalization. Confirm the idle timer is
      restored after Stop/failure and that ordinary preview can still auto-lock.
- [ ] Open the ••• FieldCam Controls menu: exercise every tile (Flash, Timer, Night mode, Grid,
      Live HUD, Haptics, GPS, Heading, Sensors, Est. speed, LiDAR depth, Resolution, Frame rate)
      and sensor sample rate; confirm values change live, all tiles disable while capture is locked,
      and the former Data recording / Camera controls cards are gone from Settings. Confirm Video
      is only on the Photo/Video slider above the shutter.
- [ ] Turn **Est. speed** on with GPS location disabled. Walk: the HUD must show a separate
      `EST WALK/RUN … m/s · PEDOMETER · COARSE` row (or a waiting/no-recent-steps state), never
      a generic `GPS speed`-like value. With location enabled also confirm the distinct
      `GPS speed … m/s` row. Stop walking: after ~3 s there must be no stale numeric speed. Confirm
      switching it off hides the row and records no estimate samples.
- [ ] Estimate dataset: capture a walking photo/video and inspect `data/estimated_velocity.json`,
      `.csv` and `_summary.json`; confirm `source=core_motion_pedometer`, `quality=coarse`, scalar
      speed and blank optional direction/axis fields. `location.csv`'s GPS `speed_mps` must contain
      its original GPS readings, unchanged. Expect unavailable on devices without pedometer or
      simulated drive, and test stationary/walking/running manually (CMPedometer covers walking
      and running only; it is not a vehicle velocity estimator).
- [ ] **LiDAR depth (LiDAR-capable iPhone only):** in Video mode on the back wide camera, open
      FieldCam Controls and toggle **LiDAR depth** on. The tile should say `On` once active;
      `Unavailable` on devices without LiDAR, the Simulator, the front camera or another lens,
      and `Video only` in Photo mode. Record a video, stop, and inspect
      `data/depth/index.json` and `data/depth/depth_frames.bin` in the ZIP: index dimensions/offsets
      must match the binary byte length and contain timestamps plus min/max/mean depth. Confirm
      `depth-index`/`depth-frames` roles and hashes are in `manifest.json`, the movie and all other
      original data are byte-identical, and the tile defaults to `Off` after Reset preferences.
      Toggle off or switch lens/camera: no depth files should be written. No LiDAR device must ever
      fabricate depth.
- [ ] **Motion reconstruction with LiDAR:** record a short back-wide video with LiDAR depth on and
      motion recording enabled. Open Analysis → **Analyze motion**; progress must be visible and
      the result shows an experimental speed-vs-raw-GPS chart, distance, mean speed, low confidence,
      an image-plane shift direction and warnings. **No compass/world heading should be shown** and
      UI text must not call this calibrated visual odometry. In the ZIP,
      `data/reconstructed_velocity.json`/`.csv` and the shared `spatial_analysis_summary.json` must
      have `method=lidar_depth_assisted_flow` intervals when depth scale was usable; inspect
      `estimated_speed_mps`, distances, `image_translation_direction_deg`, confidence ≤ 0.45,
      `quality=low`, provenance and file roles. Confirm the video, depth, GPS, motion and original
      manifest file hashes are unchanged and the library byte size updates. Recompute after
      Analyze altitude: both summary entries must remain, and reverse install order must work.
- [ ] **Motion fallback without LiDAR:** record a video with GPS on but no depth (or use a
      non-LiDAR device). Run Analyze motion: usable intervals must say `gps_speed_scaled_flow`
      / low confidence ≤ 0.20 and show a warning that this is GPS speed × elapsed time, not a
      visual displacement estimate or independent speed confirmation; distance must not be labelled
      depth-derived. With GPS off and no depth, analysis must report no usable motion and write
      no files (no fabricated IMU-only distance). A photo must not offer the motion action.
- [ ] Drag the live HUD around the viewfinder; confirm it clamps between the top bar and bottom
      controls, does not clip, remembers its position after changing tabs or relaunching, and
      resets with a double-tap or Settings → Reset preferences. Confirm Show live HUD still hides it.
- [ ] Tap focus/expose; verify reticle and device configuration where supported.
- [ ] Adjust exposure bias; verify visible result and that it resets/resumes sensibly.
- [ ] Cycle flash auto/on/off in Photo mode; verify capture metadata and flash behavior.
- [ ] Set self-timer 3 s and 10 s; cancel by changing tabs if supported; verify countdown/capture.
- [ ] Toggle rule-of-thirds grid and live HUD.
- [ ] Switch to Video with the on-screen slider; start/stop; verify recording pill, timer, red
      shutter state and resulting MP4. Confirm the slider stays disabled while recording.
- [ ] Test video with Flash On (torch) and Off.
- [ ] Test microphone allow and deny; confirm videos still work and `hasAudio` is accurate.
- [ ] Record past 60 seconds (ideally several minutes), stop manually, and verify the saved MP4
      duration and telemetry rows cover the full recording window rather than a fixed cap.
- [ ] Fill storage near the reserve threshold; verify recording stops early with a warning and the
      clip still finalizes into a ZIP. Confirm a >4 GiB capture creates a ZIP64 archive and opens in
      Files/external tools; verify a >50,000-sample capture shows the viewer's large-data notice and
      its raw sidecars remain available.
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
      `metadata.json` (app name/ID/version, ZIP id/file name/exported time), media, data files,
      SHA-256 list, and only the enabled data streams.
- [ ] Verify pre-roll/post-roll windows contain no data outside the manifest window.
- [ ] Confirm production captures are marked `source: device` and virtual captures are clearly
      marked `source: simulated` and SIMULATED in UI.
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
- [ ] Video detail shows the playback-readings card, advances its clock at the video frame
      cadence, and the compass/attitude readouts follow the playhead. Pause and scrub and confirm
      the values match the nearest recorded sample; the heading-over-time chart is gone while
      Roll & pitch and motion charts remain.
- [ ] Compass N/E/S/W letters sit outside the dial ring and are not covered by the heading value.
- [ ] A photo's Overview and Location tabs show one shutter-nearest point (no Start/End rows, no
      track line or A/B markers) and no distance/speed chart.
- [ ] "Share with Data Overlay": toggle fields, render a photo and a video, verify the burned-in
      values follow the capture timeline, the video keeps audio, and the system ShareLink opens.
      Confirm cancel/leave does not touch the original archive and the output is temporary.
- [ ] For a photo, confirm the picker adds Camera & lens, Zoom, Aperture, Focal length, Shutter
      speed and ISO; for a video confirm those are not offered while Audio spectrum is. Render a
      photo with camera fields and verify they appear as burned-in chips with real values (missing
      EXIF reads —). Inspect the rendered JPEG in Photos or an EXIF viewer: original EXIF, GPS,
      TIFF and FieldCam UserComment metadata is preserved, orientation is upright and dimensions
      match the output. The original capture and its ZIP stay unchanged.
- [ ] Edit Select all/Clear in a photo picker, switch to a video picker and back, and verify the
      correct offered fields stay selected and render still allows a non-empty selection.
- [ ] Start a long video render and leave the phone idle past the Auto-Lock interval: the screen
      must stay awake, Done/interactive dismissal must be blocked, progress must keep moving, and
      Auto-Lock must be restored afterwards. Cover a render interrupted by backgrounding and a
      writer stall (the wait-timeout error) so it cannot sit at a fake percentage indefinitely.
- [ ] Tap Cancel Rendering partway through a long video: progress stops, the button returns,
      "Render cancelled" is shown, no partial output is left behind, and a new render can start.
- [ ] After a photo/video render completes, confirm the result card shows an inline preview of the
      rendered media (photo image or playable video) and the quick Save Rendered … to Photos
      button requests add-only photo permission and reports success/error. Share still works.
- [ ] Settings → Bug reports → Report a Bug: Safari opens the repository new-issue form with
      the title/body template and app, device and iOS version prefilled. Confirm no report is
      submitted by the app itself and that the user is warned not to include private data.
- [ ] Save photo and video to Photos (add-only allow, deny, then grant in Settings); verify
      `exportedToPhotosAt` and the Saved state.
- [ ] Tap Export Multiple as ZIP: selection mode starts with none selected. Select some cards,
      use Select All and Deselect All (toolbar), then Export Selected as ZIP. Verify the archive
      contains README/export_manifest/catalog and only the selected captures; compare embedded
      bytes with originals and confirm unselected captures were not included.
- [ ] Export with a password: verify an ordinary unzip tool opens it with the password and rejects
      the wrong/no password; leaving both fields empty exports an unprotected ZIP. Confirm the
      context-menu Export ZIP with Password… path works for one capture. Remember ZipCrypto is
      legacy encryption and only a compatibility-level protection.
- [ ] Verify the selected-export mapping still exports all when Select All is used, and that the
      export lastExportedAt updates only for included records.
- [ ] Confirm the Documents/FieldCam folder is visible and usable in the Files app.
- [ ] Force an unreadable index / missing archive in a simulator build and verify recovery and
      diagnostics.

### Privacy and release

- [ ] Verify the built apps' Info.plist usage strings and privacy manifest are present.
- [ ] Confirm no tracking or data collection; review App Store privacy answers.
- [ ] Choose a distribution bundle identifier, signing team and version/build; review the license
      terms (MIT or GPL-3.0 for code; CC BY 4.0 for non-code content) and third-party notices before
      distribution.
- [ ] Run Instruments/leaks on capture/export/video paths; profile large libraries and low disk.

## 9. Browser preview details

Re-run the browser QA with the commands above. It needs Node.js, the installed Microsoft Edge (or
another Chromium/Edge selected with `EDGE_PATH`) and the one-time `playwright-core` install under
`.tools/preview-node/` (ignored by Git). The scripts print written screenshot paths and smoke-test
results; any page error is reported and makes the smoke test exit non-zero.

The design preview is not an iOS simulator and cannot validate native rendering, gestures,
permissions or file-system behavior.

## 10. macOS GitHub Actions CI

The repository is at <https://github.com/DSH-user-2312/fieldcam>. One workflow:
[`.github/workflows/ci.yml`](../.github/workflows/ci.yml), on GitHub-hosted `macos-15` (public
standard runner label), started by pushes to `main`, pull requests and manual dispatch. The former
separate `unsigned-ipa.yml` was merged into this same job so producing the IPA does not need a
second runner start.

Runtime-evidence run: [#50774417293](https://github.com/Minh123lc/fieldcam/actions/runs/50774417293), commit
`9686971b4f2cbcf3dd4c31d633c9fe23b416220c`, started 2026-12-21T09:53:08Z, job success in 3m16s.
Committed changes: open-ended video recording, file-backed media and JSON-Lines telemetry, streaming
sidecar builder, ZIP64 writer/reader, streaming export-all and large-capture viewer limits; sample,
preview and evidence refresh. Toolchain observed: Xcode 16.4 (build 16F6), Apple Swift 6.1.2,
iPhoneSimulator 18.5 SDK, Python 3.15.3. The only build warnings were benign `appintentsmetadata-
processor` messages (no AppIntents.framework dependency) and an `xcodebuild` destination notice.
Earlier signed-simulator runs (including the historical pre-split runs) are listed in section 11.

The combined job runs, on macOS: the 36 core tests; the fresh five-capture harness and validator
(176/176 and 571/571); the 66-file syntax parse; `generate_xcodeproj.py` followed by
`git diff --exit-code -- FieldCam.xcodeproj` and `check_xcode_project.py` (66/66); and
`bash Tools/run_simulator_tests.sh` (signed build of both apps, `codesign` verification of both,
virtual-device launch, UI test and capture validation; see section 11). For pushes to `main` and
manual dispatches, the same job then builds the production `FieldCam` target for `iphoneos` Release
with code signing disabled and packages `FieldCam-unsigned.ipa` plus its `.sha256` as the
`fieldcam-unsigned-ipa` artifact. Pull requests skip the unsigned-IPA steps. It uploads the simulator
evidence, the harness library, verification reports and the unsigned IPA/checksum as artifacts. No
repository secrets and no Apple Developer signing assets are used: the Simulator apps are ad-hoc
signed and the device IPA is unsigned (re-sign before installing). macOS runner minutes are billed at
GitHub's higher macOS multiplier and are subject to the repository plan's Actions allowance.

### Codemagic manual verification + IPA

The manual Codemagic workflow is defined in [`codemagic.yaml`](../codemagic.yaml) (workflow id
`fieldcam-unsigned-ipa`, Mac mini M2, Xcode 16.4). It runs the same verification gates as the
GitHub job: `swift test --package-path FieldCamCore`; the fresh five-capture harness and
independent validator; Swift syntax parse; generated-project diff and project/device-separation
checks; and `bash Tools/run_simulator_tests.sh` (signed simulator apps and virtual-device UI
tests). Only after those pass does it build the production target for `iphoneos` Release and
package the unsigned IPA/checksum. The artifacts also include `artifacts/simtest/**` and
`artifacts/simulator/**` test evidence. A failed test stops the workflow before packaging.

The first test-enabled Codemagic run for commit `4b97ff1` (build #5) passed all gates: 29/29
FieldCamCore tests, 176/176 harness checks, 571/571 validator checks, syntax/project checks, 2/2
Simulator XCUITests, 30/30 simulator-capture checks, then the arm64 device build and IPA package.
It took 6m22s. The unsigned IPA is 2,606,441 bytes with SHA-256
`c8f2299cbba9a2b1b34de9920ccae985f94dc68dae68fe40a196f29a727b4832`; see
[build #5](https://codemagic.io/app/6b2e39b1155c541dfc7bf101/build/6b2e56e52ec2fb6a1d44ccff).

The next green test-enabled build, [#7](https://codemagic.io/app/6b2e39b1155c541dfc7bf101/build/6b2e6d072ec2fb6a1d44d759) at `33f6102`, passed **31/31** FieldCamCore tests (including both new #30 tests), 176/176 harness checks, 571/571 validator checks, 66/66 project checks, 2/2 Simulator XCUITests and 30/30 simulator-capture checks, then the arm64 production build and IPA package. It took 10m4s. The unsigned IPA is 2,649,917 bytes with SHA-256 `39cce50a5502c95f245ed51506f19e76e5b0f71cad9ff27bd105e91e02ee3123`. Its evidence ZIP has 107 CRC-clean entries. That artifact identified itself as 1.3.0 (23); the source version was bumped to 1.4.0 (24) for the subsequent release build. No physical LiDAR device validation was performed.

The release build, [#8](https://codemagic.io/app/6b2e39b1155c541dfc7bf101/build/6b2e7ff72ec2fb6a1d44e05d) at `0401eb2`, is FieldCam **1.4.0 (24)**. It passed **31/31** FieldCamCore tests, 176/176 harness checks, 571/571 validator checks, 66/66 project checks, 2/2 Simulator XCUITests and 30/30 simulator-capture checks, then the arm64 production build and IPA package, in 9m18s. The unsigned IPA is 2,649,917 bytes with SHA-256 `f4951a874ba26f541633f6cbb0c55d78576a8bbe36f2ec9e80bbee27dd717748`; its evidence ZIP is 46,958,717 bytes with 107 CRC-clean entries and SHA-256 `51d06601e9bccf388ec7bce1df2d82446c5f031a1ff515505fd4f1336bbb615f`. Relative to build #7, only `Info.plist` changed (`CFBundleShortVersionString` 1.3.0 → 1.4.0 and `CFBundleVersion` 23 → 24); all other IPA members are byte-identical. No physical LiDAR device validation was performed.

The next green run after the release is [#14](https://codemagic.io/app/6b2e39b1155c541dfc7bf101/build/6b2eb3662ec2fb6a1d44f8e0) at `ea4c324` (7m31s), which covers the issue #31 storage/diagnostics fix and Clear Cache work: **36/36 FieldCamCore tests**, 176/176 harness checks, 571/571 validator checks, 66/66 project checks, 2/2 Simulator XCUITests and 30/30 simulator-capture checks, then the arm64 production build and IPA package. The unsigned IPA is 2,712,438 bytes with SHA-256 `51f497859589523e8cf4e6c003e3741b0201c7b852302145ab9f5c4cc7727acf`; it still identifies itself as FieldCam **1.4.0 (24)** and was not separately published as a GitHub release. Builds #9–#13 exposed CI-only integration mistakes that were fixed before #14: a stale diagnostics cap assertion, swapped Pending-count expectations, a missing depth-size mirror on the virtual camera controller, a missing Settings confirmation-state declaration, and an automation screenshot launch that left the new diagnostic crash prompt covering the UI. No physical LiDAR-device validation was performed.

The latest green run is [#16](https://codemagic.io/app/6b2e39b1155c541dfc7bf101/build/6b310ce32ec2fb6a1d45f12e) at `d205151` (7m54s), covering the issue #32 telemetry staging/legacy-recovery fix: **37/37 FieldCamCore tests**, 176/176 harness checks, 571/571 validator checks, 66/66 project checks, 2/2 Simulator XCUITests and 30/30 simulator-capture checks, then the arm64 production build and IPA package. The unsigned IPA is 2,716,755 bytes with SHA-256 `a52cae9935fdcd66144582a202d75b9162585814229f21ac89323ff178194aa4`; it still identifies itself as FieldCam **1.4.0 (24)** and was not separately published as a GitHub release. Build #15 for `7da5392` compiled all 37 tests but failed on a macOS `/private/var` vs `/var` path-alias assertion in the new test; the assertion was corrected in `d205151` without changing production recovery behavior. No physical LiDAR-device validation was performed. Main after build #16 adds orphan-analysis cache cleanup and the diagnostic-issue-link regression test (38 tests total); these await the next Codemagic run.

Earlier Codemagic build #1 at `1faf272` was the compile-only predecessor and succeeded (`** BUILD
SUCCEEDED **`, unsigned IPA 2,606,441 bytes, SHA-256
`246792460b56055db26f0bdc8528760d4447529edc3c783bd5b18ff010a6be53`); it did not run the test
suite. GitHub's hosted macOS runner was still not being allocated for run 51773920520 (job
completed with no runner and no steps), which is why the manual Codemagic path is useful.

### CI-found issues and fixes (why the runner matters)

Early compile-only runs failed before the first green build; all were real defects that a Windows
syntax pass could not detect:

| Run | Defect | Fix commit |
|---|---|---|
| [50617553142](https://github.com/Minh123lc/fieldcam/actions/runs/50617553142) | The generated project's `Resources` group was orphaned, so Xcode resolved `Assets.xcassets` and `PrivacyInfo.xcprivacy` at the repository root and resource copying failed | `4619731`: correct group parent; project checks extended to resolve every file reference through the group tree (now **66/66**) |
| [50617807152](https://github.com/Minh123lc/fieldcam/actions/runs/50617807152) | `motionManager.availableAttitudeReferenceFrames()` treated as an instance call; `@MainActor` `deinit` read `loaded`; `InfoRow` calls put `monospaced:` after `icon:` | `0f80b67`: class method call, deinit cleanup removed, explicit `InfoRow` initializer |
| [50618109798](https://github.com/Minh123lc/fieldcam/actions/runs/50618109798) | `Date.FormatStyle.TimeStyle.medium` does not exist; `isStartingRecording` was private but read by the camera view | `65fed22`: `.standard` time style; `private(set)` access |
| [50618348319](https://github.com/Minh123lc/fieldcam/actions/runs/50618348319) | `UIImpactFeedbackGenerator.FeedbackStyle.success` does not exist | `229b098`: use `UINotificationFeedbackGenerator().notificationOccurred(.success)` when haptics are enabled |
| [50618587875](https://github.com/Minh123lc/fieldcam/actions/runs/50618587875) | **Success** | — |
| [50628018792](https://github.com/Minh123lc/fieldcam/actions/runs/50628018792) | After binding strong `self` in the virtual video finish task, two remaining `self?.onVideoFinished` optional-chain uses failed to compile | `3ab8447`: use non-optional calls; final run re-verified both targets |
| [50628263651](https://github.com/Minh123lc/fieldcam/actions/runs/50628263651) | **Success** | 66/66 project checks and virtual-device test before the metadata feature. |
| [50761885267](https://github.com/Minh123lc/fieldcam/actions/runs/50761885267) | Passed | Metadata feature: 17 core tests, 176/176 harness, 571/571 validator, both apps signed, UI test 1/1 (29.608 s), capture 20/20 including metadata identity checks. |
| [50774417293](https://github.com/Minh123lc/fieldcam/actions/runs/50774417293) | **Success** | Open-ended streaming implementation: 19 core tests, 176/176 harness, 571/571 validator, both apps signed, UI test 1/1 (28.835 s), capture 20/20; no long video runtime flow. |

Simulator-specific harness issues found while bringing up the runtime test are recorded in
section 11. The earlier compile-only run remains a historical first green build; it did not itself
boot a simulator or run the app.

## 11. Signed virtual-device runtime test (CI)

Runtime-evidence run: **[#50774417293](https://github.com/Minh123lc/fieldcam/actions/runs/50774417293)** —
completed/success on 2026-12-21 (push; commit `9686971`). Job **Build and verify on macOS** took
3m16s. Device: **iPhone 16 Pro Simulator, iOS 18.5 (22F77), arm64** (simulator UDID
`30C6870E-AA68-44A7-B12E-03E531DF4DD1`). Toolchain: Xcode 16.4 (16F6), Apple Swift 6.1.2,
iPhoneSimulator 18.5, Python 3.15.3; result environment macOS 15.8.3. Detailed evidence:
[`simulator-run-summary.md`](../artifacts/verification/simulator-run-summary.md).

Command (also the workflow step):

```bash
bash Tools/run_simulator_tests.sh
```

What that script does:

1. selects an available **iPhone 12 Pro Max** Simulator; if none is pre-created but the runner
   has its device type and an iOS runtime, it creates one, and only if that is impossible falls
   back (with a warning) to the first available iPhone. The chosen name/UDID is written to
   `artifacts/simulator/simulator-selection.txt`;
2. builds the **FieldCam** scheme with `build-for-testing`, ad-hoc Simulator signing
   (`CODE_SIGN_IDENTITY=-`, `CODE_SIGNING_REQUIRED=YES`, `CODE_SIGNING_ALLOWED=YES`), producing
   both `FieldCam.app` and `FieldCamVirtualDevice.app`;
3. runs `codesign --verify --deep --strict` and stores `codesign -dvvv` details for **both** apps;
4. zips both apps, records both SHA-256 hashes, installs both, then launches and screenshots the
   virtual app with the deterministic virtual-device environment;
5. runs XCUITest target `FieldCamUITests` with `-parallel-testing-enabled NO`; the test launches
   `com.fieldcam.app.virtual`; exports the xcresult summary and XCTest attachments (and on failure
   collects simulator logs/container state);
6. copies the virtual app's `Documents/FieldCam` library out of the simulator and runs
   `Tools/validate_simulator_capture.py` against the capture written by the UI test.

Deterministic virtual-device channel used by the test and manual launch:

```text
FIELDCAM_VDEV_SCENARIO=walk
FIELDCAM_VDEV_SEED=24680
FIELDCAM_VDEV_RATE=20
FIELDCAM_VDEV_LAT=10.7769
FIELDCAM_VDEV_LON=106.7009
FIELDCAM_VDEV_NOISE=1.0
```

These variables are read only by `VirtualDeviceConfiguration`, which is compiled only into the
virtual target. Defaults (with no environment) are `walk`, seed `20261220`, 20 Hz, base
10.7769/106.7009. The UI test (`FieldCamVirtualDeviceUITests/testVirtualDeviceCaptureFlow`) asserts:

- camera mode line contains `SIMULATED` (the mode line is `PHOTO · SIMULATED`); HUD stream badge is
  `LIVE SIM FEED`;
- virtual GPS, heading and motion HUD labels exist and the GPS value changes over two seconds;
- the Photo/Video slider exists on the camera screen, enters Video mode, and returns to Photo mode
  (`VIDEO · SIMULATED` / `PHOTO · SIMULATED` mode lines) without adding captures;
- FieldCam Controls toggles Est. speed on; the HUD then shows a separate `EST WALK/RUN … m/s ·
  PEDOMETER · COARSE` estimate and a distinct `GPS speed …` row;
- the shutter shows a `Photo saved as ZIP …` toast;
- Library shows `1 capture` and a `SIM` badge; opening the capture shows `Capture` and `SIMULATED`;
- the capture detail's Analysis tab runs `analysis.runAltitude`; the UI reaches `analysis.result`
  (screenshot `04b-altitude-analysis`) and returns to Overview. The derived JSON/CSV files and
  updated manifest remain in the same capture ZIP;
- the tab bar reaches Settings; there is no `settings.openSimulationLab` button and no `Simulation
  Lab` text;
- after scrolling, the About card shows the simulated model `iPhone 12 Pro Max` and the row is
  hittable (the app identity stays FieldCam Virtual).

The separate `testLandscapeControlsStayCompact` test uses the virtual-only launch value
`FIELDCAM_VDEV_ORIENTATION=landscapeLeft`, then relaunches with `landscapeRight`. It waits for a
landscape window, asserts the shutter is near the matching charging-port edge, that zoom and the
Photo/Video slider share one horizontal row, that opening exposure compensation yields a slider
narrower than 280 pt, and that the exposure control does not intersect the shutter. It then opens
Library and Settings from the landscape camera and asserts both windows are portrait, returns to
Camera and asserts it becomes landscape again. The override calls the same interface-orientation
request path as CoreMotion; it is compiled only into the virtual target's Debug build via the
`VIRTUAL_DEVICE` flag. The capture validator also checks the optional `estimated_velocity`
JSON/CSV/summary files, their `core_motion_pedometer` / `coarse` labels, finite speeds, count
consistency and that GPS location rows still retain their independent speed. After the Analysis
UI flow it checks the three reconstructed-altitude files: provenance and algorithm version, count
and CSV/JSON parity, finite confidence-bounded samples, `fused = offset + barometric change`,
manifest coverage/roles, and the updated library `zipByteSize` (30 checks total).

The detailed result numbers below are from the earlier iPhone 16 Pro run and retain its old device-model string. The current simulator-selection artifact records the model chosen for a run.

Results:

- **Code signatures:** both `FieldCam` and `FieldCamVirtualDevice` report `Signature=adhoc`,
  `TeamIdentifier=not set`, flags `0x2(adhoc)`; `codesign --verify --deep --strict` reports
  `valid on disk` and `satisfies its Designated Requirement` for both. The CI artifact
  `simulator-runtime-evidence` contains `FieldCam-simulator-adhoc-signed.zip` (2,680,457 bytes,
  SHA-256 `5aa2f84e548abe495e7c9eadeb1e4f53ff8392d417082492e79af42b5c825ae5`) and
  `FieldCamVirtualDevice-simulator-adhoc-signed.zip` (2,705,242 bytes, SHA-256
  `d768e1b3683562e32101ea4c3691b202611c3184453fa88664020fad2b71bac5`). This is not an
  iPhone-installable signed IPA.
- **XCUITest:** 1 passed, 0 failed in 28.835 s (result `Passed`, device iPhone 16 Pro / iOS 18.5).
- **Capture written inside the virtual app container:**
  `2EB3E361-D876-4DCC-A354-D4EDC4CA55B2.zip`, 237,997 bytes, created
  `2026-12-21T09:55:51.664Z`; manifest scenario `walk`, seed `24680`, sample rate 20 Hz, base
  10.7769/106.7009, GPS/orientation/motion enabled, device metadata app `FieldCam Virtual` /
  `com.fieldcam.app.virtual`, device model `FieldCam Virtual Device`; **35 rows each** in location,
  heading, orientation and sensor CSVs; media `photo.jpg` 176,365 bytes with SHA-256
  `3e5b53a865f1f63fe2988a81f92f4e887a762fe733938730c857b869e64d20fa` matching the manifest and
  library record. `metadata.json` (verified in the archive) records the app identity and ZIP identity
  `2EB3E361-D876-4DCC-A354-D4EDC4CA55B2`, file name, capture time and export time
  `2026-12-21T09:55:52.040Z`, and is hashed in `manifest.files` with role `metadata`.
- **Independent validator:** **20/20** capture checks passed
  ([`simulator-capture-validation.log`](../artifacts/verification/simulator-capture-validation.log)).
  The archive is
  [`simulator-virtual-walk-capture.zip`](../artifacts/verification/simulator-virtual-walk-capture.zip).
- **Screenshots:** six XCTest attachments from the simulator are in
  [`docs/screenshots/native/`](screenshots/native/) (camera, saved photo, library, capture overview,
  Settings and the scrolled About row); the runner's own simctl launch screenshot is archived as
  [`simulator-virtual-device-camera.png`](../artifacts/verification/simulator-virtual-device-camera.png).
- **Evidence files:** [simulator summary](../artifacts/verification/simulator-run-summary.md),
  [signed build log](../artifacts/verification/simulator-xcodebuild-signed.log),
  [signature info](../artifacts/verification/simulator-codesign-info.log),
  [both app hashes](../artifacts/verification/simulator-signed-apps.sha256),
  [UI test summary](../artifacts/verification/simulator-uitest-summary.json),
  [UI test log](../artifacts/verification/simulator-xcodebuild-uitest.log),
  [capture validation JSON](../artifacts/verification/simulator-capture-validation.json).

### Simulator-test iterations

| Run | Result | Finding / fix |
|---|---|---|
| [50620647861](https://github.com/Minh123lc/fieldcam/actions/runs/50620647861) | Failed | Xcode ran the UI test on an automatic simulator clone before the test could see the camera UI. The scheme now marks the UI test non-parallel and the runner passes `-parallel-testing-enabled NO`; fallback queries and on-failure diagnostics were added. |
| [50621403793](https://github.com/Minh123lc/fieldcam/actions/runs/50621403793) | Failed | The pre-split in-app flow passed except the final seed assertion: the app displays seed `24,680`, while the test looked for `24680`. The assertion was replaced when the app no longer had an in-app lab. |
| [50622120784](https://github.com/Minh123lc/fieldcam/actions/runs/50622120784) | Passed (historical) | Pre-split in-app Simulator Mode build, UI test and 18/18 capture validation. Superseded by the target split. |
| [50627388041](https://github.com/Minh123lc/fieldcam/actions/runs/50627388041) | Passed | First split-target run: 62/62 project checks, both apps signed, virtual UI test 1/1, 18/18 capture validation. Follow-up added the virtual-app scheme and About screenshot/check. |
| [50628018792](https://github.com/Minh123lc/fieldcam/actions/runs/50628018792) | Failed | Compile error from optional chaining left after the strong-`self` refactor in `VirtualCameraController`; fixed by `3ab8447`. |
| [50628263651](https://github.com/Minh123lc/fieldcam/actions/runs/50628263651) | Passed | 66/66 project checks, 50-file parse, both apps built/signed, virtual-device XCUITest 1/1 (28.544 s), capture 18/18, no Swift compile warnings. |
| [50761885267](https://github.com/Minh123lc/fieldcam/actions/runs/50761885267) | Passed | Metadata feature: 17 core tests, 176/176 harness, 571/571 validator, both apps built/signed, UI test 1/1 (29.608 s), capture 20/20 including `metadata.json` identity checks. |
| [50774417293](https://github.com/Minh123lc/fieldcam/actions/runs/50774417293) | **Passed** | Open-ended streaming implementation: 19 core tests, 176/176 harness, 571/571 validator, both apps signed, UI test 1/1 (28.835 s), capture 20/20. The UI flow is still a virtual photo flow; no long video was recorded. |

### Limits of this stage

The signed builds are Simulator-only and ad-hoc signed; they cannot be installed on a physical
iPhone. The test exercised one virtual-device `walk` photo flow and the production target was
compiled and linked but not run. It did not test real camera/microphone/location/motion hardware,
Photos, Files, share sheets, open-ended video, the low-storage stop, long-capture viewer limits,
export-all UI, background/foreground transitions, performance or App Store/device-signing
compliance. The streaming builder and forced ZIP64 paths are covered by core tests; an actual long
recording or >4 GiB archive has not been run. Those remain in the checklist in sections 7–8.

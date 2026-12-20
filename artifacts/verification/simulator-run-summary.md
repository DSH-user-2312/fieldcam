# FieldCam signed-simulator runtime verification

Status: **passed** on a GitHub-hosted macOS runner. This is the evidence behind the simulator
runtime claims in the README and `docs/TESTING.md`.

| | |
|---|---|
| Repository | <https://github.com/Minh123lc/fieldcam> (private) |
| Successful run | [#50622120784](https://github.com/Minh123lc/fieldcam/actions/runs/50622120784) — **completed / success** |
| Commit | `0343e6cca7f50c4b6f36aa4f439e1f30ff3f24e3` (`Accept locale-formatted seed in simulator UI test`) |
| Job | **Build and verify on macOS** — all steps succeeded in 3m29s |
| Runner | GitHub-hosted `macos-15` (result environment: macOS 15.8.3) |
| Toolchain | Xcode 16.4 (16F6), Apple Swift 6.1.2, Python 3.15.3, iPhoneSimulator 18.5 SDK |
| Device under test | **iPhone 16 Pro Simulator, iOS 18.5 (22F77), arm64** |
| UI test | `FieldCamSimulationUITests/testSimulatedSensorChannelCaptureFlow` — **1 passed, 0 failed** in 30.823 s |
| Code signature | Ad-hoc (**“Sign to Run Locally”**) — `Signature=adhoc`, arm64, `codesign --verify --deep --strict` valid |
| Capture validation | **18/18 checks passed** |

## What ran

The workflow step [`Tools/run_simulator_tests.sh`](../../Tools/run_simulator_tests.sh) now:

1. finds and boots an available iPhone Simulator;
2. builds the **FieldCam** scheme for that simulator with `CODE_SIGN_IDENTITY=-`,
   `CODE_SIGNING_REQUIRED=YES`, `CODE_SIGNING_ALLOWED=YES` (ad-hoc simulator signing);
3. runs `codesign --verify --deep --strict` and records the `codesign -dvvv` details;
4. installs the signed app, launches it with the simulated-sensor launch environment, and saves a
   simulator screenshot;
5. runs the XCUITest target `FieldCamUITests` with `-parallel-testing-enabled NO` against the
   signed app; exports the xcresult summary and all XCTest attachments;
6. copies the app's `Documents/FieldCam` container out of the simulator and validates the capture
   written by the UI test with the independent `Tools/validate_simulator_capture.py`.

The UI test launches FieldCam with this deterministic simulated sensor channel:

```text
FIELDCAM_SIMULATION=1
FIELDCAM_SIM_SCENARIO=walk
FIELDCAM_SIM_SEED=24680
FIELDCAM_SIM_RATE=20
FIELDCAM_SIM_LAT=10.7769
FIELDCAM_SIM_LON=106.7009
FIELDCAM_SIM_NOISE=1.0
```

and asserts, through the real SwiftUI accessibility tree:

- camera mode line is `PHOTO · SIMULATED` and the HUD badge is `LIVE SIM FEED`;
- GPS, heading and motion HUD values are present and the GPS value changes over two seconds;
- tapping the shutter produces `Photo saved as ZIP …`;
- the Library shows `1 capture` (the card's `SIM` badge is visible in the attached library screenshot);
- opening the capture shows the navigation title `Capture` and the `SIMULATED` badge;
- the tab bar navigates to **Settings**, then **Simulation Lab** opens and shows
  `LIVE SIMULATED SENSOR FEED` and `Walking loop · seed 24,680` (the app groups digits with the
  current locale).

Six full-resolution XCTest screenshots are exported from the run and archived as native JPEGs in
[`docs/screenshots/native/`](../../docs/screenshots/native/). They show the signed app on the
simulator, not the browser mock.

## Signed build

- Build log: [`simulator-xcodebuild-signed.log`](simulator-xcodebuild-signed.log) — `** BUILD SUCCEEDED **`;
  the target is `FieldCam.app` for `iphonesimulator18.5` (arm64).
- Signing output: [`simulator-codesign-info.log`](simulator-codesign-info.log),
  [`simulator-codesign-verify.log`](simulator-codesign-verify.log).
- `Signature=adhoc`, `TeamIdentifier=not set`, `CodeDirectory flags=0x2(adhoc)`;
  verification: `valid on disk` and `satisfies its Designated Requirement`.
- CI archives the simulator `.app` as `FieldCam-simulator-adhoc-signed.zip` (2,862,843 bytes);
  SHA-256 `68ed23e627cdb591fb5bc3b332c2908228a14da63b4c32f4aba1823b9a365e01`
  (see [`simulator-signed-app.sha256`](simulator-signed-app.sha256)). The upload-run artifact is
  named **simulator-runtime-evidence**.

This is a **simulator ad-hoc signature**, not an Apple Developer Program or App Store signature.
An iPhone/device-signed IPA cannot be produced without a development team certificate and
provisioning profile; that remains a separate, credential-dependent step.

## Simulated sensor channel → capture ZIP

The UI-tested photo was written by the app through the normal library pipeline. The test's
`FIELDCAM_*` launch environment reached the app: the Simulation Lab displayed seed 24,680 and the
capture manifest records the same generator configuration.

| | |
|---|---|
| Capture | `DC5A512F-9771-4693-A61E-A1876B724D94.zip` — title `Photo 2026-12-20 12:01:47` |
| Created | `2026-12-20T12:01:47.546Z` |
| ZIP size | 244,705 bytes |
| Scenario / seed / rate | `walk` / `24680` / `20 Hz` |
| Base coordinate | 10.7769, 106.7009; altitude 12 m |
| Recorded streams | 36 location, 36 heading, 36 orientation, 36 motion rows |
| Media | `media/photo.jpg` (176,245 bytes); SHA-256 `8c829b4f…` checked against manifest and library record |
| Archived copy | [`simulator-simulated-walk-capture.zip`](simulator-simulated-walk-capture.zip) |
| Validation | [`simulator-capture-validation.log`](simulator-capture-validation.log) — 18/18 checks; JSON report alongside |

`Tools/validate_simulator_capture.py` independently checked the library index, ZIP CRC, required
members, simulated manifest, recorder options, all four CSV tables, GPS values near the configured
base, heading ranges, manifest summaries, library sample counts, media SHA-256 and file listing.

## CI iterations

| Run | Result | What it showed |
|---|---|---|
| [50620647861](https://github.com/Minh123lc/fieldcam/actions/runs/50620647861) | Failed | Xcode ran the UI test on an automatically created simulator clone (`Clone 1 of iPhone 16 Pro`) before the test could see the camera UI. Fixed by disabling parallel test execution in the scheme and `-parallel-testing-enabled NO`, and by adding label fallbacks and on-failure diagnostics to the UI test/runner. |
| [50621403793](https://github.com/Minh123lc/fieldcam/actions/runs/50621403793) | Failed | All app flows worked; only the final seed assertion failed because the app formats the seed as `24,680`, not `24680`. The test now strips grouping separators before comparing. |
| [50622120784](https://github.com/Minh123lc/fieldcam/actions/runs/50622120784) | **Passed** | Signed build, signature verification, simulator launch, simulated-sensor UI test, Simulator Lab check and independent 18/18 capture validation all passed. |

The first run's artifacts already contained an ad-hoc signed app and a simulator screenshot with live
simulated GPS/heading/motion values. Later iterations fixed test-harness mechanics, not the sensor
generator or capture pipeline.

## What this still does not prove

Proven here: the signed simulator app launches; its simulated sensor values render and update; the
shutter packages a simulated photo and all sensor tables through the real in-app pipeline; the app
reads its own library; navigation, the tab bar, Settings and Simulation Lab work; the UI test runs
on iOS 18.5 on iPhone 16 Pro.

Not proven: physical-device signing/entitlements, launch on a physical iPhone, a device-signed IPA,
real camera/microphone/CoreLocation/CoreMotion/Photos/Files/share-sheet behavior, real hardware
permissions, video recording/playback, export-all UI, background/foreground transitions, App Store
validation, performance and memory. Those remain in the runtime checklist in `docs/TESTING.md`.

## Reproduce

On macOS with Xcode and an iOS Simulator runtime installed:

```bash
bash Tools/run_simulator_tests.sh
```

The script writes generated outputs to `artifacts/simulator/` (ignored by Git). The selected
evidence from the successful run above is archived in this directory.

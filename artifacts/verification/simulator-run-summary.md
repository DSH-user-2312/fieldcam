# FieldCam signed virtual-device runtime verification

Status: **passed** on a GitHub-hosted macOS runner. This is the evidence behind the runtime claims
in the README and `docs/TESTING.md`.

| | |
|---|---|
| Repository | <https://github.com/Minh123lc/fieldcam> (private) |
| Successful run | [#50628263651](https://github.com/Minh123lc/fieldcam/actions/runs/50628263651) — **completed / success** |
| Commit | `3ab8447a39a2dd3a65d3adc93e4fc1c396fe3cf3` (`Fix virtual video callback and target-aware clip copy`) |
| Job | **Build and verify on macOS** — all steps succeeded in 3m17s |
| Runner | GitHub-hosted `macos-15` (result environment: macOS 15.8.3) |
| Toolchain | Xcode 16.4 (16F6), Apple Swift 6.1.2, Python 3.15.3, iPhoneSimulator 18.5 SDK |
| Device under test | **iPhone 16 Pro Simulator, iOS 18.5 (22F77), arm64** |
| UI test | `FieldCamVirtualDeviceUITests/testVirtualDeviceCaptureFlow` — **1 passed, 0 failed** in 28.544 s |
| Code signatures | Both apps ad-hoc (**“Sign to Run Locally”**) — `Signature=adhoc`, arm64, `codesign --verify --deep --strict` valid |
| Capture validation | **18/18 checks passed** |

## What ran

The workflow step [`Tools/run_simulator_tests.sh`](../../Tools/run_simulator_tests.sh) now:

1. finds and boots an available iPhone Simulator;
2. builds the **FieldCam** scheme with `build-for-testing` for that simulator
   (`CODE_SIGN_IDENTITY=-`, `CODE_SIGNING_REQUIRED=YES`, `CODE_SIGNING_ALLOWED=YES`), producing
   both **FieldCam.app** (production) and **FieldCamVirtualDevice.app** (virtual device);
3. runs `codesign --verify --deep --strict` and records `codesign -dvvv` details for both apps;
4. zips both apps and records both SHA-256 hashes;
5. installs both apps, launches the **virtual** app with the deterministic `FIELDCAM_VDEV_*`
   environment, and saves the runner's own simulator screenshot;
6. runs XCUITest target `FieldCamUITests` with `-parallel-testing-enabled NO`; the test launches
   the virtual app by bundle identifier and exports the xcresult summary and all XCTest attachments;
7. copies the virtual app's `Documents/FieldCam` container out of the simulator and validates the
   capture written by the UI test with the independent `Tools/validate_simulator_capture.py`.

The UI test launches `com.fieldcam.app.virtual` with this deterministic virtual-device channel:

```text
FIELDCAM_VDEV_SCENARIO=walk
FIELDCAM_VDEV_SEED=24680
FIELDCAM_VDEV_RATE=20
FIELDCAM_VDEV_LAT=10.7769
FIELDCAM_VDEV_LON=106.7009
FIELDCAM_VDEV_NOISE=1.0
```

Those variables are read only by the virtual target's `VirtualDeviceConfiguration`; the production
target has no env parsing or simulation mode.

The test asserts, through the real SwiftUI accessibility tree:

- camera mode line contains `SIMULATED` (`PHOTO · SIMULATED`) and the HUD stream badge is
  `LIVE SIM FEED`;
- virtual GPS, heading and motion HUD values are present and the GPS value changes over two seconds;
- tapping the shutter produces `Photo saved as ZIP …`;
- Library shows `1 capture` and a `SIM` badge; opening the capture shows the navigation title
  `Capture` and the `SIMULATED` badge;
- the tab bar reaches Settings; no `settings.openSimulationLab` button and no `Simulation Lab` text
  exist;
- scrolling reaches the About row `Device model: FieldCam Virtual Device`, and the row is hittable.

Six full-resolution XCTest screenshots are exported from the run and archived as native JPEGs in
[`docs/screenshots/native/`](../../docs/screenshots/native/). They show the signed virtual app on the
simulator, not the browser mock. The runner's simctl launch screenshot is archived separately in
this directory.

## Signed builds

- Build log: [`simulator-xcodebuild-signed.log`](simulator-xcodebuild-signed.log) —
  `** TEST BUILD SUCCEEDED **`; both targets were built for `iphonesimulator18.5` (arm64). There
  were no Swift compile warnings; only the benign `appintentsmetadataprocessor` messages remain.
- Signing output: [`simulator-codesign-info.log`](simulator-codesign-info.log),
  [`simulator-codesign-verify.log`](simulator-codesign-verify.log) — both `Signature=adhoc`,
  `TeamIdentifier=not set`, `CodeDirectory flags=0x2(adhoc)`; verification reports
  `valid on disk` and `satisfies its Designated Requirement` for both.
- CI archives the apps as:
  - `FieldCam-simulator-adhoc-signed.zip` (2,519,332 bytes; SHA-256
    `d201807534cf9ab24059b2def27d9ae8935c3d7e2dee4703d4fb5fb3e27d52b8`)
  - `FieldCamVirtualDevice-simulator-adhoc-signed.zip` (2,543,552 bytes; SHA-256
    `84307b7f393c86115a45adac93e47c3c34bfd58d58b46fdd633705b373beb01e`)
  See [`simulator-signed-apps.sha256`](simulator-signed-apps.sha256). The upload artifact is named
  **simulator-runtime-evidence**.
- Both apps carry distinct Info.plists and bundle identifiers: production `com.fieldcam.app`
  (display name FieldCam), virtual `com.fieldcam.app.virtual` (display name FieldCam Virtual).
  This is not an iPhone-installable signed IPA.

## Virtual-device channel → capture ZIP

The UI-tested photo was written by the virtual app through the normal library pipeline. The test's
`FIELDCAM_VDEV_*` launch environment reached the app: the capture manifest records seed 24680, and
the HUD in the attached screenshots shows live deterministic values.

| | |
|---|---|
| Capture | `1562BDD1-8B11-4A3A-99DD-FD7B099FB059.zip` — title `Photo 2026-12-20 13:01:51` |
| Created | `2026-12-20T13:01:51.294Z` |
| ZIP size | 240,874 bytes |
| Scenario / seed / rate | `walk` / `24680` / `20 Hz` |
| Base coordinate | 10.7769, 106.7009; altitude 12 m |
| Recorded streams | 36 location, 36 heading, 36 orientation, 36 motion rows |
| Device metadata | model `FieldCam Virtual Device`, iOS 18.5, app 1.0.0 (1) |
| Media | `media/photo.jpg` (176,403 bytes); SHA-256 `02976eb90db1bf52…` checked against manifest and library record |
| Archived copy | [`simulator-virtual-walk-capture.zip`](simulator-virtual-walk-capture.zip) |
| Validation | [`simulator-capture-validation.log`](simulator-capture-validation.log) — 18/18 checks; JSON report alongside |

`Tools/validate_simulator_capture.py` independently checked the library index, ZIP CRC, required
members, simulated manifest, recorder options, all four CSV tables, GPS values near the configured
base, heading ranges, manifest summaries, library sample counts, media SHA-256 and file listing.

## CI iterations

| Run | Result | What it showed |
|---|---|---|
| [50620647861](https://github.com/Minh123lc/fieldcam/actions/runs/50620647861) | Failed | Xcode ran the pre-split UI test on an automatically created simulator clone before the test could see the camera UI. Fixed by disabling parallel test execution in the scheme and runner, and by adding label fallbacks and on-failure diagnostics. |
| [50621403793](https://github.com/Minh123lc/fieldcam/actions/runs/50621403793) | Failed | The pre-split in-app flow passed except the final seed assertion (app displayed seed `24,680`). Superseded when the simulation UI moved out of the app. |
| [50622120784](https://github.com/Minh123lc/fieldcam/actions/runs/50622120784) | Passed (historical) | Pre-split in-app Simulator Mode build, UI test and 18/18 capture validation; no longer the current architecture. |
| [50627388041](https://github.com/Minh123lc/fieldcam/actions/runs/50627388041) | Passed | First separated-target run: both apps built/signed, virtual test 1/1, capture 18/18, 62/62 project checks. |
| [50628018792](https://github.com/Minh123lc/fieldcam/actions/runs/50628018792) | Failed | A Swift compile error from optional chaining left after the strong-`self` refactor in `VirtualCameraController`. Fixed in commit `3ab8447`. |
| [50628263651](https://github.com/Minh123lc/fieldcam/actions/runs/50628263651) | **Passed** | Both apps signed, virtual-device UI test passed (28.544 s), capture validation 18/18, 66/66 project checks, no Swift compile warnings. |

## What this still does not prove

Proven here: both app targets compile, link and are ad-hoc signed for the simulator; the virtual app
launches; its virtual-device feeds render and update; the shutter packages a simulated photo and all
sensor tables through the real app capture pipeline; the app reads its own library; shared
navigation, the tab bar, Settings and the no-Simulation-Lab assertion work; the UI test shows the
About row for `FieldCam Virtual Device`; and the resulting ZIP passes 18/18 independent checks on
iOS 18.5 / iPhone 16 Pro Simulator.

Not proven: physical-device signing/entitlements, launch on a physical iPhone, a device-signed IPA,
runtime behavior of the production target's real camera/microphone/CoreLocation/CoreMotion/Photos/
Files/share-sheet paths, real hardware permissions, video recording/playback, export-all UI,
background/foreground transitions, App Store validation, performance and memory. Those remain in
the runtime checklist in `docs/TESTING.md`.

## Reproduce

On macOS with Xcode and an iOS Simulator runtime installed:

```bash
bash Tools/run_simulator_tests.sh
```

The script writes generated outputs to `artifacts/simulator/` (ignored by Git). The selected
evidence from the successful run above is archived in this directory.

# Verification artifacts

These are the logs/outputs behind the claims in [`docs/TESTING.md`](../../docs/TESTING.md).
Local Windows logs were produced on Windows 11 (x86_64) with Swift 6.4.4 and Python 3; macOS logs
come from GitHub Actions runs on 2026-12-20 and 2026-12-21. The runtime logs were refreshed from the
open-ended streaming run [#50774417293](https://github.com/Minh123lc/fieldcam/actions/runs/50774417293).

| File | Content | Result |
|---|---|---|
| [`swift-test.log`](swift-test.log) | `swift test --package-path FieldCamCore` output | 19 tests, 0 failures (includes streaming file-media/telemetry and forced ZIP64) |
| [`harness-run.log`](harness-run.log) | `fieldcam-simtest` command output | 176/176 checks |
| [`validator-run.log`](validator-run.log) | Independent stdlib-only Python validator output | 571/571 checks, PASS |
| [`swift-parse-check.log`](swift-parse-check.log) | `swiftc -parse` invocation/result for 52 files (37 app + 14 core + 1 UI test) | exit 0 (syntax only) |
| [`xcode-generate.log`](xcode-generate.log) | Project generator output | 3 targets; production 41, virtual 44, UI test 1 Swift sources; both schemes |
| [`xcode-project-check.log`](xcode-project-check.log) | Project/plist/privacy/target-separation/scheme checks | **66/66 checks** |
| [`xcode-project-check.json`](xcode-project-check.json) | Machine-readable copy of the structural checks | passed |
| [`preview-generate.log`](preview-generate.log) | Browser preview generator output | 5 captures embedded |
| [`preview-smoke.log`](preview-smoke.log) | Headless Edge interaction smoke test | 8/8 groups, no page errors |
| [`preview-screenshots.log`](preview-screenshots.log) | Headless Edge screenshot capture output | 14 preview PNGs |
| [`github-actions-ci-summary.md`](github-actions-ci-summary.md) | First successful compile-only macOS CI run, toolchains, earlier failure/fix history | historical run 50618587875; later runtime runs noted inside |
| [`github-actions-xcodebuild.log`](github-actions-xcodebuild.log) | `xcodebuild` output from that compile-only run | `** BUILD SUCCEEDED **` (unsigned, Xcode 16.4) |
| [`simulator-run-summary.md`](simulator-run-summary.md) | Signed builds, virtual-device UI test and capture validation | **run 50774417293, passed** |
| [`simulator-xcodebuild-signed.log`](simulator-xcodebuild-signed.log) | `xcodebuild` output for the ad-hoc signed production and virtual apps | `** TEST BUILD SUCCEEDED **`; no Swift compile warnings |
| [`simulator-codesign-info.log`](simulator-codesign-info.log) / [`simulator-codesign-verify.log`](simulator-codesign-verify.log) | `codesign -dvvv` / `codesign --verify --deep --strict` for both apps | both `Signature=adhoc`; valid on disk; satisfies their Designated Requirements |
| [`simulator-signed-apps.sha256`](simulator-signed-apps.sha256) | SHA-256 of the two CI-archived ad-hoc signed app bundles | production `5aa2f84e…`, virtual `d768e1b3…` |
| [`simulator-xcodebuild-uitest.log`](simulator-xcodebuild-uitest.log) / [`simulator-uitest-summary.json`](simulator-uitest-summary.json) | XCUITest log and xcresult summary for `FieldCamUITests` against the virtual app | 1 passed, 0 failed in 28.835 s (iPhone 16 Pro, iOS 18.5) |
| [`simulator-capture-validation.log`](simulator-capture-validation.log) / [`.json`](simulator-capture-validation.json) | Independent check of the virtual-app-written capture | 20/20 checks passed |
| [`simulator-virtual-walk-capture.zip`](simulator-virtual-walk-capture.zip) | Photo + telemetry ZIP written by the signed virtual app, including `metadata.json` | 35 rows per stream, scenario `walk`, seed `24680`, 20 Hz, app `FieldCam Virtual` / `com.fieldcam.app.virtual` |
| [`simulator-toolchain.log`](simulator-toolchain.log) | Toolchain details from the successful runtime run | Xcode 16.4, Swift 6.1.2, iPhone 16 Pro / iOS 18.5 |
| [`simulator-simctl-launch.log`](simulator-simctl-launch.log) | Virtual bundle identifier launched by the runner | `com.fieldcam.app.virtual` |
| [`simulator-virtual-device-camera.png`](simulator-virtual-device-camera.png) | Runner's simctl screenshot of the launched virtual app | live virtual camera/sensor HUD |

The fuller machine-readable reports and outputs remain with their producer:

- [`../simtest/verification-report.json`](../simtest/verification-report.json) — every harness check,
  the five capture records/entry lists/checksums and export metadata.
- [`../simtest/validation-report.json`](../simtest/validation-report.json) — every independent
  validator check.
- [`../simtest/library/`](../simtest/library/) — the generated library (archives, thumbnails, export).
- [`../sample-captures/`](../sample-captures/) — the curated five-capture pack and README.
- [`../../docs/screenshots/`](../../docs/screenshots/) — browser-preview PNGs.
- [`../../docs/screenshots/native/`](../../docs/screenshots/native/) — six JPEGs captured by the
  XCUITest run on the signed virtual app.

## Scope warning

The Windows logs prove the pure Swift core, formats and local project structure. The GitHub Actions
logs prove that both app targets compile, link and are ad-hoc signed for the Simulator, and that the
**virtual** app is executed on an iPhone 16 Pro Simulator (iOS 18.5) with UI automation and the
deterministic virtual-device channel. The virtual-app-written ZIP is independently validated.
Nothing here proves a physical-device or App Store signing flow, launch on a physical iPhone, or
runtime behavior of the real camera, microphone, CoreLocation, CoreMotion, Photos, Files or share
sheet. No real hardware sensor was used. The production target is compiled and checked to contain no
virtual-device backend or simulator engine. The browser preview QA exercises a mock UI. Open-ended
video streaming, low-storage stopping, >4 GiB ZIP64 archives and long-capture viewer limits have
core/syntax/streaming-builder coverage but no long real-device run. The precise scope of each check
and the remaining runtime checklist are in `docs/TESTING.md`.

The harness/library contents are regenerated on each run, so capture UUIDs and some bytes differ
from run to run even though simulator values for a given configuration are deterministic.

`swift-test.log` contains the XCTest run (19 tests) and then Swift Testing's discovery summary
showing 0 tests, because this package uses XCTest. The XCTest suite is the relevant result.

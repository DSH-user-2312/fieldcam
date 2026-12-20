# Verification artifacts

These are the logs/outputs behind the claims in [`docs/TESTING.md`](../../docs/TESTING.md).
Local Windows logs were produced on Windows 11 (x86_64) with Swift 6.4.4 and Python 3; macOS logs
come from GitHub Actions runs on 2026-12-20.

| File | Content | Result |
|---|---|---|
| [`swift-test.log`](swift-test.log) | `swift test --package-path FieldCamCore` output | 16 tests, 0 failures |
| [`harness-run.log`](harness-run.log) | `fieldcam-simtest` command output | 151/151 checks |
| [`validator-run.log`](validator-run.log) | Independent stdlib-only Python validator output | 541/541 checks, PASS |
| [`swift-parse-check.log`](swift-parse-check.log) | `swiftc -parse` invocation/result for 41 files (28 app + 12 core + 1 UI test) | exit 0 (syntax only) |
| [`xcode-generate.log`](xcode-generate.log) | Project generator output | 40 app/core + 1 UI test Swift sources, 2 resources, app + UI test targets |
| [`xcode-project-check.log`](xcode-project-check.log) | Project/plist/privacy structural checks | 40/40 checks |
| [`xcode-project-check.json`](xcode-project-check.json) | Machine-readable copy of the structural checks | passed |
| [`preview-generate.log`](preview-generate.log) | Browser preview generator output | 5 captures embedded |
| [`preview-smoke.log`](preview-smoke.log) | Headless Edge interaction smoke test | 8/8 groups, no page errors |
| [`preview-screenshots.log`](preview-screenshots.log) | Headless Edge screenshot capture output | 14 preview PNGs |
| [`github-actions-ci-summary.md`](github-actions-ci-summary.md) | First successful compile-only macOS CI run, toolchains, earlier failure/fix history | run 50618587875, success (unsigned simulator build) |
| [`github-actions-xcodebuild.log`](github-actions-xcodebuild.log) | `xcodebuild` output from that compile-only run | `** BUILD SUCCEEDED **` (unsigned, Xcode 16.4) |
| [`simulator-run-summary.md`](simulator-run-summary.md) | Signed simulator build, runtime UI test, simulated sensor channel and capture validation | **run 50622120784, passed** |
| [`simulator-xcodebuild-signed.log`](simulator-xcodebuild-signed.log) | `xcodebuild` output for the ad-hoc signed Simulator app | `** BUILD SUCCEEDED **` |
| [`simulator-codesign-info.log`](simulator-codesign-info.log) / [`simulator-codesign-verify.log`](simulator-codesign-verify.log) | `codesign -dvvv` / `codesign --verify --deep --strict` | `Signature=adhoc`, valid on disk, satisfies its Designated Requirement |
| [`simulator-xcodebuild-uitest.log`](simulator-xcodebuild-uitest.log) / [`simulator-uitest-summary.json`](simulator-uitest-summary.json) | XCUITest log and xcresult summary for `FieldCamUITests` | 1 passed, 0 failed (iPhone 16 Pro, iOS 18.5) |
| [`simulator-capture-validation.log`](simulator-capture-validation.log) / [`.json`](simulator-capture-validation.json) | Independent check of the simulator-written capture | 18/18 checks passed |
| [`simulator-simulated-walk-capture.zip`](simulator-simulated-walk-capture.zip) | Photo + telemetry ZIP written by the signed app in Simulator Mode | 36 rows per stream, scenario `walk`, seed `24680`, 20 Hz |
| [`simulator-signed-app.sha256`](simulator-signed-app.sha256) | SHA-256 of the CI-archived ad-hoc signed simulator app | `68ed23e627cd…` |
| [`simulator-toolchain.log`](simulator-toolchain.log) | Toolchain and simulator details from the successful runtime run | Xcode 16.4, Swift 6.1.2, iPhone 16 Pro / iOS 18.5 |

The fuller machine-readable reports and outputs remain with their producer:

- [`../simtest/verification-report.json`](../simtest/verification-report.json) — every harness check,
  the five capture records/entry lists/checksums and export metadata.
- [`../simtest/validation-report.json`](../simtest/validation-report.json) — every independent
  validator check.
- [`../simtest/library/`](../simtest/library/) — the generated library (archives, thumbnails, export).
- [`../sample-captures/`](../sample-captures/) — the curated five-capture pack and README.
- [`../../docs/screenshots/`](../../docs/screenshots/) — browser-preview PNGs.
- [`../../docs/screenshots/native/`](../../docs/screenshots/native/) — six JPEGs captured by the
  XCUITest run on the signed Simulator app.

## Scope warning

The Windows logs prove the pure Swift core, formats and local project structure. The GitHub Actions
logs prove that the app compiles for an unsigned generic Simulator build (first run) and, in later
runs, is **ad-hoc signed and executed on an iPhone 16 Pro Simulator (iOS 18.5)** with UI automation
and FieldCam's deterministic simulated sensor channel. The simulator-written ZIP is independently
validated. Nothing here proves a physical-device or App Store signing flow, launch on a physical
iPhone, or behavior of the real camera, microphone, CoreLocation, CoreMotion, Photos, Files or
share sheet. No real hardware sensor was used. The browser preview QA exercises a mock UI. The
precise scope of each check and the remaining runtime checklist are in `docs/TESTING.md`.

The harness/library contents are regenerated on each run, so capture UUIDs and some bytes differ
from run to run even though simulator values for a given configuration are deterministic.

`swift-test.log` contains the XCTest run (16 tests) and then Swift Testing's discovery summary
showing 0 tests, because this package uses XCTest. The XCTest suite is the relevant result.

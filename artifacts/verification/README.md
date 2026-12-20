# Verification artifacts

These are the logs/outputs behind the claims in [`docs/TESTING.md`](../../docs/TESTING.md).
They were produced on Windows 11 (x86_64) with Swift 6.4.4 and Python 3 on 2026-12-20, plus a
successful macOS 15 GitHub Actions run (`50618587875`) on the same date.

| File | Content | Result |
|---|---|---|
| [`swift-test.log`](swift-test.log) | `swift test --package-path FieldCamCore` output | 16 tests, 0 failures |
| [`harness-run.log`](harness-run.log) | `fieldcam-simtest` command output | 151/151 checks |
| [`validator-run.log`](validator-run.log) | Independent stdlib-only Python validator output | 541/541 checks, PASS |
| [`swift-parse-check.log`](swift-parse-check.log) | `swiftc -parse` invocation/result for 40 app+core files | exit 0 (syntax only) |
| [`xcode-generate.log`](xcode-generate.log) | Project generator output | 40 Swift sources, 2 resources |
| [`xcode-project-check.log`](xcode-project-check.log) | Project/plist/privacy structural checks | 29/29 checks |
| [`xcode-project-check.json`](xcode-project-check.json) | Machine-readable copy of the structural checks | passed |
| [`preview-generate.log`](preview-generate.log) | Browser preview generator output | 5 captures embedded |
| [`preview-smoke.log`](preview-smoke.log) | Headless Edge interaction smoke test | 8/8 groups, no page errors |
| [`preview-screenshots.log`](preview-screenshots.log) | Headless Edge screenshot capture output | 14 PNGs |
| [`github-actions-ci-summary.md`](github-actions-ci-summary.md) | macOS CI evidence, toolchain versions, run URLs and earlier failure/fix history | run 50618587875, success |
| [`github-actions-xcodebuild.log`](github-actions-xcodebuild.log) | Full `xcodebuild` output from the successful CI run | `** BUILD SUCCEEDED **` (unsigned iOS Simulator, Xcode 16.4) |

The fuller machine-readable reports remain with their producer:

- [`../simtest/verification-report.json`](../simtest/verification-report.json) — every harness check,
  the five capture records/entry lists/checksums and export metadata.
- [`../simtest/validation-report.json`](../simtest/validation-report.json) — every independent
  validator check.
- [`../simtest/library/`](../simtest/library/) — the generated library (archives, thumbnails, export).
- [`../sample-captures/`](../sample-captures/) — the curated five-capture pack and README.
- [`../../docs/screenshots/`](../../docs/screenshots/) — rendered browser-preview PNGs.

## Scope warning

The Windows logs prove the pure Swift core, formats and local project structure; the GitHub
Actions logs prove that the app compiles and links for an unsigned iOS Simulator Debug build.
Nothing here proves runtime behavior, device signing or any physical-device test: no simulator was
booted, no app was installed and no iPhone was used. The browser preview QA exercises a mock UI.
The precise scope of each check and the outstanding runtime checklist are in `docs/TESTING.md`.

The harness/library contents are regenerated on each run, so capture UUIDs and some bytes differ
from run to run even though simulator values for a given configuration are deterministic.

`swift-test.log` contains the XCTest run (16 tests) and then Swift Testing's discovery summary
showing 0 tests, because this package uses XCTest. The XCTest suite is the relevant result.

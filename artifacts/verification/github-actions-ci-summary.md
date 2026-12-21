# FieldCam macOS CI — first successful run

> **Later update (2026-12-21):** the runtime gap described below has since been addressed. The app
> is now split into production `FieldCam` and virtual `FieldCamVirtualDevice` targets; CI builds and
> ad-hoc signs both, then runs the virtual-device UI test on an iPhone 16 Pro Simulator (iOS 18.5)
> and validates the resulting capture ZIP (20/20 checks, including `metadata.json` app/ZIP identity).
> The streaming implementation adds open-ended video, file-backed media/telemetry and ZIP64; its
> runtime-evidence run is
> [#50774417293](https://github.com/Minh123lc/fieldcam/actions/runs/50774417293) (19 core tests,
> 176/176 harness, 571/571 validator, 66/66 project checks, 52-file syntax parse, both apps signed,
> virtual test 1/1, capture 20/20); see [`simulator-run-summary.md`](simulator-run-summary.md).
> This file remains the historical record of the first successful **compile-only** macOS run; its
> “not proven” notes describe that run, not the current state of the repository.

| | |
|---|---|
| Repository | <https://github.com/Minh123lc/fieldcam> (private) |
| Workflow | `.github/workflows/ci.yml` — **macOS CI** |
| Successful run | [#50618587875](https://github.com/Minh123lc/fieldcam/actions/runs/50618587875) |
| Commit | `229b0989e1c62b99252ec2dc6ed55bd0eb13715b` |
| Trigger | push to `main` |
| Runner | GitHub-hosted `macos-15` |
| Xcode | 16.4 (build 16F6), `/Applications/Xcode_16.4.app` |
| Swift | Apple Swift 6.1.2 (`swiftlang-6.1.2.1.2 clang-1700.0.13.5`) |
| Python | 3.15.3 |
| Simulator SDK | iPhoneSimulator 18.5 |
| Result | **success**; `xcodebuild` reports `** BUILD SUCCEEDED **` |
| Warnings | 1 benign `appintentsmetadataprocessor` message (no AppIntents.framework dependency) |

## Job steps (all succeeded)

1. Show toolchain versions
2. Run FieldCamCore unit tests
3. Generate and independently validate capture artifacts
4. Syntax-check app and core Swift sources
5. Verify generated Xcode project is current
6. Build FieldCam for iOS Simulator
7. Upload Xcode build log / verification reports

The build command was:

```text
xcodebuild -project FieldCam.xcodeproj -scheme FieldCam -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath DerivedData \
  CODE_SIGNING_ALLOWED=NO build
```

The archived build log is [`github-actions-xcodebuild.log`](github-actions-xcodebuild.log). It contains
the final `** BUILD SUCCEEDED **` line. That compile-only run was an unsigned Debug simulator build;
no simulator was booted, no app was installed and no runtime/device test was executed.

## Earlier failed runs and what they caught

| Run | Failure | Fix commit |
|---|---|---|
| [50617553142](https://github.com/Minh123lc/fieldcam/actions/runs/50617553142) | `PrivacyInfo.xcprivacy` / `Assets.xcassets` resolved at repo root instead of `FieldCam/Resources/`: the generator's Resources group was orphaned from the group tree | `4619731` — correct parent key; add group-path checks (project checks grew 26 → 29) |
| [50617807152](https://github.com/Minh123lc/fieldcam/actions/runs/50617807152) | Swift compile errors: instance use of class method `CMMotionManager.availableAttitudeReferenceFrames()`; `@MainActor` deinit reading `loaded`; `InfoRow` call sites passing `monospaced:` after `icon:` | `0f80b67` — static/class call, remove deinit cleanup, explicit `InfoRow` initializer |
| [50618109798](https://github.com/Minh123lc/fieldcam/actions/runs/50618109798) | Swift compile errors: invalid `Date.FormatStyle.TimeStyle.medium`; private `isStartingRecording` read by the camera view | `65fed22` — use `.standard` and `private(set)` |
| [50618348319](https://github.com/Minh123lc/fieldcam/actions/runs/50618348319) | Swift compile error: `UIImpactFeedbackGenerator.FeedbackStyle.success` does not exist | `229b098` — use `UINotificationFeedbackGenerator().notificationOccurred(.success)` gated by haptics setting |
| [50618587875](https://github.com/Minh123lc/fieldcam/actions/runs/50618587875) | **Success** | — |

These were genuine project/API/access-level errors that the Windows `swiftc -parse` pass could not
detect; the macOS runner was necessary to make the native build trustworthy.

## What this proves — and does not

Proven: the checked-in Xcode project resolves its resources and sources, compiles and links the
FieldCam app for a generic iOS 17+ simulator destination with Xcode 16.4; core tests, harness
checks, artifact validation and the generated-project consistency check pass on macOS too.

Not proven by **this compile-only run**: runtime behavior, signing, launch on a simulator/device,
camera, microphone, CoreLocation, CoreMotion, Photos, Files, share sheets, SwiftUI rendering or the
virtual H.264 renderer. Simulator execution of the virtual-device target was verified later;
physical-device behavior, production hardware paths and the remaining runtime items still require
the checklist in `docs/TESTING.md`.

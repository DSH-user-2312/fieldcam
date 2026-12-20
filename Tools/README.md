# Tools

Checked-in generators, validators and design-preview QA. The Swift library/CLI remain the source
of truth for capture generation.

| Script | Needs | Purpose |
|---|---|---|
| `generate_demo_media.py` | Pillow, numpy, FFmpeg | Renders `DemoMedia/simulated-landscape-photo.jpg`, thumbnail, camera-preview background and the 4 s H.264 demo video. |
| `generate_app_icon.py` | Pillow | Renders the 1024×1024 app icon. |
| `generate_xcodeproj.py` | Python stdlib | Writes `FieldCam.xcodeproj` (production `FieldCam`, virtual `FieldCamVirtualDevice`, and `FieldCamUITests` targets) and shared `FieldCam` / `FieldCamVirtualDevice` schemes from the files on disk. Production and virtual targets share the same app source but select different `Devices/Real` / `Devices/Virtual` backends at compile time. |
| `check_xcode_project.py` | `pbxproj` | Checks the generated project with `pbxproj`: three targets, source membership and production/virtual separation, both Info.plists, UI-test target/dependency, scheme and privacy manifest. |
| `validate_artifacts.py` | Python stdlib | Independent CRC/hash/schema/catalog checks of the harness output. |
| `validate_simulator_capture.py` | Python stdlib | Independent checks of a capture ZIP written by the signed virtual app inside the iOS Simulator. |
| `run_simulator_tests.sh` | macOS, Xcode, iOS Simulator runtime | Builds and ad-hoc-signs both the production and virtual apps, verifies both signatures, launches the virtual app with the deterministic `FIELDCAM_VDEV_*` channel, runs `FieldCamUITests` against `FieldCamVirtualDevice`, and validates the resulting capture. |
| `export_sample_captures.py` | Python stdlib | Copies the latest harness library (minus empty `tmp/`) to `artifacts/sample-captures/` and writes its README. |
| `generate_preview.py` | Pillow | Builds the self-contained `preview/index.html` from the harness library, demo media and preview sources. |
| `preview_template.html`, `preview_style.css`, `preview_core.js`, `preview_detail.js` | — | Browser design-preview sources (not iOS app code). |
| `capture_preview_screenshots.js` | Node, playwright-core, Edge/Chromium | Renders the 14 mobile/desktop screenshots into `docs/screenshots/`. |
| `preview_smoke_test.js` | Node, playwright-core, Edge/Chromium | Clicks/interacts with the preview and fails on page errors. |

## Typical order

```powershell
# After swift test / fieldcam-simtest / validate_artifacts (see docs/TESTING.md):
python Tools\export_sample_captures.py
python Tools\generate_preview.py
python Tools\generate_xcodeproj.py
python Tools\check_xcode_project.py
```

Python packages: `python -m pip install -r Tools\requirements.txt`. The preview JS needs
`playwright-core`, installed outside the repository-tracked tree as described in the README:

```powershell
npm install --prefix .tools\preview-node playwright-core --no-fund --no-audit
node Tools\preview_smoke_test.js
node Tools\capture_preview_screenshots.js
```

`generate_demo_media.py --skip-video` regenerates the stills and clean camera-preview background
without invoking FFmpeg. The scene generator is procedural; no external image or video assets are
used.

The two Node scripts locate `.tools/preview-node/node_modules/playwright-core` relative to the
repository root and drive the Microsoft Edge install by default. Set `EDGE_PATH` to use another
Chromium/Edge executable. The browser preview and QA scripts are development tools only; they are
not part of the iOS app.

The preview sources are ordinary HTML/CSS/JS designed to match the SwiftUI screens. They cannot
validate native rendering, permissions, Photos, AVFoundation or file-system behavior. See
[`docs/TESTING.md`](../docs/TESTING.md) for the verification scope.

## Signed Simulator runtime test

On macOS with Xcode and an iOS Simulator runtime installed:

```bash
bash Tools/run_simulator_tests.sh
```

The script writes generated logs, screenshots, the signed app zips, the xcresult bundle and the app's
captured library to `artifacts/simulator/` (ignored by Git). `FieldCamUITests` is the XCUITest
target, and the test launches the `FieldCamVirtualDevice` app target with deterministic
`FIELDCAM_VDEV_*` overrides. Those environment variables are read only by the virtual target;
the production app has no simulation switch. Selected evidence from CI is archived under
[`artifacts/verification/`](../artifacts/verification/README.md). See
[`docs/TESTING.md` §11](../docs/TESTING.md#11-signed-simulator-runtime-test-ci).

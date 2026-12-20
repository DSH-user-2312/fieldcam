# FieldCam architecture

This document describes the design of the native app and its shared Swift core. The browser preview
is a separate, non-native presentation of the same data and is intentionally not part of the app
runtime.

## 1. System shape

```text
┌────────────────────────────── FieldCam app (SwiftUI) ──────────────────────────────┐
│ AppEnvironment · SettingsStore · LibraryStore                                        │
│ RootView tabs: CameraScreen · LibraryScreen · SettingsScreen (+ Simulation Lab)      │
│ CameraViewModel / CameraController / SimulatedSceneRenderer / sensor trackers        │
│ CaptureDetailView + tabs, map, compass, charts, media viewers, Photos exporter       │
└───────────────────────────────────┬──────────────────────────────────────────────────┘
                                    │ links sources directly in the Xcode target
┌───────────────────────────────────▼──────────────────────────────────────────────────┐
│ FieldCamCore (Foundation only)                                                        │
│ Models · SensorSimulator · CaptureSampleStore · CaptureBuilder · serialization        │
│ ZipArchiveWriter / ZipArchiveReader · Deflate / Inflate · SHA256 · CRC32              │
│ CaptureLibrary (Captures, Thumbnails, Exports, library.json, export-all)              │
└───────────────────────────────────────────────────────────────────────────────────────┘
                                    ▲ used by
                 fieldcam-simtest CLI (five fixture captures) + XCTest suite
```

`FieldCamCore` has no UIKit, AVFoundation, CoreLocation or CoreMotion dependency. That is why it
can be compiled and tested on Windows, and why the Xcode target compiles those 12 source files
directly instead of resolving the Swift package. The package manifest (`FieldCamCore/Package.swift`)
remains the entry point for `swift test` and `fieldcam-simtest`.

Source counts: the app target has 28 app Swift files + 12 core Swift files = 40. A separate
`FieldCamUITests` target contains one XCUITest source file; the shared scheme both builds the app
and runs that UI test.

## 2. App shell and state

- `FieldCamApp` creates one `AppEnvironment` and injects it, the `SettingsStore` and the
  `LibraryStore` as environment objects. The app forces dark mode and the amber tint.
- `AppEnvironment` owns the selected root tab, the transient toast and the two long-lived stores.
- `RootView` is a three-tab `TabView`: Camera, Library, Settings. The Camera screen hides the tab
  bar and uses its own bottom controls with a thumbnail shortcut to the Library and a gear to
  Settings; the browser preview mirrors that layout.
- `SettingsStore` persists `AppSettings` as JSON in `UserDefaults` under `FieldCam.settings.v1`.
  It persists recorder toggles, sensor rate, pre/post-roll, flash/timer defaults, grid, HUD and
  haptics. **Video mode is deliberately not persisted**; it lives in `CameraViewModel.videoEnabled`
  and resets on each launch.
- Simulator Mode is forced by `-FieldCamSimulation` or `FIELDCAM_SIMULATION=1`. On an iOS Simulator
  build it is enabled once automatically (guarded by `FieldCam.didAutoEnableSimulator` and
  `FIELDCAM_SIMULATION != 0`).
- `LibraryStore` owns the on-disk `CaptureLibrary` and publishes records and busy flags. Save and
  export-all work is done off the main actor with a fresh `CaptureLibrary` instance for the same
  root directory, then the published records are reloaded.

## 3. Camera stack

### Real hardware

`CameraController` is an `AVCaptureSession` wrapper. A serial `sessionQueue` owns configuration,
start/stop, device input changes, lens switching, zoom and the recording state; UI-facing properties
are `@Published` and updated on the main queue.

- Inputs: back wide, back ultra-wide when present, front wide; an optional audio input for video.
- Outputs: `AVCapturePhotoOutput` and `AVCaptureMovieFileOutput`.
- Session preset: `.photo` in Photo mode, `.hd1920x1080` in Video mode when supported (falls back
  to `.high`). Video connections use video rotation angle 90°, matching the portrait-only app.
- Video limit: 60 s (`AVCaptureMovieFileOutput.maxRecordedDuration`).
- Photo flash uses `FlashSetting` (auto/on/off); video torch is enabled when flash is On.
- Tap-to-focus/expose and exposure bias lock/config the active device when supported. Lens
  switching and zoom are clamped to the active format and per-lens UI caps.
- Microphone permission is requested when Video mode is enabled. If audio is denied, video still
  records without an audio track and `camera.hasAudio` reflects that.
- `CameraPreviewView` is a `UIViewRepresentable` wrapping an `AVCaptureVideoPreviewLayer`; taps
  map to device focus points and report the layer point for the focus reticle.

### Simulated camera

`SimulatedSceneRenderer` draws an original procedural dusk landscape with UIKit/CoreGraphics:
layered sky, sun, ridges, lake reflection, trail, lantern, drone, viewfinder-style watermark and a
zoom/camera-position-dependent composition. It exposes:

- `image(size:...)` for live frames/previews,
- `photoJPEG(...)` and `thumbnailJPEG(...)`,
- `renderVideo(to:duration:fps:size:...)`, which renders frames and encodes H.264 through
  `AVAssetWriter`/`AVAssetWriterInputPixelBufferAdaptor` at 540×960, 20 fps (2.4 Mbit/s average
  target) and returns the MP4 bytes.

Photos use 1200×1600 JPEGs, thumbnails 360×480. The live simulated preview and the video loop share
the same renderer so a recording looks like the viewfinder. The Windows harness and browser
preview use the separate offline Python-generated demo media in `DemoMedia/`, not this renderer.

### Orchestration

`CameraViewModel` (`@MainActor`) is the coordinator. It owns the hardware controller, location and
motion trackers, a `CaptureSampleStore` with 180 s retention, and the simulation timer/simulator.
`CameraScreen` attaches it on appear, pauses it when the camera tab disappears or the app goes to
background, resumes on return, and forwards settings changes. Capture produces a `CaptureDraft`
that is handed to `LibraryStore.save(draft:)`.

## 4. Capture sequence

```text
user shutter / record pressed
        │
        ├── timer countdown (if configured)
        ├── resolve camera info, exposure, flash, zoom, enabled toggles
        ├── real path: AVCapturePhotoOutput or AVCaptureMovieFileOutput
        │   simulated path: SimulatedSceneRenderer photo/video
        ├── location + heading + attitude + motion samples continuously buffered
        ├── choose [start, shutter, end] window and wait for post-roll
        ├── store.clip(from: window.start, to: window.end)
        ├── CaptureDraft(media, thumbnail, options, window, device, camera, simulation, notes)
        ▼
LibraryStore.save(draft:) ── off-main ──► CaptureLibrary.save(draft:)
        ▼
CaptureBuilder.build ─► ZIP + manifest + README + sidecars → tmp/<uuid>.zip
        ▼
move to Captures/<uuid>.zip · cache Thumbnails/<uuid>.jpg · persist library.json
```

- Photo window: shutter minus pre-roll (default 1.5 s) to shutter plus post-roll (default 0.35 s).
  The digital shutter date is the reference; the save waits until the end of the window.
- Video window: recording start minus pre-roll to recording end plus post-roll. The simulated path
  is capped at 30 s; hardware at 60 s. The 4 s harness fixture sets both rolls to zero.
- `CaptureSampleStore` keeps bounded, per-stream sample arrays and clips them to any requested
  window; `CaptureBuilder` applies the window and toggles once more before writing.
- `CaptureDraft` carries the media bytes and optional thumbnail; the core returns a `CaptureRecord`
  and a manifest rather than exposing UI types.
- On success the camera shows a toast and opens/hints the new capture; errors surface as alerts and
  do not crash the session.

## 5. Sensor pipeline

- `LocationTracker` is a `CLLocationManagerDelegate` that publishes location updates and heading
 updates when enabled. Location updates request when-in-use authorization; heading comes from
  CoreLocation. `DeviceInfoProvider` derives device marketing name/hardware identifier, system
  version and app version/build metadata.
- `MotionTracker` wraps CoreMotion (`CMMotionManager`, magnetometer, barometer/altimeter where
 available) and publishes a `SensorSnapshot` with user acceleration, gravity, rotation rate,
  magnetic field, attitude and pressure/relative altitude. It emits normalized `SensorSample`
  values through an `onSample` callback on a private serial queue using the selected sample rate;
  unavailable sensors simply produce no samples.
- The camera view model merges location, heading, attitude and motion readings into the sample
  store and the live HUD. Toggle changes stop/start the relevant trackers while the camera tab is
  active; video mode keeps the microphone path separate.
- `PermissionsCenter` reads/requests camera, microphone, location and add-only Photos authorization
  for the Settings permission rows. `PhotoLibraryExporter` performs add-only Photos insertion with
  `PHPhotoLibrary` and reports denied/missing-media/failure errors.

## 6. Capture format and library

`CaptureBuilder` is the format authority: it selects members, hashes bytes, writes sidecars and the
manifest, generates README, and returns both the archive stats and a compact `CaptureRecord`.
`ZipArchiveWriter` writes STORE/DEFLATE entries, a central directory and CRC-32 values;
`ZipArchiveReader` verifies central-directory/local headers, CRC-32 and sizes and guards extraction.
The file-level schema is documented in [DATA_FORMAT.md](DATA_FORMAT.md).

`CaptureLibrary` is the durable store:

- `Captures/` archives, `Thumbnails/` cached JPEGs, `Exports/` generated bundles, `library.json`
  ordered index, and a `tmp/` staging folder.
- Captures are built in `tmp/` and moved into place; index writes use Foundation atomic writes.
- The index is newest-first by `createdAt` (UUID breaks ties). A corrupt index is copied to a
  backup and the library recovers empty; records whose archive disappeared are reconciled on load.
- `exportAll` builds README + `export_manifest.json` + `catalog.csv` and embeds each capture ZIP
  with method 0 so the archive bytes stay identical; it reports omitted missing archives and marks
  `lastExportedAt` on included records.
- `rename` is index-and-future-export-only, intentionally leaving already-written archive content
  immutable. Delete removes archive, thumbnail and record; old export bundles are left untouched.

## 7. Viewer

- `CaptureDetailView` presents the capture title, media hero, Photos/ZIP/media sharing actions,
  and the Overview / Location / Heading / Motion / Files tabs.
- `CaptureDetailModel` loads a capture off-main via `CaptureBundleLoader`: the loader reads
  `manifest.json` with `ZipArchiveReader`, extracts into a private temp directory under
  `FieldCamView/<uuid>`, decodes the data JSON documents and exposes the media URL. CRC-32 and
  member sizes are verified by the reader; the viewer does not recompute the manifest SHA-256 list.
- Overview shows archive/media/data/window tiles, capture and device/camera details, recorder toggle
  state, simulation provenance, summary cards and the media SHA-256. Location uses MapKit
  (`MapPolyline`, start/end annotations), tiles and Charts altitude/speed. Heading uses a custom
  `CompassDialView`, roll/pitch/posture readouts and Swift Charts. Motion uses Charts for user
  acceleration and rotation; Files lists archive members with sizes and a raw text/JSON/CSV sheet.
- Media is played with AVKit `VideoPlayer` and images with `ZoomableImageView`. Save to Photos
  exports the extracted media through `PhotoLibraryExporter` and records `exportedToPhotosAt` in
  the library; share sheets use a `UIActivityViewController` wrapper.

## 8. Settings, Simulation Lab and design system

- `SettingsScreen` groups Data recording, Camera controls, Testing, Storage, Permissions, About &
  privacy. It shows live permission statuses, storage totals, app/device metadata and a reset.
- `SimulationLabView` is a view of the simulator without hardware: scenario selection, seed and
  base-coordinate controls, sample-rate and noise controls, a live simulated sensor feed computed
  with the same `SensorSimulator`, and generate-photo/generate-video actions that run through the
  same `CaptureDraft` and `LibraryStore.save` pipeline. Captures created there are labelled
  SIMULATED in the viewer and badges.
- `SimulationLabModel` publishes the live feed and generation state; `SimulationConfig` is shared
  with `AppSettings`.
- `Design/Theme.swift` and `Design/UIComponents.swift` define the dark color tokens, rounded type,
  cards, buttons, tags, stat tiles, glass buttons, share sheet, local thumbnails and flow layout.
- `RootView`/`AppEnvironment` present toasts over all tabs.

## 9. Simulator

`SensorSimulator` is pure Swift/Foundation. Given a `SimulationConfig` (scenario, seed, base
coordinate/altitude, rate, noise scale) and a time it deterministically emits location, heading,
orientation and motion/barometer samples. A seeded PRNG drives the scenario path and noise so runs
with the same configuration produce the same values. Scenarios:

- **walk** — ~2.4 m/s stroll around a 15 m loop with a 1.85 Hz gait and heading following the path.
- **drive** — ~25 m/s circuit with sustained lateral acceleration and a steady yaw rate.
- **still** — handheld stationary capture with breathing sway and gentle GPS wander.

The CLI harness and the in-app lab both use this core type; the lab adds a timer that samples it as
time advances, while the harness generates batches for deterministic windows and checks. The
simulator is not intended to reproduce real sensor physics; it is a labelled test feed.

## 10. Threading and failure handling

- UI state, view models and the library store are `@MainActor`; AVFoundation session work is on
  its serial queue; hashing/ZIP construction and detail loading use detached tasks or async work.
- Reader/writer failures carry typed `LocalizedError` cases; builder/library reject invalid media
  names, titles and unsafe ZIP paths instead of sanitizing them silently.
- The app degrades rather than crashing for a lack of camera hardware (settings/Simulator Mode
  guidance), missing permissions, unavailable sensors and an unreadable library index.
- The Swift 5 language mode with the checked-in settings does not enforce strict concurrency, so
  Sendable/actor annotations are warning-level rather than proven; a Simulator photo/navigation
  flow has runtime coverage, but physical-device runtime behavior is still unverified.

## 11. Xcode project generation

[`Tools/generate_xcodeproj.py`](../Tools/generate_xcodeproj.py) builds the classic
`project.pbxproj` and shared scheme from the files on disk. It compiles the 28 app files and 12 core
files into one app target, adds `Assets.xcassets` and `PrivacyInfo.xcprivacy` as resources, points
`INFOPLIST_FILE` at `FieldCam/Resources/Info.plist`, and sets iOS 17.0, Swift 5.0, iPhone family 1,
bundle id `com.fieldcam.app`, automatic signing and an intentionally empty development team. It also
emits the `FieldCamUITests` UI-testing bundle target with a target dependency on FieldCam, generated
Info.plist, `TEST_TARGET_NAME = FieldCam`, and a shared-scheme TestAction that includes the UI test
with parallel testing disabled. Rerun it after adding/removing Swift, resource or UI-test files;
the checked-in project is its output.

## 12. Verification boundaries

The core/harness/validator has been exercised on Windows. GitHub Actions on macOS repeats those
checks, compiles the app, and has an ad-hoc signed Simulator build executed on
an iPhone 16 Pro Simulator (iOS 18.5) by an XCUITest with the deterministic simulated sensor
channel and independent capture validation. The app has not been signed for a physical device or
exercised on iPhone hardware, and real camera/sensor/Photos/Files behavior remains unverified. See
[TESTING.md](TESTING.md) for exact evidence, the CI history of compile/project fixes, the
signed-simulator run and the physical-device runtime checklist.

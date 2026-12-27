# FieldCam architecture

This document describes the design of the native app and its shared Swift core. The browser preview
is a separate, non-native presentation of the same data and is intentionally not part of the app
runtime.

## 1. System shape

FieldCam is split into two app targets that compile the **same SwiftUI application code** against
different device backends:

```text
┌────────────────────────── Shared app source (SwiftUI) ───────────────────────────┐
│ AppEnvironment · SettingsStore · LibraryStore · RootView tabs                    │
│ CameraScreen · LibraryScreen · SettingsScreen · Capture detail/viewer             │
│ CameraViewModel · CaptureDraft pipeline · design system                          │
└─────────────────────────────┬───────────────────────────────┬──────────────────────┘
                              │ compile-time device API       │
              ┌───────────────▼───────────────┐  ┌────────────▼─────────────────────┐
              │ FieldCam/Devices/Real         │  │ FieldCam/Devices/Virtual        │
              │ AVCapture + CoreLocation +    │  │ VirtualCameraController +       │
              │ CoreMotion + CoreGraphics     │  │ VirtualLocationTracker +        │
              │ permissions/device info       │  │ VirtualMotionTracker +          │
              │                               │  │ VirtualPermissionsCenter +      │
              │                               │  │ SimulatedSceneRenderer          │
              └───────────────┬───────────────┘  └────────────┬─────────────────────┘
                              │ target selection            │
┌─────────────────────────────▼───────────────┐  ┌────────────▼─────────────────────┐
│ FieldCam.app (production)                   │  │ FieldCamVirtualDevice.app        │
│ shared app + Real + core minus simulator    │  │ shared app + Virtual + full core │
│ real device behavior only                   │  │ deterministic virtual device     │
└─────────────────────────────┬───────────────┘  └────────────┬─────────────────────┘
                              │                             │ UI test harness
                    FieldCamCore (Foundation only)   FieldCamUITests
                    Models · CaptureSampleStore ·     (runs against the virtual app)
                    CaptureBuilder · serialization ·
                    Zip writer/reader · Deflate/Inflate · SHA256/CRC32 ·
                    CaptureLibrary · SensorSimulator
```

`FieldCamCore` has no UIKit, AVFoundation, CoreLocation or CoreMotion dependency. That is why it
can be compiled and tested on Windows, and why the Xcode targets compile its source files directly
instead of resolving the Swift package. The package manifest (`FieldCamCore/Package.swift`)
remains the entry point for `swift test` and `fieldcam-simtest`.

**Production app target:** 56 Swift sources = 29 shared app + 8 real-device + 19 core (all core
sources except `SensorSimulator.swift`). It contains no virtual-device code, no simulation renderer,
no Simulation Lab and no simulation environment-variable handling.

**Virtual device target:** 59 Swift sources = 29 shared app + 10 virtual-device + 20 core. It is
the app used by `FieldCamUITests` and by scripted simulator runs. The virtual device is an
application target, not an operating-system camera/sensor virtualization layer; it supplies
virtual devices through the same controller/API surface the production target implements with
Apple frameworks.

A separate `FieldCamUITests` target contains one XCUITest source file. The shared `FieldCam`
scheme builds the production app, the virtual app and the UI test bundle; its test action runs the
UI test against `FieldCamVirtualDevice`. The shared `FieldCamVirtualDevice` scheme builds and
launches the virtual app directly and runs the same UI test.

## 2. App shell and state

- `FieldCamApp` creates one `AppEnvironment` and injects it, the `SettingsStore` and the
  `LibraryStore` as environment objects. `RootView` applies the persisted
  `AppSettings.appearance` (`AppAppearance.system`, `.light` or `.dark`, with System as the default)
  through `.preferredColorScheme`. The camera subtree is pinned to a dark color environment so its
  translucent, light-on-black HUD stays readable over the live preview. The amber tint is shared.
- `AppEnvironment` owns the selected root tab, the transient toast and the two long-lived stores.
- `RootView` is a three-tab `TabView`: Camera, Library, Settings. The Camera screen hides the tab
  bar and uses its own bottom controls with a thumbnail shortcut to the Library and a gear to
  Settings; the browser preview mirrors that layout.
- `SettingsStore` persists `AppSettings` as JSON in `UserDefaults` under `FieldCam.settings.v1`.
  It persists recorder toggles, sensor rate, pre/post-roll, flash/timer defaults, grid, HUD and
  haptics. **Video mode is deliberately not persisted**; it lives in `CameraViewModel.videoEnabled`
  and resets on each launch.
- There is no simulation switch in `AppSettings`. The chosen app target decides the device
  implementation at compile time; the production target never enables simulated sensors at
  runtime.
- `LibraryStore` owns the on-disk `CaptureLibrary` and publishes records and busy flags. Save and
  export-all work is done off the main actor with a fresh `CaptureLibrary` instance for the same
  root directory, then the published records are reloaded. On launch it also runs pending-capture
  recovery off-main, shows the result in the existing library warning banner, and makes a new save
  wait for that recovery before proceeding.

## 3. Device backends and camera stack

Both app targets compile the same shared types in `FieldCam/Capture/CameraTypes.swift` and expose
the same device-facing API to the rest of the app. Everything that talks to a camera, location
source, motion sensor, permission system or device metadata goes through:

- `CameraController` + `makePreviewView(...)`
- `LocationTracker` and `MotionTracker`
- `PermissionsCenter`
- `DeviceInfoProvider`
- `CaptureOrigin`, which describes whether the active target is `.device` or `.simulated`

The shared UI and `CameraViewModel` do not import or branch on a simulation mode. They ask the
backend for data and read provenance from `CaptureOrigin` when creating a capture.

### Real hardware backend (`FieldCam/Devices/Real`)

`CameraController` is an `AVCaptureSession` wrapper. A serial `sessionQueue` owns configuration,
start/stop, device input changes, lens switching, zoom and the recording state; UI-facing properties
are `@Published` and updated on the main queue.

- Inputs: back wide, back ultra-wide and back telephoto when present, front wide; an optional audio input for video.
- Outputs: `AVCapturePhotoOutput`, `AVCaptureMovieFileOutput`, and a low-rate
  `AVCaptureVideoDataOutput` tap for average scene luminance.
- Session preset: `.photo` in Photo mode; Video mode selects an explicit `AVCaptureDevice.Format` matching the requested resolution and frame rate, falling back to a session preset. The photo
  and movie connections use a dynamic `videoRotationAngle` (portrait 90°, landscapeLeft 180°,
  landscapeRight 0°). `DeviceOrientationController` uses CoreMotion gravity to select the
  interface orientation and requests `UIWindowScene.requestGeometryUpdate` while
  `FieldCamAppDelegate.supportedInterfaceOrientationsFor` narrows the allowed mask to that
  orientation. This ignores system Portrait Orientation Lock **only for the Camera tab**.
  `RootView` calls `setCameraTabActive(app.selectedTab == .camera)` on appearance, tab and
  scene-phase changes. Leaving Camera stops CoreMotion orientation updates, sets
  `interfaceOrientation = .portrait` and requests the portrait mask for Library, Settings and
  capture detail/viewer alike — they stay portrait even when system rotation lock is off.
  Recording locks the orientation (and stops updates) until cleanup. Camera still uses the
  normal responsive layout for both interface orientations (no whole-canvas transform), so
  labels remain upright in landscape. The readability backdrop gradients are sized from the
  available height instead of fixed 190/390 pt values; those fixed heights previously forced
  the overlay stack taller than the screen. Landscape further caps the top/bottom gradients at
  120/165 pt (28%/38% of viewport height), versus 190/390 pt at 32%/55% in portrait.
  `CameraPreviewView` uses the window-scene interface orientation for the preview-layer angle,
  matching the photo/movie capture connections.
- Video: no duration limit; `AVCaptureMovieFileOutput` records to a temporary `.mov` until Stop,
  interruption or storage pressure. The finished file is passed to the capture builder by URL and
  streamed into the ZIP; it is not read into memory. A low-storage check in the view model stops
  recording while room remains to finalize the archive.
- Hardware volume-button capture is availability-branched in `CameraScreen` and enabled only when capture can respond: iOS 18+ uses SwiftUI `onCameraCaptureEvent(isEnabled:action:)`, while iOS 17.2–17.x attaches `AVCaptureEventInteraction` to a real `UIView` in the hierarchy via `CaptureEventInteractionView`. Both forward `.ended` events to the same `shutterTapped()` path as the on-screen button (photo, start/stop video, cancel countdown), never adjust system volume, and are disabled while finalizing/starting. Photo flash uses `FlashSetting` (auto/on/off); video torch is enabled when flash is On.
- Photo-mode Night mode (`nightModeEnabled`) calls `AVCaptureDevice.setExposureModeCustom`: `nightExposurePlan` lengthens the current auto exposure (up to a 3 s target, capped by the active format's maxExposureDuration) while lowering ISO by the same factor—no lower than the format's minISO—to keep brightness and reduce noise. Auto exposure is restored after the photo finishes. Apple's own Night mode instead captures and fuses multiple frames over a user-visible 1–3 s handheld window (iOS 14+; longer modes require a tripod), and Apple's DTS says that computational pipeline is not exposed to third-party apps. This remains an original single long-exposure approximation. The mode line shows `NIGHT` while enabled; Video mode ignores the setting.
- The **FieldCam Controls** sheet (the top-bar `•••` button) is a 3-column grid of live controls: Flash, Timer, Night mode, Grid, Live HUD, Haptics, GPS, Heading, Sensors, Est. speed, Resolution and Frame rate, plus sensor sample rate. Photo/Video mode lives on the camera-screen slider instead. It replaces the old bottom toggle strip and the duplicated Data recording / Camera controls cards in Settings; Settings now keeps Appearance, Storage, Permissions, Bug reports and About.
- Photo/Video mode is a two-position PHOTO/VIDEO slider above the shutter (tap either half, drag, or use the accessibility adjustable action). It is back on the camera screen, not in FieldCam Controls; the old Video tile was removed and the slider is disabled while capture is locked.
- The capture button stays anchored at the charging port through orientation changes. Portrait keeps the bottom-centre shutter. Landscape hides the bottom-row copy and overlays the same `shutterButton` at the vertical centre of the charging-port edge: leading (x = 72 pt) for `landscapeLeft`, whose UIKit definition puts the home button on the left, and trailing (width − 72 pt) for `landscapeRight`. A full-screen GeometryReader ignores safe areas. Landscape collapses the bottom controls into one HStack rail: Library, zoom chips, a 190 pt Photo/Video slider, then Flip/snapshot. Those controls share one row instead of three stacked central rows, and the bottom row has no shutter copy, so no second shutter appears. The exposure control is capped at 360 pt in landscape (it used to fill the width and overlap the side shutter).
- While recording, the front/rear flip button becomes the **camera snapshot** button (icon changes to a camera). `captureSnapshotDuringRecording()` reuses the photo capture/finishing path with an independent `isCapturingSnapshot` flag and saves through the library without stopping the movie or unlocking recording orientation; the button reverts to Flip when recording ends.
- Photo EXIF carries the nearest GPS fix (when available) and an EXIF UserComment containing app version, camera position/lens, zoom, flash, resolution and Night mode state, plus aperture (FNumber), focal length, exposure time/shutter speed and ISO read from the captured JPEG's EXIF when present. This is Photo-mode-only metadata; ImageIO rewrites metadata without changing pixels.
- Tap-to-focus/expose and exposure bias lock/config the active device when supported. Lens
  switching and zoom are clamped to the active format and per-lens device-zoom caps (back wide
  and telephoto 5×, ultra-wide 2×, front 4×). Display zoom is the selected lens's magnification ×
  the device factor, so the 2.5× telephoto on an iPhone 12 Pro Max now reaches 12.5× (previously
  the 5× display cap limited it to 2× device / 5× display). Telephoto magnification comes from the
  virtual triple/dual camera's `virtualDeviceSwitchOverVideoZoomFactors`; separate physical
  devices are still selected for ultra-wide, wide and telephoto. When telephoto is active its
  dynamically computed maximum-zoom chip is appended to the zoom chips. A pinch held at the active
  lens’s zoom minimum/maximum for 0.2 s switches to the neighbouring available lens and carries
  the requested display zoom across. Lens switching remains locked while a recording is active.
- Microphone permission is requested when Video mode is enabled. If audio is denied, video still
  records without an audio track and `camera.hasAudio` reflects that.
- `CameraPreviewView` is a `UIViewRepresentable` wrapping an `AVCaptureVideoPreviewLayer`; taps
  map to device focus points and report the layer point for the focus reticle.
- `LocationTracker` uses `CLLocationManager`; `MotionTracker` uses CoreMotion; `PermissionsCenter`
  uses AVFoundation/CoreLocation/Photos authorization APIs; `DeviceInfoProvider` reads `UIDevice`
  and `Bundle` metadata.
- `CaptureOrigin` reports `source = .device` and no simulation metadata.

### Virtual device backend (`FieldCam/Devices/Virtual`)

The virtual target replaces every real device service behind the same API. It does not use
AVCaptureSession, CLLocationManager or CMMotionManager.

`VirtualCameraController` implements the shared `CameraController` contract (start/stop, preview,
photo capture, video recording, lens/zoom, torch, focus/exposure and state callbacks). It renders
the viewfinder with `VirtualCameraPreview` and produces media through `SimulatedSceneRenderer`:

- `image(size:...)` for live frames/previews,
- `photoJPEG(...)` and `thumbnailJPEG(...)`,
- `renderVideo(to:duration:fps:size:...)`, which renders frames and encodes H.264 through
  `AVAssetWriter`/`AVAssetWriterInputPixelBufferAdaptor` at 540×960, 20 fps (2.4 Mbit/s average
  target) and returns the MP4 file URL. Rendering happens after Stop, so virtual clips grow with
  duration but this target remains test-focused.

Photos use 1200×1600 JPEGs, thumbnails 360×480. The live virtual preview and the video loop share
the same renderer so a recording looks like the viewfinder. Virtual clips have no fixed cap. The Windows
harness and browser preview use the separate offline Python-generated demo media in `DemoMedia/`,
not this renderer.

`VirtualCameraController` models the physical test phone's camera hardware: rear ultra-wide,
wide and telephoto lenses with 0.5×, 1× and 2.5× magnifications, device-zoom caps of 2×, 5× and
5× (display-zoom caps 1×, 5× and 12.5×), and a front wide camera capped at 4×.

`VirtualLocationTracker` and `VirtualMotionTracker` publish deterministic samples from the core
`SensorSimulator` at the configured rate. `VirtualPermissionsCenter` reports every simulated
permission as granted. `VirtualDeviceInfoProvider` reports the simulated model as
**iPhone 12 Pro Max** while retaining virtual provenance (`FieldCam Virtual` app name and
`com.fieldcam.app.virtual` bundle id). The backend's `CaptureOrigin` reports `source = .simulated`
and stores the simulation configuration in the capture.

The virtual target's Debug configuration defines `VIRTUAL_DEVICE`. Its UI tests can therefore set the virtual-only `FIELDCAM_VDEV_ORIENTATION` launch environment value to `landscapeLeft` or `landscapeRight`; this calls the same interface-orientation request path as CoreMotion, because the Simulator has no physical rotation source. The production target is compiled without that condition and has no orientation override or simulation environment handling.

`VirtualDeviceConfiguration` is compiled only into the virtual target. It reads optional
`FIELDCAM_VDEV_SCENARIO` (`walk`/`drive`/`still`), `FIELDCAM_VDEV_SEED`, `FIELDCAM_VDEV_RATE`
(1–100 Hz), `FIELDCAM_VDEV_LAT`, `FIELDCAM_VDEV_LON` and `FIELDCAM_VDEV_NOISE`; defaults are
`walk`, seed `20261220`, 20 Hz and the field-test coordinates. The production target has no code
that reads these variables.

### Orchestration

`CameraViewModel` (`@MainActor`) is the coordinator. It owns the active target's `CameraController`,
location and motion trackers, a `CaptureSampleStore` with 180 s retention for live HUD/photo
telemetry, the disk-backed `CaptureTelemetryRecorder` for an active video, and the capture
pipeline. `CameraScreen` attaches it on appear, pauses it when the camera tab disappears or the app
goes to background, resumes on return, and forwards settings changes. Capture produces a
`CaptureDraft` that is handed to `LibraryStore.save(draft:)`.

## 4. Capture sequence

```text
user shutter / record pressed
        │
        ├── timer countdown (if configured)
        ├── resolve camera info, exposure, flash, zoom, enabled toggles
        ├── target-selected backend: AVCapture photo/video on hardware,
        │   SimulatedSceneRenderer photo/video on the virtual device
        ├── location + heading + attitude + motion samples continuously buffered
        ├── photo: in-memory clip; video: JSON-Lines logs on disk + temporary movie file
        ├── photo window: shutter−pre−roll through max(shutter+post−roll, actual photo-delivery time);
        │   if GPS is on/authorized but the window has no fix, wait up to 2 s for one and extend
        │   the window. The nearest fix is stored in ZIP sidecars and written to JPEG EXIF GPS.
        ├── choose [start, shutter, end] window and wait for post-roll
        ├── CaptureDraft(media/file, logs, thumbnail, options, window, device, camera, …)
        ▼
LibraryStore.save(draft:) ── off-main ──► CaptureLibrary.save(draft:)
        ▼
Pending/<uuid>/ staged links/copies + pending.json (durable write-ahead snapshot)
        ▼
CaptureBuilder.build ─► stream sidecars/media → ZIP (ZIP64 when needed) + manifest → tmp/<uuid>.zip
        ▼
move to Captures/<uuid>.zip · cache Thumbnails/<uuid>.jpg · persist library.json
        ▼
remove Pending/<uuid>/ only after both the archive and index are committed
```

If the process dies while packaging, the durable `Pending/` directory survives. A new
`CaptureLibrary` scans it during launch recovery: an incomplete capture is rebuilt from the staged
files; an already-committed capture only has its leftover staging directory cleared after the
archive opens, its manifest decodes with the matching capture ID, and every listed member exists.
A staged capture is written as `pending.json` after all source links/copies exist, so recovery
never trusts serialized paths and rebases them to the current pending directory.

- Photo window: shutter minus pre-roll (default 1.5 s) to shutter plus post-roll (default 0.35 s).
  The digital shutter date is the reference; the save waits until the end of the window.
- Video window: recording start minus pre-roll to recording end plus post-roll, with no fixed
  duration cap. The 4 s harness fixture sets both rolls to zero. The virtual target also has no
  fixed cap; it renders at stop.
- Video configuration matches the requested `VideoResolution` (720p/1080p/4K) and
  `VideoFrameRate` (24/30/60) to an explicit `AVCaptureDevice.Format` whose supported frame ranges
  include the requested rate (so 60 fps actually selects a 60 fps format, not a 30 fps preset).
  Unsupported combinations fall back to an available preset. In video mode `MotionTracker` is
  restarted at the active camera frame rate to keep motion sampling cadence aligned with frames.
  A low-rate `AVCaptureVideoDataOutput` tap supplies average scene luminance for the camera badge.
- `CaptureSampleStore` keeps bounded, per-stream sample arrays and clips them for photo windows and
  the live HUD. During video recording, a `CaptureTelemetryRecorder` appends samples to JSON-Lines
  logs on disk (seeded with the pre-roll) so the whole recording is available without unbounded
  memory. `CaptureBuilder` / `CaptureSidecarStreamer` apply the window and toggles while converting
  those logs into the normal sidecar formats.
- `CaptureDraft` can carry in-memory media (photos/small tests) or a media file URL plus telemetry
  logs (video). The core returns a `CaptureRecord` and a manifest rather than exposing UI types.
- Before building, `PendingCaptureStaging` hard-links the source media, telemetry files and depth
  data into a hidden sibling staging directory (copying only when linking is unavailable), writes
  the Codable draft envelope atomically, validates it, and only then renames it to `Pending/<uuid>/`.
  A hard link is cheap and keeps the original source intact until the caller's cleanup. If a
  pending snapshot already exists for that UUID, staging refuses to replace it. `CaptureLibrary.save`
  builds from the committed staged snapshot; a failed build leaves it for launch recovery.
  Telemetry files are created under the recorder's provisional UUID and then re-keyed to the capture UUID when staged; all five streams must exist. `loadDraft` also resolves pre-fix v1.4.0 snapshots whose files retained the recorder UUID, but only when all five suffixes carry the same valid UUID. A mixed or incomplete set is rejected and leaves `Pending/<uuid>/` intact for inspection or later recovery.
  `recoverPendingCaptures()` returns recovered/cleared/failed IDs.
- `CaptureBuilder.build` accepts an optional progress callback. It reports media SHA-256 reading
  and each streamed ZIP chunk; `CaptureLibrary.save` maps that to its 0–1 progress, `LibraryStore`
  publishes `saveProgress`, and the existing camera “PACKAGING ZIP…” overlay shows a bar/percent.
- `CaptureStorageBudget` covers the live video, LiDAR depth stream and thumbnail plus a telemetry expansion allowance and a 128 MiB finalization floor, with saturating arithmetic. `requiredFreeBytesIncludingStagingCopy` additionally reserves the worst-case staging copy used when hard links are unavailable, on top of the second payload copy written into the ZIP. `CameraViewModel` polls the video file size and the depth writer's written-byte count while recording, and uses the smaller capacity reported for the temp and capture-library volumes; telemetry accumulation is also saturating. This matters for LiDAR recordings because depth is stored uncompressed and can be several gigabytes for a six-minute clip.
- `CaptureLibrary` accepts an available-capacity provider for every save and for launch recovery. Before staging it checks the staging-copy-plus-ZIP budget. If even that fails it attempts only a hard-link pending snapshot to preserve the capture, then throws `insufficientStorage` without copying or writing a ZIP. After a normal staging, and after removing a stale partial `tmp/<uuid>.zip` during recovery, it checks the archive-copy budget again before hashing or streaming data. Shortfall leaves the durable `Pending/` snapshot untouched for a later retry and does not loop through expensive work; recovery failures show the concrete reason in the library warning. The simulator screenshot/UI-test script sets `FIELDCAM_DISABLE_CRASH_PROMPT=1`; in that automation-only mode the app silently acknowledges a pending report instead of covering the camera UI after a force-termination window. Tab change, backgrounding or interruption requests stop/finalization, but background finalization has not been runtime-verified.
- `DiagnosticJournal` (FieldCamCore) writes a single local event log under Application Support/`FieldCam/Diagnostics`, capped at **64 KiB** by dropping old bytes at a line boundary. A prior foreground session that did not clear its active marker (normally cleared when entering the background) is treated as an unexpected end and creates a pending report capped at 6,000 issue-body characters, with its app/device header preserved under the cap. The next launch offers **Report Bug** (opens a prefilled GitHub issue in Safari; the user reviews and submits it; the pending report is cleared only after the OS confirms Safari opened) or **Not Now**. This is a lifecycle heuristic, not a stack-trace crash reporter; nothing is sent automatically and no network code is added. Log events contain only lifecycle/state and byte-size metrics — no media, coordinates, sensor values, credentials or file contents. Clean launches reset the log and an acknowledged report is deleted, so the journal stays bounded. Tab change, backgrounding or interruption requests stop/finalization, but background finalization has not been runtime-verified.
- On success the camera shows a toast and opens/hints the new capture; errors surface as alerts and
  do not crash the session.

## 5. Sensor pipeline

The same sensor orchestration runs in both targets; only the device backend differs.

- Real target: `LocationTracker` is a `CLLocationManagerDelegate` that publishes location and
  heading updates. `MotionTracker` wraps CoreMotion (`CMMotionManager`, magnetometer,
  barometer/altimeter where available) and publishes a `SensorSnapshot` with user acceleration,
  gravity, rotation rate, magnetic field, attitude and pressure/relative altitude. It emits
  normalized `SensorSample` values through an `onSample` callback using the selected sample rate;
  unavailable sensors simply produce no samples. `DeviceInfoProvider` derives device marketing
  name/hardware identifier, system version and app version/build metadata.
- Virtual target: `VirtualLocationTracker` and `VirtualMotionTracker` produce the same sample
  types and callbacks from `SensorSimulator`, with no hardware access. `VirtualDeviceInfoProvider`
  supplies virtual device metadata.
- The camera view model merges location, heading, attitude and motion readings into the sample
  store and the live HUD. Toggle changes stop/start the relevant trackers while the camera tab is
  active; video mode keeps the microphone path separate.
- **Opt-in GPS-independent speed estimate:** `EstimatedVelocityTracker` wraps Core Motion's
  system pedometer (`CMPedometer` steps/distance fusion), not the 20 Hz accelerometer stream. It
  derives a coarse scalar walking/running speed from the change in pedometer distance over the
  callback interval (current pace or cumulative distance/time is the first-sample fallback).
  It never reads or changes `LocationSample.speed`. There are no per-axis components or direction;
  sample quality is explicitly `.coarse` and the HUD labels the source `PEDOMETER · COARSE`
  separately from `GPS speed`. Samples carry cumulative steps/distance and step frequency when
  the system provides them. Core Motion may stop calling back while stationary; after 3 s with
  no new sample the tracker reports stale. Unsupported devices, pedometer errors and simulated
  driving report unavailable. The virtual tracker supplies deterministic walk/zero-still samples.
  These samples live in their own `estimatedVelocitySamples` array and JSONL log, so the motion
  sample store, 20 Hz pipeline and GPS data are untouched. They become the optional
  `data/estimated_velocity.json`, `.csv` and `_summary.json` sidecars (and manifest summary) only
  when present.
- **Feasibility decision:** ARKit world tracking was investigated but not adopted: its ARSession
  owns the rear camera and cannot run alongside FieldCam's existing AVCaptureSession without
  replacing the photo/video lens/zoom pipeline, a major architectural change that the Simulator
  can't validate. Raw accelerometer double integration was also rejected because bias/noise
  accumulates as velocity drift without an absolute reference. Apple's pedometer fusion is the
  lower-risk alternative, covers walking/running only and is never described as general device
  velocity.
- `PermissionsCenter` reads/requests camera, microphone, location and add-only Photos
  authorization for the Settings permission rows. `PhotoLibraryExporter` performs add-only Photos
  insertion with `PHPhotoLibrary` and reports denied/missing-media/failure errors in both targets.

## 6. Capture format and library

`CaptureBuilder` is the format authority: it selects members, hashes bytes, writes sidecars, the
manifest and the `metadata.json` identity card (app name/id/version and ZIP id/name/times), generates
README, and returns both the archive stats and a compact `CaptureRecord`. Small captures use the
in-memory sidecar path; video can pass a media file URL and telemetry logs, in which case a
streaming sidecar pass writes the same final files with bounded memory.
`ZipArchiveWriter` writes STORE/DEFLATE entries, a central directory and CRC-32 values, with ZIP64
records when an entry or archive would exceed 4 GiB. It can add data or stream a file in chunks.
`ZipArchiveReader` parses classic and ZIP64 directories, verifies local headers, CRC-32 and sizes,
and streams stored entries (such as long videos) to disk while guarding extraction. The file-level
schema is documented in [DATA_FORMAT.md](DATA_FORMAT.md).

`CaptureLibrary` is the durable store:

- `Captures/` archives, `Thumbnails/` cached JPEGs, `Exports/` generated bundles, `Pending/` crash-
  safe staged captures, `library.json` ordered index, and a `tmp/` staging folder.
- Captures are built in `tmp/` and moved into place; index writes use Foundation atomic writes.
  The `Pending/<uuid>/` snapshot exists from before ZIP assembly until after archive + index commit.
  `pendingCaptureCount` and `recoverPendingCaptures()` are the launch-recovery surface; failure
  leaves the pending directory for a later retry instead of destroying the only copy.
- The index is newest-first by `createdAt` (UUID breaks ties). A corrupt index is copied to a
  backup and the library recovers empty; records whose archive disappeared are reconciled on load.
- `exportAll`/`exportSelection` build README + `export_manifest.json` + `catalog.csv` and stream
  only the requested capture ZIPs into the bundle with method 0 so the archive bytes stay identical
  (ZIP64 automatically for large bundles); they report omitted missing archives and mark
  `lastExportedAt` on included records. Library’s **Export Multiple as ZIP** enters selection mode
  (Select All / Deselect All) and calls `exportSelection`; no Export-all UI button remains.
- Optional export passwords set the ZIP general-purpose encryption bit and write the traditional
  PKWARE ZipCrypto 12-byte header and keystream (`ZipCrypto` in `ZipWriter`). This is legacy,
  standards-compatible encryption, not modern strong encryption; capture archives and ordinary
  exports remain unencrypted. `ZipArchiveReader` intentionally rejects encrypted entries.
- `rename` is index-and-future-export-only, intentionally leaving already-written archive content
  immutable. Delete removes archive, thumbnail and record; old export bundles are left untouched.
- `CaptureCache` audits disposable temp data without touching captures, completed exports, thumbnails or the fallback library: allow-listed app temp prefixes (`FieldCamView`, `FieldCam-Recording-`, `FieldCam-depth-`, `FieldCam-telemetry-`, `FieldCam-build-`, `FieldCam-Rendered-`, `FieldCam-VirtualVideo-`, lowercase analysis/velocity workspaces), `tmp/` partial ZIPs, hidden `.partial` exports, hidden two-UUID `.analysis.zip` / `.velocity.zip` siblings left in `Captures/` by an interrupted analysis replace, and orphaned hidden `.staging-*` directories under `Pending/`. Visible `Pending/<uuid>` snapshots are reported separately as recovery data and are kept unless the Settings destructive opt-in explicitly discards them. Clear Cache is disabled while a camera capture/finalization, save, export, viewer load/analysis/export, or launch recovery is active; all deletions take the same library mutation lock. Viewer extraction (`tmp/FieldCamView/<id>`) is removed when leaving capture detail unless a viewer job still needs it, so it cannot grow without bound. The Storage card shows `TEMP FILES`, optional `Recovery data`, and a confirmation explaining exactly what is safe versus destructive.

## 7. Viewer

- `CaptureDetailView` presents the capture title, media hero, Photos/ZIP/media sharing actions,
  and the Overview / Location / Heading / Motion / Files tabs.
- `CaptureDetailModel` loads a capture off-main via `CaptureBundleLoader`: the loader reads
  `manifest.json` with `ZipArchiveReader`, extracts into a private temp directory under
  `FieldCamView/<uuid>`, decodes small data JSON documents and exposes the media URL. Stored media
  entries are copied in chunks by the reader; CRC-32 and member sizes are verified. Sidecars above
  50,000 samples or 64 MiB are left on disk and their tabs show manifest summaries plus a notice.
  The viewer does not recompute the manifest SHA-256 list.
- Overview shows archive/media/data/window tiles, capture and device/camera details, recorder toggle
  state, simulation provenance when present, summary cards and the media SHA-256. Location uses
  MapKit (`MapPolyline`, start/end annotations), tiles and Charts altitude/speed. A photo instead
  uses one annotation at the GPS fix nearest its shutter and no track. Heading uses a custom
  `CompassDialView` (cardinal letters sit outside the dial ring), roll/pitch/posture readouts and
  a Roll & pitch chart; bearing has no graph. Motion uses Charts for user acceleration and rotation;
  Files lists archive members with sizes and a raw text/JSON/CSV sheet.
- Media is played with AVKit `VideoPlayer` and images with `ZoomableImageView`. A shared
  `PlaybackClock` owns the video player, observes its frame-rate cadence and publishes the current
  time. `PlaybackSnapshot` binary-searches the nearest location/heading/orientation/sensor sample
  to the frame so the playback readout card and compass/attitude readouts follow the video. The
  card also embeds a GPS map with a current-frame marker and a 64-band FFT audio spectrum.
  `AudioSpectrumAnalyzer` decodes the movie's audio to mono Float32 LPCM at 44,100 Hz, runs a
  4096-point Hann-windowed vDSP FFT at 30 frames per second, groups bins into 64 logarithmically
  spaced bands from 31.25 Hz to 16 kHz, and normalises each frame. It streams through a sliding
  window so long movies do not require a huge sample buffer. This analysis is derived on demand,
  not stored in the capture archive. The in-app spectrum bars are 96 pt tall. The rendered
  overlay's optional bottom spectrum strip is 60×u tall (u = frame width / 1080; double the
  previous 30×u height).
- "Share with Data Overlay" opens a field picker and uses `RenderedMediaExporter` to burn
  text-sized dark translucent chips behind each reading into a new JPEG or H.264/AAC MP4. A
  standalone `FieldCamLogo` asset (copied from the app icon) is drawn in a small badge at the
  top-left corner of the rendered media. The bottom `FIELDCAM · DATA OVERLAY` header chip is text
  only. There is no full-width panel: the frame between and around the chips remains transparent. Photos
  additionally offer photo-only camera fields: Camera & lens and Zoom (from `manifest.camera`),
  plus Aperture, Focal length (35 mm equivalent preferred when EXIF provides one), Shutter speed
  and ISO (read from the original JPEG's EXIF via ImageIO; missing values render as an em dash).
  Those fields are filtered out of the picker and renderer for video; audio spectrum remains
  video-only. Photo output is encoded with `CGImageDestination`, carrying over the source JPEG's
  EXIF, GPS, TIFF and other metadata rather than dropping it with `UIImage.jpegData`; orientation
  metadata is reset to up and the stored pixel dimensions are updated to the rendered canvas.
  Video
  frames come from an
  `AVAssetReaderVideoCompositionOutput` (preferred transform normalised to the rendered size),
  are composited with UIKit drawing, and are appended through an
  `AVAssetWriterInputPixelBufferAdaptor`; the source audio is passed through. Video and audio are
  appended in one interleaved loop as each writer input becomes ready (AVAssetWriter applies
  backpressure until it can interleave inputs; all-video-then-all-audio stalls around 5%). Rendered files are
  temporary share copies and original archives are never modified. While a render is active the
  sheet disables interactive/button dismissal and holds `UIApplication.isIdleTimerDisabled` (restoring
  the previous value on finish/disappear), because auto-lock would suspend the CPU-bound export.
  An explicit Cancel Rendering button cancels the background task, removes partial output and returns
  to the picker. Waiting for the writer inputs to become ready is bounded and reports a clear
  failure instead of hanging forever. A successful render appears inline in the result card as a
  photo or AVKit `VideoPlayer` preview of the temporary output, with a quick Save to Photos button
  (the same add-only `PhotoLibraryExporter`). Save to Photos on the original capture records
  `exportedToPhotosAt` in the library; other share sheets use a `UIActivityViewController` wrapper.

### Post-capture altitude analysis (phase 1 of #29)

- `CaptureDetailView` adds an **Analysis** tab for videos, and for captures that have both GPS and sensor data.
  `CaptureDetailModel.analyzeAltitude()` runs `AltitudeFusion` off-main from the loaded samples. It
  fits a GPS-anchored offset (weighted by vertical-accuracy variance) to the barometer's
  relative-altitude series and emits a derived series at the barometer timestamps. No original
  sample is mutated and nothing leaves the device.
- `CaptureAnalysisArchive.installReconstructedAltitude` rewrites the capture into a sibling temp
  ZIP, copying every original member by streaming from disk, replacing `manifest.json` with an
  updated file list (three new hashes and roles), and adding the derived JSON, CSV and
  `spatial_analysis_summary.json`. Before replacing anything it recomputes each original member's
  SHA-256 and byte size against `manifest.files` and aborts on mismatch. It then atomically
  replaces the archive. The original payload hashes, capture summary, sample counts, metadata and
  media remain unchanged; a repeat run replaces only the derived members.
  `LibraryStore.syncArchiveByteSize` persists the new `zipByteSize` in `library.json` after the
  rewrite.
- `CaptureBundleLoader` decodes `data/reconstructed_altitude.json` into `LoadedCapture`, and the
  Analysis tab shows start/recompute, progress, fused-vs-original-GPS chart, confidence/quality,
  warnings and links to the raw derived files. The source data is the loaded 50,000-sample/64 MiB
  window; larger captures currently show a not-available message rather than streaming analysis.
  LiDAR depth recording and spatial/velocity reconstruction (including its non-LiDAR GPS-scaled fallback) are the separate phases below.

### LiDAR depth capture (phase 2 of #29)

- `AppSettings.recordLiDARDepth` is opt-in (default false). In `CameraController`, depth becomes
  eligible only for back-wide video: it selects `AVCaptureDevice.default(.builtInLiDARDepthCamera,
  for: .video, position: .back)`, asks `bestFormat(requireDepth:)` for a format with
  `supportedDepthDataFormats`, sets `activeDepthDataFormat` (Float16 preferred), and adds one
  `AVCaptureDepthDataOutput` after the input is configured. If no LiDAR device, format or output is
  available it falls back to the normal camera and publishes `depthRecordingAvailable = false`.
  Depth output is removed when disabled; normal Photo/other-lens capture is unchanged. The published
  state reaches `CameraViewModel.lidarDepthAvailable` and the **LiDAR depth** tile (Off / Video only
  / On / Unavailable).
- A `AVCaptureDepthDataOutputDelegate` on `depthDataQueue` converts Float16 depth maps to UInt16
  millimetres and appends one frame at a time through `DepthFrameWriter` (no frame pixel accumulation
  in memory). The movie delegate arms it only after recording starts and finishes the writer when
  recording ends; an optional `DepthRecordingInput` travels through `VideoCaptureOutput` into
  `CaptureDraft`. `CaptureBuilder` adds `data/depth/index.json` and `data/depth/depth_frames.bin`
  with roles `depth-index` and `depth-frames`. The temp depth directory is deleted after archival.
- On the first depth frame, `depthIntrinsics(from:)` copies the focal lengths and principal point
  from `AVCameraCalibrationData.intrinsicMatrix` (plus its reference dimensions) into the index.
  Older indexes may have null intrinsics. Real LiDAR hardware has still not been available in CI;
  the simulator must report Unavailable rather than synthesize depth. This path needs a physical
  LiDAR-capable back-wide video test.

### Spatial motion reconstruction (phase 3 of #29)

- `CaptureDetailView` keeps the Analysis tab for every video (even without GPS or motion samples).
  It stacks the altitude panel and `SpatialAnalysisTabView`. The latter shows start/recompute,
  progress, reconstructed-speed-vs-original-GPS-speed chart, distance travelled, mean speed,
  conservative low confidence, quality, an image-plane direction caveat, method mix, warnings and raw derived-file
  names. A photo shows only altitude analysis. `CaptureDetailModel.analyzeSpatial()` prevents
  concurrent analyses, relays progress, runs work off-main, installs the result and reloads the
  archive so the library byte size can be synced.
- `SpatialMotionExtractor` opens the video with `AVURLAsset` and reads at most **120** frames via
  `AVAssetImageGenerator` at a 480 px maximum edge with the preferred upright transform. Long
  recordings widen the frame interval rather than growing memory/time without bound. For each
  adjacent pair, `VNTranslationalImageRegistrationRequest`/`VNImageTranslationAlignmentObservation`
  gives the alignment translation; `window.shutter` plus the asset's actual frame time maps the
  interval onto the same host clock as depth and sensor samples. It attaches the mean valid
  `meanDepthMeters` of depth-index frames in the interval (or the nearest within 0.25 s), a focal
  length from the depth index intrinsics rescaled by the image's longest edge (else a labelled 65°
  FOV approximation), and gyroscope-rate integral/acceleration RMS. Interval ranges are found by
  binary search over the chronological sidecars rather than rescanning up to 50,000 samples per
  pair. Without depth, mean valid GPS speed times the interval becomes the coarse fallback
  distance; this is speed × time, not a visual displacement estimate. There is no invented
  IMU-only distance and no synthetic depth. Orientation headings and GPS course are not converted
  into a world direction.
- `ReconstructedVelocityAnalyzer` (in `FieldCamCore/.../ReconstructedVelocity.swift`) is independent
  of AVFoundation/Vision. It computes `speed = hypot(tx,ty) / focal × depth / seconds` for
  `lidar_depth_assisted_flow` intervals and retains only `imageTranslationDirectionDegrees` — the
  2D alignment-translation bearing (0° image-up, 90° image-right), never a compass/world heading.
  It accumulates approximate distance and applies strict confidence caps/penalties. All current
  intervals are `low`: depth-scaled intervals are capped at 0.45 and GPS/pedometer fallbacks at
  0.20. Warnings say that confidence is only an input-condition heuristic, not a measure of the
  unquantified geometric error from scalar mean depth, scene parallax or uncompensated rotation;
  depth pairing uses host receipt timestamps and remains unvalidated. The summary is experimental
  and `CaptureCSV` adds the matching CSV.
- `CaptureAnalysisArchive.installReconstructedVelocity` validates the manifest/capture id, verifies
  every non-derived extracted member against its manifest SHA-256/size, writes a sibling temp ZIP
  with updated manifest hash/roles (`reconstructed-velocity-json`, `reconstructed-velocity-csv`),
  then atomically replaces the original and verifies the result. Both installers merge the shared
  `spatial_analysis_summary.json` by `kind` (a rerun replaces its own entry and preserves the
  other). Original video, depth, GPS, orientation and motion bytes remain unchanged. The loader
  decodes both `depthRecording` and `reconstructedVelocity`; the Files tab labels the new roles.
- Limits: this is a sparse translational-flow prototype, not full 6-DOF visual-inertial odometry
  and not a calibrated speedometer. It does not solve rotation, integrate IMU acceleration or
  densify depth, and real-device LiDAR accuracy has not yet been validated. The 25 earlier core
  tests were CI-verified; the 4 new phase-2/3 tests and the whole new app compile still need the
  next macOS runner, and the simulator has no LiDAR feed so it exercises only compilation/fallback
  paths, not real depth-scaled accuracy.

## 8. Settings and design system

- `SettingsScreen` groups Appearance, Storage, Permissions, Bug reports, and About & privacy;
  camera controls live in the Camera-screen FieldCam Controls menu instead of duplicating here. Appearance is a System / Light / Dark chip selector backed by
  `AppSettings.appearance`; it also shows live permission statuses, storage totals, app/device
  metadata and a reset. Bug reports links to the repository's new-issue form with app version,
  device model, iOS version and a short template prefilled through URL query items; it never
  posts automatically and opens in Safari. There is no Simulation Lab: simulated data comes only from a separately
  built virtual-device app target.
- `Design/Theme.swift` and `Design/UIComponents.swift` define the adaptive color tokens
  (`UIColor` dynamic providers with light/dark pairs), rounded type, cards, buttons, tags, stat
  tiles, glass buttons, share sheet, local thumbnails and flow layout. `Theme.onAccent` keeps labels
  readable on solid accent fills in both palettes. The media viewer remains intentionally black.
- `RootView`/`AppEnvironment` present toasts over all tabs.

## 9. Simulator and virtual device

`SensorSimulator` is pure Swift/Foundation. Given a `SimulationConfig` (scenario, seed, base
coordinate/altitude, rate, noise scale) and a time it deterministically emits location, heading,
orientation and motion/barometer samples. A seeded PRNG drives the scenario path and noise so runs
with the same configuration produce the same values. Scenarios:

- **walk** — ~2.4 m/s stroll around a 15 m loop with a 1.85 Hz gait and heading following the path.
- **drive** — ~25 m/s circuit with sustained lateral acceleration and a steady yaw rate.
- **still** — handheld stationary capture with breathing sway and gentle GPS wander.

The core package and the virtual app target include `SensorSimulator.swift`. The production
`FieldCam` target **excludes** it, and the production UI has no scenario/seed controls, no
Simulation Lab and no runtime switch. The virtual device wraps the simulator in the same
`LocationTracker`/`MotionTracker` types the production target implements with CoreLocation/CoreMotion
and timestamps samples from the device boot time. The CLI harness uses the same core type to
generate deterministic fixture windows. The simulator is not intended to reproduce real sensor
physics; it is a labelled deterministic test feed.

## 10. Threading and failure handling

- UI state, view models and the library store are `@MainActor`; AVFoundation session work is on
  its serial queue; hashing, streaming ZIP construction and detail loading use detached tasks or
  async work. A video's media and telemetry temp files are removed after the library archive is
  saved; if packaging fails, the full Pending snapshot remains for recovery.
- Reader/writer failures carry typed `LocalizedError` cases; builder/library reject invalid media
  names, titles and unsafe ZIP paths instead of sanitizing them silently.
- The app degrades rather than crashing for a lack of camera hardware, missing permissions,
  unavailable sensors and an unreadable library index. The virtual target reports all permissions
  granted and always supplies a simulated camera.
- The Swift 5 language mode with the checked-in settings does not enforce strict concurrency, so
  Sendable/actor annotations are warning-level rather than proven; a virtual-device
  photo/navigation flow has runtime coverage, but physical-device runtime behavior is still
  unverified.

## 11. Xcode project generation

[`Tools/generate_xcodeproj.py`](../Tools/generate_xcodeproj.py) builds the classic
`project.pbxproj` and shared `FieldCam` / `FieldCamVirtualDevice` schemes from the files on disk.

- Production `FieldCam` target: 29 shared app files + 8 real-device files + 19 core files (core
  without `SensorSimulator.swift`), Info.plist `FieldCam/Resources/Info.plist`, bundle id
  `com.fieldcam.app`, display name FieldCam.
- Virtual `FieldCamVirtualDevice` target: the same 29 shared app files + 10 virtual-device files +
  all 20 core files, Info.plist `FieldCam/Resources/Info-Virtual.plist`, bundle id
  `com.fieldcam.app.virtual`, display name FieldCam Virtual.
- Both targets compile iOS 17.0, Swift 5.0, iPhone family 1, automatic signing with an intentionally
  empty development team. Both compile `Assets.xcassets` and `PrivacyInfo.xcprivacy` as resources.
- A `FieldCamUITests` UI-test bundle target has a target dependency on `FieldCamVirtualDevice` and
  `TEST_TARGET_NAME = FieldCamVirtualDevice`. The shared `FieldCam` scheme builds the production
  app, the virtual app and the UI test bundle; its TestAction includes the UI test with parallel
  testing disabled and macro-expands the virtual app. The shared `FieldCamVirtualDevice` scheme
  builds and launches the virtual app directly and runs the same UI test.

Rerun the generator after adding/removing Swift, resource or UI-test files; the checked-in project
is its output. [`Tools/check_xcode_project.py`](../Tools/check_xcode_project.py) parses the project
with `pbxproj` and verifies target membership, the production/virtual source partition, absence of
virtual code and `SensorSimulator` from production, both plists, both shared schemes and the
UI-test target dependency. It reports 66/66 checks.

## 12. Verification boundaries

The core/harness/validator has been exercised on Windows. GitHub Actions on macOS repeats those
checks, compiles both app targets, and runs a signed Simulator build of the virtual app through an
XCUITest with the deterministic virtual sensor device and independent capture validation. The
production target is compiled and linked by the same build, and its source set is checked to
contain no virtual-device or simulator-engine code, but the production app's real hardware paths
have not been executed on an iPhone. See [TESTING.md](TESTING.md) for exact evidence, the CI
history of compile/project fixes, the signed-simulator run and the physical-device runtime
checklist.

The view model sets `UIApplication.shared.isIdleTimerDisabled = true` while the camera screen is
active and a recording is starting, recording or finalizing, restoring it on pause or cleanup.
The movable live HUD is a separate overlay clamped between the top bar and bottom camera controls;
its normalized top-left position is stored in `AppSettings`.

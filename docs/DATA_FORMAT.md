# FieldCam data format

This document describes schema version 1 as produced by the Swift implementation in
[`FieldCamCore`](../FieldCamCore) and validated by
[`Tools/validate_artifacts.py`](../Tools/validate_artifacts.py). The files in
[`artifacts/sample-captures/`](../artifacts/sample-captures/) are concrete examples.

## Conventions

- **Timestamps** are UTC ISO-8601 with milliseconds in JSON, CSV and the manifest:
  `yyyy-MM-dd'T'HH:mm:ss.SSS'Z'` (for example `2026-12-20T09:00:05.350Z`).
  CSV files also include `timestamp_unix`, seconds since the Unix epoch.
- **Text encodings**: UTF-8. CSV has one header row and POSIX decimal points, no thousands
  separators. Missing optional numeric values are empty fields; JSON uses `null` or omits optional keys.
- **Units** are encoded in field names and repeated in the JSON `units` objects: degrees, meters,
  m/s, g (`1 g = 9.80665 m/s²`), rad/s, microtesla (µT), hectopascals (hPa).
- **Angles** for course/headings are degrees clockwise from true north; yaw is normalized to
  `0..<360`. Roll and pitch are signed attitude angles in degrees.
- **Integrity**: SHA-256 is lowercase hex. ZIP entries use CRC-32 and stored (method 0) or deflate
  (method 8) compression. Capture archives are never encrypted. Optional password-protected export
  ZIPs use traditional PKWARE ZipCrypto (legacy, weak) with the ZIP encrypted flag. Captures use
  classic ZIP records normally and ZIP64 records when an entry or the archive would exceed 4 GiB.
- **Naming**: archive and thumbnail filenames derive from the lowercase/uppercase UUID string as
  produced by Foundation (`<UUID>.zip`, `<UUID>.jpg`).

## 1. Capture archive

A capture is one ZIP whose members are assembled by `CaptureBuilder.build(draft:zipURL:exportedAt:)`.
Member order is not semantically significant, but the writer emits: README, manifest, metadata,
media, thumbnail, location data, orientation data, then sensor data.

| Member | Required | Content type | Role / notes |
|---|---|---|---|
| `README.txt` | yes | `text/plain` | Human-readable summary. Not listed in `manifest.files`; no hash is stored for it. |
| `manifest.json` | yes | `application/json` | Machine-readable schema below. Not listed in its own `files` array. |
| `metadata.json` | yes | `application/json` | App identity + ZIP identity card (schema below). Listed in `manifest.files` with the `metadata` role and covered by its SHA-256. |
| `media/photo.jpg` | photo | `image/jpeg` | Primary photo. Stored, not deflated. |
| `media/video.mp4` | video | `video/mp4` | Primary video. Stored, not deflated. |
| `thumbnail.jpg` | optional | `image/jpeg` | Thumbnail preview, also present in the library `Thumbnails/` folder. Stored. |
| `data/location.json` | optional | `application/json` | GPS samples; present only when location was enabled and at least one fix falls in the window. |
| `data/location.csv` | optional | `text/csv` | GPS samples as a table. |
| `data/location.geojson` | optional | `application/geo+json` | Track LineString plus per-fix Point features. |
| `data/orientation.json` | optional | `application/json` | Heading + attitude samples; present when orientation was enabled and either stream is non-empty. |
| `data/orientation.csv` | optional | `text/csv` | Attitude/heading samples. May be header-only if only heading samples exist. |
| `data/heading.csv` | optional | `text/csv` | CoreLocation-style headings; emitted when heading samples exist. |
| `data/sensors.json` | optional | `application/json` | Motion, attitude, magnetic field, pressure and relative altitude samples. |
| `data/sensors.csv` | optional | `text/csv` | Unified sensor time series. |
| `data/sensors_summary.json` | optional | `application/json` | Per-channel summary statistics for the sensor stream. |
| `data/estimated_velocity.json` | optional | `application/json` | GPS-independent coarse walking/running speed estimates; separate from GPS speed. |
| `data/estimated_velocity.csv` | optional | `text/csv` | Estimated speed plus source, quality, step/distance context. |
| `data/estimated_velocity_summary.json` | optional | `application/json` | Summary of that independent speed dataset. |
| `data/depth/index.json` | optional | `application/json` | LiDAR depth frame index: dimensions, timestamps, byte offsets, per-frame depth statistics and quality metadata. |
| `data/depth/depth_frames.bin` | optional | `application/octet-stream` | Raw depth frames as tightly packed little-endian UInt16 millimetres (zero = invalid), row-major. |
| `data/reconstructed_altitude.json` | optional | `application/json` | Derived GPS-anchored barometric altitude reconstruction; added only after the user runs Analysis. |
| `data/reconstructed_altitude.csv` | optional | `text/csv` | Reconstructed altitude table (fused value, GPS reference, barometer relative altitude, confidence). |
| `data/reconstructed_velocity.json` | optional | `application/json` | Derived sparse motion reconstruction: per-interval speed, direction, distance, confidence, quality and method. |
| `data/reconstructed_velocity.csv` | optional | `text/csv` | Reconstructed motion time series (method, scale source, direction and confidence). |
| `data/spatial_analysis_summary.json` | optional | `application/json` | Shared index/provenance; contains one entry per completed derived analysis (altitude and/or motion). |

Notes:

- A media filename is restricted to a single plain path component. The writer rejects empty
  names, `.`/`..`, `/`, `\` and NUL; it does not silently strip directories. The media name is
  supplied by the capture pipeline (`photo.jpg` or `video.mp4` in normal app use).
- The main media and thumbnail are written with ZIP method 0 (stored) to avoid paying CPU
  compression again for already-compressed JPEG/H.264 data. Text/JSON/CSV members use
  `automatic` compression: deflate when it makes the member smaller, otherwise store.
- Photos and the CLI harness use the in-memory builder path. App video passes the temporary movie
  file URL and on-disk JSON-Lines sensor logs to `CaptureBuilder`; a streaming sidecar pass writes
  the same archive members while keeping memory bounded. The temporary movie and logs are removed
  after the ZIP has been stored; the archive is the durable capture. Long videos have no fixed
  duration limit, but finalization requires free space for the archive in addition to the raw movie.
- Capture builder applies the toggles and window again defensively. Disabled recorders, and samples
  outside `window.start ... window.end` (with a 1 ms inclusive tolerance), are dropped before
  hashing or writing.
- `README.txt` is generated from the final manifest and sample counts, so its recorded-data/options
  summary reflects what was actually gated into the archive.
- `metadata.json` is always emitted. It records the app name, bundle identifier, version/build and
  the ZIP identity (`id`, `fileName`, capture time and build/export time). `manifest.json` remains the
  complete technical manifest and also records the app identity inside `device`.
- Post-capture altitude analysis (phase 1 of #29) is optional and only starts from the capture
  detail screen. It atomically rewrites the ZIP, copying every existing payload member byte-for-byte
  and adding/replacing its derived members. The shared `spatial_analysis_summary.json` is merged by
  analysis kind, so running altitude never erases a motion entry (and vice versa). `manifest.files` is updated with their
  SHA-256/byte sizes and roles (`reconstructed-altitude-json`, `reconstructed-altitude-csv`,
  `spatial-analysis-summary`). Every original member is rechecked against its manifest SHA-256 and
  byte size before the archive is replaced; a mismatch aborts the rewrite. The original payload
  hashes, `summary`, sample counts, `metadata.json` and media are not changed. Repeating analysis
  replaces only those derived members.
- ZIP entries use the capture `createdAt` as their modification time. Byte-for-byte determinism of
  the archive is not promised (UUIDs/timestamps differ), but sensor values are deterministic for a
  given simulator scenario, seed, rate, noise scale and sample window.

### `manifest.json`

Top-level fields (schema version 1):

| Field | Type | Description |
|---|---|---|
| `schemaVersion` | integer | `1`. |
| `generator` | string | `FieldCam 1.0` for this repository. |
| `id` | UUID string | Capture identifier; matches the ZIP filename. |
| `title` | string | Archive title at build time. Renaming in the library does not rewrite this value. |
| `createdAt` | timestamp | Capture creation/build time. Not necessarily the shutter instant; use `window.shutter` for exposure timing. |
| `kind` | `photo` or `video` | Media kind. |
| `source` | `device` or `simulated` | Whether media/sensors came from hardware or the simulator. |
| `options` | object | Recorder toggles and parameters; see below. |
| `window` | object | `{ start, shutter, end }` UTC timestamps. For a photo, `shutter` is the exposure instant and the window extends by pre-roll before it and post-roll after it; for a video, `shutter` is the recording start and `end` is the recording end. The simulator harness uses 0 roll for its 4 s drive clip, so start = shutter there. |
| `device` | object | `{ model, systemName, systemVersion, appName, appId, appVersion, appBuild, localeIdentifier, timeZoneIdentifier }`. `appName`/`appId` identify the app (production `FieldCam` / `com.fieldcam.app`, virtual `FieldCam Virtual` / `com.fieldcam.app.virtual`); older manifests that lack them decode with the production defaults. |
| `camera` | object or null | `{ position, lens, zoomFactor, flashMode, hasAudio?, resolution? }`. `position` is `back`/`front`; `lens` is `wide`, `ultraWide`, `telephoto`, or `simulated`. |
| `simulation` | object, simulated only | See below. |
| `notes` | string, optional | Free-form note from the capture pipeline. |
| `media` | object | `{ path, contentType, byteSize, sha256, durationSeconds?, pixelWidth?, pixelHeight? }`. |
| `thumbnail` | object or null | `{ path, role, contentType, byteSize, sha256, recordCount? }` for the thumbnail. |
| `files` | array | One entry per archive member **except** `README.txt` and `manifest.json`. Each entry is `{ path, role, contentType, byteSize, sha256, recordCount? }`. This includes `metadata.json` (role `metadata`), media, thumbnail and all data files; `media`/`thumbnail` are also duplicated at top level. |
| `summary` | object | Optional `location`, `orientation`, `sensors` summaries; see below. |

`options`:

| Field | Type | Default | Description |
|---|---|---|---|
| `recordLocation` | bool | `true` | Include GPS samples. |
| `recordOrientation` | bool | `true` | Include heading and attitude samples. |
| `recordSensors` | bool | `true` | Include motion/barometer samples. |
| `videoEnabled` | bool | `false` | True only for video captures; photo is the default mode. |
| `sensorSampleRateHz` | number | `20` | Requested motion sample rate (10/20/50 in the UI). |
| `preRollSeconds` | number | `1.5` | Samples before the shutter/record start included in the window. |
| `postRollSeconds` | number | `0.35` | Samples after the trigger/record end included in the window. |

`simulation`:

```json
{
  "scenario": "walk",
  "seed": 20261220,
  "sampleRateHz": 20,
  "noiseScale": 1,
  "baseLatitude": 10.7769,
  "baseLongitude": 106.7009,
  "baseAltitudeMeters": 12,
  "generatorVersion": "1.0"
}
```

`summary` (decoded into `CaptureDataSummary`):

- `location`: `{ sampleCount, distanceMeters, start: LocationSample, end: LocationSample, minLatitude, maxLatitude, minLongitude, maxLongitude, maxSpeedMetersPerSecond, meanSpeedMetersPerSecond }`.
- `orientation`: `{ orientationSampleCount, headingSampleCount, startHeadingDegrees?, endHeadingDegrees?, minHeadingDegrees?, maxHeadingDegrees?, headingTravelDegrees, rollMeanDegrees, pitchMeanDegrees, rollPeakToPeakDegrees, pitchPeakToPeakDegrees, dominantPosture }`.
  `headingTravelDegrees` is total unwrapped absolute heading rotation; `dominantPosture` is one of
  `portrait`, `portraitUpsideDown`, `landscapeLeft`, `landscapeRight`, `faceUp`, `faceDown`, `unknown`.
- `sensors`: `{ sampleCount, durationSeconds, effectiveSampleRateHz, userAccelerationXG..., gravityXG..., rotationRateX..., magneticFieldX..., pressureHectopascals, relativeAltitudeMeters, accelerationMagnitudePeakG, accelerationMagnitudeRMSG, rotationRateMagnitudePeakRadS, rotationRateMagnitudeRMSRadS, magneticFieldMagnitudeMeanMicrotesla }`.
  Each per-axis field is a `ChannelStats` object: `{ count, min, max, mean, rms }`.
- `estimatedVelocity` (optional, never part of the GPS `location` summary): `{ sampleCount, durationSeconds, startTime, endTime, minSpeedMetersPerSecond, meanSpeedMetersPerSecond, maxSpeedMetersPerSecond, source, quality }`. Current `source` is `core_motion_pedometer`; `quality` is `coarse`. Sample fields: `timestamp`, `speedMetersPerSecond`, optional `velocityXMetersPerSecond`/`velocityYMetersPerSecond`/`velocityZMetersPerSecond`, `directionDegrees`, `source`, `quality`, `steps`, `distanceMeters`, `stepFrequencyHz`. The pedometer currently supplies scalar magnitude only, so components and direction are absent. It must never be read as `LocationSample.speed`.
- A summary section is absent when its recorder produced no samples. Disabling a recorder removes the
  files and summary, even if the sample store held data from that recorder.
- Derived altitude analyses are not added to this build-time `summary`; they live in their own
  `data/reconstructed_altitude.json` and `data/spatial_analysis_summary.json` documents.

JSON is encoded with sorted keys. Sidecars produced by the in-memory builder are pretty-printed with
a trailing newline (except intentionally compact `sensors.json`); streaming video sidecars are
compact but semantically identical and parse to the same documents. Media entries are byte-for-byte
the recorded file; their manifest SHA-256/byte size match the stored media.

### `metadata.json`

A small, always-present identity card at the archive root:

```json
{
  "app": {
    "build": "1",
    "id": "com.fieldcam.app",
    "name": "FieldCam",
    "version": "1.0.0"
  },
  "schemaVersion": 1,
  "zip": {
    "capturedAt": "2026-12-20T09:00:05.350Z",
    "exportedAt": "2026-12-20T09:00:05.420Z",
    "fileName": "9DE56484-BAFE-43EA-A80F-7B156B0A62DB.zip",
    "id": "9DE56484-BAFE-43EA-A80F-7B156B0A62DB"
  }
}
```

| Field | Meaning |
|---|---|
| `schemaVersion` | `metadata.json` schema version (`1`). |
| `app.name` | App display name (`FieldCam` or `FieldCam Virtual`). |
| `app.id` | App ID / bundle identifier (`com.fieldcam.app` or `com.fieldcam.app.virtual`). |
| `app.version`, `app.build` | `CFBundleShortVersionString` and `CFBundleVersion`. |
| `zip.id` | Capture/archive UUID, equal to the ZIP filename stem. |
| `zip.fileName` | ZIP filename (for example `<UUID>.zip`). |
| `zip.capturedAt` | Capture creation time; equals the manifest `createdAt`. |
| `zip.exportedAt` | When this capture ZIP was built/exported. Export-all reuses the original archive bytes, so this remains the original archive build time. |

`metadata.json` is hashed and listed in `manifest.files` with role `metadata`. The independent
artifact validator checks that its app identity matches `manifest.device` and that its ZIP identity
matches the library record and manifest timestamps.

### Sidecar JSON containers

| File | Container |
|---|---|
| `data/location.json` | `{ captureId, coordinateSystem: "WGS84", schemaVersion, count, units, samples: [LocationSample] }` |
| `data/orientation.json` | `{ captureId, schemaVersion, units, headingSampleCount, orientationSampleCount, headingSamples: [HeadingSample], orientationSamples: [OrientationSample] }` |
| `data/sensors.json` | `{ captureId, schemaVersion, count, units, samples: [SensorSample] }` |
| `data/sensors_summary.json` | `{ captureId, schemaVersion, units, summary: SensorSummary }` |
| `data/estimated_velocity.json` | `{ captureId, schemaVersion, count, units, samples: [EstimatedVelocitySample] }` |
| `data/estimated_velocity_summary.json` | `{ captureId, schemaVersion, summary: EstimatedVelocitySummary }` |

Sample objects use exactly the model property names shown in the tables below. `units` repeats
the physical units (for example `{ "latitude": "degrees", "speed": "m/s", ... }`).

Sample field definitions (JSON keys are camelCase; CSV uses the snake-case headers listed later):

**LocationSample:** `timestamp`, `latitude`, `longitude`, `altitude`, `horizontalAccuracy`,
`verticalAccuracy`, `speed`, `course`, `floor?`. Negative accuracy/speed/course values mean invalid.

**HeadingSample:** `timestamp`, `trueHeading?` (optional when magnetic declination is unavailable),
`magneticHeading`, `accuracy` (negative means invalid).

**OrientationSample:** `timestamp`, `rollDegrees`, `pitchDegrees`, `yawDegrees`,
`trueHeadingDegrees?`, `magneticHeadingDegrees?`, `headingAccuracyDegrees?`, `posture`.

**SensorSample:** `timestamp`, `userAccelerationXG/YG/ZG` (gravity removed), `gravityXG/YG/ZG`,
`rotationRateXRadS/YRadS/ZRadS`, `magneticFieldXMicrotesla/YMicrotesla/ZMicrotesla`,
`magneticFieldAccuracy` (-1 unknown, 0 low, 1 medium, 2 high), `attitudeRollDegrees`,
`attitudePitchDegrees`, `attitudeYawDegrees`, `pressureHectopascals?`, `relativeAltitudeMeters?`.

**EstimatedVelocitySample:** `timestamp`, `speedMetersPerSecond`, optional `velocityXMetersPerSecond`,
`velocityYMetersPerSecond`, `velocityZMetersPerSecond`, `directionDegrees`, `source`,
`quality`, `steps?`, `distanceMeters?`, `stepFrequencyHz?`. It lives in the separate
`estimated_velocity` dataset, not in `location.csv` or the sensor tables. A `core_motion_pedometer`
sample has quality `coarse` and no axis/direction values; it is a walking/running estimate only.

### CSV tables

#### `data/location.csv`

```text
timestamp_iso,timestamp_unix,latitude_deg,longitude_deg,altitude_m,horizontal_accuracy_m,vertical_accuracy_m,speed_mps,course_deg,floor
```

`latitude_deg`/`longitude_deg` are WGS-84; `altitude_m` is meters above sea level;
`speed_mps` is m/s; `course_deg` is clockwise from true north; `floor` is blank when unknown.

#### `data/orientation.csv`

```text
timestamp_iso,timestamp_unix,roll_deg,pitch_deg,yaw_deg,true_heading_deg,magnetic_heading_deg,heading_accuracy_deg,posture
```

Angles are degrees; optional heading columns are blank when unavailable. `posture` is the enum
name as listed above.

#### `data/heading.csv`

```text
timestamp_iso,timestamp_unix,true_heading_deg,magnetic_heading_deg,accuracy_deg
```

`true_heading_deg` is blank when unavailable; `accuracy_deg` uses CoreLocation's convention
(`negative` means invalid).

#### `data/sensors.csv`

```text
timestamp_iso,timestamp_unix,elapsed_s,user_accel_x_g,user_accel_y_g,user_accel_z_g,gravity_x_g,gravity_y_g,gravity_z_g,gyro_x_rad_s,gyro_y_rad_s,gyro_z_rad_s,mag_x_uT,mag_y_uT,mag_z_uT,mag_accuracy,attitude_roll_deg,attitude_pitch_deg,attitude_yaw_deg,pressure_hPa,relative_altitude_m
```

`elapsed_s` is seconds since `window.start`; user acceleration and gravity are in g; gyro is rad/s;
magnetic field is µT; pressure is hPa (blank if no barometer); relative altitude is meters (blank if
unavailable).

#### `data/estimated_velocity.csv`

```text
timestamp_iso,timestamp_unix,elapsed_s,speed_mps,velocity_x_mps,velocity_y_mps,velocity_z_mps,direction_deg,source,quality,steps,distance_m,step_frequency_hz
```

`elapsed_s` is seconds since `window.start`. `speed_mps` here is an **estimated walking/running
speed**, not GPS ground speed (that remains in `location.csv`). `source` is
`core_motion_pedometer`, `quality` is `coarse`, and the optional vector/direction columns are blank
for this source. `steps` and `distance_m` are cumulative system-pedometer values and
`step_frequency_hz` is the interval's steps per second.

#### `data/reconstructed_altitude.csv`

```text
timestamp_iso,timestamp_unix,elapsed_s,fused_altitude_m,gps_reference_altitude_m,gps_reference_vertical_accuracy_m,gps_reference_time_delta_s,barometric_relative_altitude_m,pressure_hPa,confidence,quality
```

`elapsed_s` is seconds since `window.start`. `fused_altitude_m` is the derived altitude (meters
above sea level); `gps_reference_altitude_m` and `gps_reference_vertical_accuracy_m` are the nearest
matched original GPS fix, and `gps_reference_time_delta_s` is this row's time minus that fix's time.
The barometric relative altitude/pressure and `confidence` (0–1) are included for comparison;
`quality` is `good`, `fair` or `low`. Rows are in ascending timestamp order, one per barometer
sample, and are not a replacement for `location.csv`.

### LiDAR depth capture (optional)

The `data/depth/` members are present only for a video recorded with **LiDAR depth** enabled on
an eligible LiDAR-capable back-wide camera. They are absent in Photo mode, on unsupported
devices/lenses, and in older captures. The setting is `manifest.options.recordLiDARDepth` (defaults
false; missing in older manifests decodes as false). `manifest.files` records roles `depth-index`
and `depth-frames` with SHA-256, byte size and frame count.

`data/depth/index.json` contains `{ schemaVersion: 1, captureId, format:
"uint16_millimetres_little_endian", width, height, frameCount, durationSeconds, startTime, endTime,
accuracy?, quality?, isFiltered, intrinsics?, frameDataFile: "data/depth/depth_frames.bin", frames }`.
`accuracy`/`quality` carry AVDepthData's labels; `intrinsics` is reserved for camera calibration
and may be null. Each `frames[]` item has `index`, `timestamp`, optional
`presentationTimeSeconds`, `byteOffset`, `byteLength`, `minDepthMeters?`, `maxDepthMeters?` and
`meanDepthMeters?`. `timestamp` is host-clock receipt time; `presentationTimeSeconds` is the depth
output's capture-session clock. Depth maps are streamed one frame at a time; offsets index into
the binary member. `width * height * 2` bytes per frame, row-major, little-endian UInt16
millimetres; 0 is invalid/missing. Per-frame statistics ignore zeros and the 65535 sentinel.

CaptureBuilder validates frame count, offsets, byte lengths and ascending timestamps before adding
the members. Original media and all other datasets are untouched.

### Derived altitude analysis (optional)

The three derived files appear only after the user runs **Analysis → Analyze altitude** in the
capture detail. They never overwrite an original dataset.

`data/reconstructed_altitude.json` has `{ schemaVersion: 1, captureId, generatedAt, algorithm,
algorithmVersion, dataSources, count, summary, samples }`. Phase-1 values are `algorithm:
"gps_anchored_barometric_offset"`, `algorithmVersion: "1.0"` and `dataSources: ["location.altitude",
"location.verticalAccuracy", "sensors.relativeAltitudeMeters", "sensors.pressureHectopascals"]`.
Each `samples[]` object has `timestamp`, `fusedAltitudeMeters`, `gpsReferenceAltitudeMeters`,
`gpsReferenceVerticalAccuracyMeters`, `gpsReferenceTimeDeltaSeconds`,
`barometricRelativeAltitudeMeters`, optional `pressureHectopascals`, `confidence` and `quality`.
The `summary` records `sampleCount`, `durationSeconds`, start/end timestamps, `gpsFixCount`,
`barometerSampleCount`, `matchedGPSAnchorCount`, `offsetMeters`, `offsetUncertaintyMeters`,
`residualStdDevMeters`, `medianGpsVerticalAccuracyMeters`, fused start/end/min/max,
`meanConfidence`, `minimumConfidence`, `maximumConfidence`, overall `quality` and `warnings`.

Algorithm: take GPS fixes whose altitude is finite and whose `verticalAccuracy` is non-negative;
use `sensors.relativeAltitudeMeters` (or, when that field is absent, relative standard-atmosphere
altitude from `pressureHectopascals`); linearly interpolate the barometer at each GPS fix when the
bracket gap is at most 3 s; fit one weighted offset to `GPS altitude − barometric relative altitude`
with weight `1 / (max(verticalAccuracy, 0.5)^2 + 0.25)`; and emit `offset + relative altitude` for every
barometer sample. Confidence is a heuristic, not a probability:
`base = (1 / (1 + medianGpsVerticalAccuracy / 10)) × consistency × (0.35 + 0.65 × min(1, matchedGPSAnchors / 3))`,
where `consistency = 1 / (1 + max(0, residualStdDev / max(medianGpsVerticalAccuracy, 1) − 1))`; base is
multiplied by `0.5^(secondsToNearestAnchor / 45)` and clamped to 0…1. `good` is confidence ≥ 0.65,
`fair` ≥ 0.30, otherwise `low`. `offsetUncertaintyMeters` is `sqrt(max(1 / sum(weights),
residualVariance / anchorCount))`. Warnings make sparse/high-uncertainty inputs explicit and flag
when residual scatter exceeds `max(3 m, 1.5 × median vertical accuracy)`, in which case confidence
is downgraded by the consistency factor.

`data/spatial_analysis_summary.json` contains `{ schemaVersion, captureId, generatedAt, analyses: [
{ kind: "reconstructed_altitude", algorithm, algorithmVersion, status: "complete", dataSources,
sampleCount, startTime, endTime, quality, meanConfidence, warnings, derivedFiles } ] }`. Its
`derivedFiles` lists the three paths above. Unsupported inputs (no valid GPS altitude, no barometer,
or no time overlap) produce an error and no derived files. Original buffers/sidecars are only read.

### Derived motion reconstruction (optional)

After **Analysis → Analyze motion** on a video, FieldCam adds `data/reconstructed_velocity.json` and `.csv` and merges a `reconstructed_velocity` entry into `data/spatial_analysis_summary.json`. These are separate derived files: the original video, LiDAR depth, GPS, orientation and motion members are never edited. A video is eligible even without GPS; LiDAR depth alone is enough when usable frames remain. Without depth, usable GPS speed is required for scale and the result is explicitly low-confidence.

`data/reconstructed_velocity.json` has `{ schemaVersion: 1, captureId, generatedAt, algorithm, algorithmName, algorithmVersion, dataSources, summary, samples }`. Its numeric distance/speed/cumulative values are approximate experimental quantities, not measured travel distance or calibrated movement speed, and must not be used as such in downstream features. The current values are `algorithm: "depth_assisted_sparse_frame_flow"`, `algorithmVersion: "0.2-experimental"` and `algorithmName: "Depth-assisted sparse frame-flow reconstruction"`. `dataSources` records the channels actually used (for example `video.frame_pair_translation`, `video.timestamps`, `lidar.depth_mean`, `motion.rotation_and_acceleration_context` and `location.gps_speed_scale`). Orientation headings and GPS course are deliberately not converted into a world direction.

Each `samples[]` object contains:

- `timestamp` (now the interval end, on the host clock), `intervalSeconds`, `estimatedSpeedMetersPerSecond`, `distanceMeters`, `cumulativeDistanceMeters`;
- `imageTranslationDirectionDegrees`: the 2D alignment-translation bearing in the upright image frame (0° = image-up, 90° = image-right). This is **not** a camera/world movement bearing and no world-direction field is emitted; its sign convention and relation to camera motion still need controlled-recording validation;
- `imageTranslationXPixels`, `imageTranslationYPixels`, `imageTranslationMagnitudePixels` (Vision alignment translation), optional `depthMeters` and `focalLengthPixels`, and `focalLengthIsApproximate`;
- `confidence` (0–1 input-condition heuristic), `quality` (the schema keeps `good`/`fair`/`low`, but the current analyzer assigns **`low` to every sample and summary**), and `method` (`lidar_depth_assisted_flow`, `gps_speed_scaled_flow` or `pedometer_scaled_flow`).

The `summary` records `sampleCount`, `videoDurationSeconds`, `analyzedDurationSeconds`, start/end timestamps, `totalDistanceMeters`, `meanSpeedMetersPerSecond`, `maximumSpeedMetersPerSecond`, confidence min/mean/max, overall `quality`, `methodCounts`, `depthBackedCount`, `gpsScaledCount`, `pedometerScaledCount`, `skippedObservationCount` and `warnings`.

Algorithm: sample at most 120 frames with `AVAssetImageGenerator` (maximum edge 480 px, upright preferred transform), registering each consecutive pair with Vision's `VNTranslationalImageRegistrationRequest`; `(tx, ty)` is the translation that aligns the newer image onto the previous one. For each interval, take the mean of valid `meanDepthMeters` values from LiDAR depth-index frames whose host timestamps fall in the interval (or the nearest frame within 0.25 s). Use the mean focal length from the depth index's calibrated `intrinsics`, rescaled by the longest image edge, or label a 65° horizontal field-of-view estimate as approximate when intrinsics are absent. Depth-scaled distance is `hypot(tx, ty) / focalLengthPixels × depthMeters`; speed is distance divided by the true frame interval. Without depth, a mean of valid GPS `speed` samples in the interval (or the nearest fix within 1.5 s) times the interval provides the fallback distance. That is GPS speed × time, not a visual displacement estimate or independent speed confirmation. No IMU integration or inferred depth is used; if neither a depth scale nor a GPS-speed scale is usable, the interval is skipped. Interval lookups use binary search over the chronological sidecars, bounding per-interval work.

Confidence is a bounded input-condition heuristic, not a probability and not an accuracy estimate: depth-scaled intervals start at 0.38 (minus 0.06 for approximate focal length), with penalties for rotation above 3° (up to 0.18), acceleration RMS above 2.5 g (0.04) and flow below 0.75 px (0.05), then clamp to 0.05…0.45. GPS- or pedometer-scaled intervals start at 0.16 and are capped at 0.20. Every current sample and the summary are `low` because scalar mean depth, uncompensated rotation and scene parallax create geometric error the heuristic cannot measure. Warnings also state that depth pairing uses host receipt timestamps (not presentation-time sync), flag skipped intervals, fallback use, approximate focal lengths, heavy rotation, partial time coverage and the experimental sparse method.

`data/reconstructed_velocity.csv` header: `timestamp_iso,timestamp_unix,elapsed_s,interval_s,estimated_speed_mps,distance_m,cumulative_distance_m,image_translation_direction_deg,confidence,quality,method`. The shared summary's velocity entry has `kind: "reconstructed_velocity"`, `status: "experimental"`, sample count/times, quality, mean confidence, warnings and `derivedFiles` listing the JSON, CSV and summary. The three members are replaced atomically on recompute after checking every non-derived member against its manifest hash; reinstall and both install orders preserve one entry per kind. Attempting an unavailable fallback returns a message and writes nothing. This sparse translational model cannot recover full rotation or six-degree-of-freedom motion, does not provide a trustworthy world direction or calibrated velocity, and its accuracy has not been validated on real devices.

### `data/location.geojson`


A GeoJSON `FeatureCollection` named `FieldCam location <capture id>` with:

1. One `LineString` feature (geometry coordinates `[longitude, latitude, altitude]`) with properties
   `{ captureId, kind: "track", pointCount, startTime, endTime }`.
2. One `Point` feature per location sample in time order with properties
   `{ captureId, kind: "sample", timestamp, altitudeMeters, speedMetersPerSecond, courseDegrees, horizontalAccuracyMeters, verticalAccuracyMeters }`.

## 2. Export bundle (all or selected captures)

`CaptureLibrary.exportAll()` / `exportSelection(_:)` (the Library’s **Export Multiple as ZIP** selection flow) produce one ZIP with the same member layout. An optional password applies traditional PKWARE ZipCrypto to every member.

| Member | Content |
|---|---|
| `README.txt` | Human-readable export summary and the list of captures with their archive paths. |
| `export_manifest.json` | Machine-readable export metadata and capture entries. |
| `catalog.csv` | One spreadsheet row per capture. |
| `captures/<uuid>.zip` | The complete capture archive, written with method 0 (stored). Its bytes are identical to the library archive. |

Export filename: `FieldCam-Export-<yyyyMMdd-HHmmss>.zip`, stamped in the device's **local time** at
export; if that name exists, `-2`, `-3`, ... is appended. The `exportedAt` field inside the manifest
and README is UTC regardless.

`export_manifest.json` fields:

| Field | Description |
|---|---|
| `schemaVersion` | `1`. |
| `generator` | `FieldCam 1.0`. |
| `exportedAt` | UTC timestamp. |
| `captureCount` | Number of included capture archives. |
| `totalCaptureZipBytes` | Sum of the included capture ZIP sizes (not the export ZIP size). |
| `archiveName` | The export ZIP filename. |
| `captures` | Array of entries: `{ id, title, createdAt, kind, source, durationSeconds, archivePath, zipByteSize, mediaPath, mediaSHA256, sampleCounts, hasLocation, hasOrientation, hasSensors, simulationScenario?, simulationSeed?, notes? }`. `sampleCounts` is `{ locations, headings, orientations, sensors }`. |

`catalog.csv` header:

```text
id,title,created_at_utc,kind,source,duration_s,zip_file,zip_bytes,has_location,has_orientation,has_sensors,location_samples,heading_samples,orientation_samples,sensor_samples,start_latitude,start_longitude,end_latitude,end_longitude,simulated,scenario,seed
```

Titles containing commas, quotes or newlines are CSV-escaped. Booleans are lowercase `true`/`false`.
Capture entries appear newest-first (the library order).

Only records whose archive exists on disk are included; missing archives are reported separately by
`LibraryExportResult.omittedCaptureIDs`. A successful export updates `lastExportedAt` for every
capture that was included. The ZIP is assembled under a hidden `.partial` name and moved into place
atomically after success.

**Rename semantics:** `rename(id:title:)` updates only the library record title (trimmed, non-empty,
maximum 120 characters). It does not rewrite the ZIP's `manifest.json` or `README.txt`. Export
manifests, READMEs and catalogs generated *after* the rename use the new title; export bundles
generated before the rename, and the capture archive itself, keep the original title. This is
intentional so an archive's embedded title and bytes remain immutable.

## 3. Library layout and index

On device the library root is `Documents/FieldCam` (the app declares `UIFileSharingEnabled` and
`LSSupportsOpeningDocumentsInPlace`, so it is visible in Files):

```text
Documents/FieldCam/
├── Captures/<UUID>.zip        source-of-truth capture archives
├── Thumbnails/<UUID>.jpg      cached library thumbnails (optional per capture)
├── Exports/FieldCam-Export-*.zip
├── library.json               ordered LibraryIndex
├── library.corrupt-<epoch>.json   backup created if the index cannot be decoded
└── tmp/<UUID>.zip             staging folder for atomic capture writes
```

`library.json` (LibraryIndex) fields:

| Field | Description |
|---|---|
| `schemaVersion` | `1`. |
| `updatedAt` | UTC timestamp of the last index write. |
| `records` | CaptureRecord array, sorted by `createdAt` descending; ties sort by UUID string descending. The app's Library grid presents the newest capture first. |

Each `CaptureRecord` is a compact index row: `{ id, title, createdAt, kind, source, durationSeconds,
sampleCounts, zipFileName, zipByteSize, mediaPath, mediaContentType, mediaSHA256,
thumbnailFileName?, hasLocation, hasOrientation, hasSensors, startLatitude?, startLongitude?,
endLatitude?, endLongitude?, simulationScenario?, simulationSeed?, notes?, exportedToPhotosAt?,
lastExportedAt? }`.

Lifecycle details:

- Saves build the ZIP in `tmp/` first, move it atomically to `Captures/`, write the cached thumbnail
  atomically, then persist `library.json`. If index persistence fails, the new archive is removed
  and the in-memory list is rolled back.
- On load, entries whose capture ZIP is missing are dropped. An unreadable index is copied to
  `library.corrupt-<epoch>.json`, the library starts empty, and the app does not crash at launch.
- Delete removes the capture ZIP, its cached thumbnail and the index record. It does not remove
  previously generated export bundles.
- `exportedToPhotosAt` is set after saving a capture's media to Photos; `lastExportedAt` is set for
  records included in an export-all ZIP.
- The library and thumbnails contain only local files. There is no network code or cloud sync.

## 4. Integrity checks: what verifies what

| Check | Where it happens |
|---|---|
| ZIP structure, CRC-32, entry sizes, path traversal protection | `ZipArchiveReader` while the app opens/extracts a capture, and Python's `zipfile` in the independent validator. |
| Media/metadata/data SHA-256 and byte sizes | Stored in `manifest.json` for every media, thumbnail, metadata and data member. Recomputed and compared by `Tools/validate_artifacts.py`. The native viewer does **not** recompute every manifest hash on open. |
| CSV/JSON counts, headers, windows, toggles, `metadata.json` identity, export ZIP byte identity, catalog values | `Tools/validate_artifacts.py` (571 checks on the current harness output). |
| Manifest JSON parse + wrapper decodes | Native `CaptureBundleLoader` via `DateCoding.decodeJSON`; harness/validator. |

To independently verify a pack:

```powershell
python Tools\validate_artifacts.py --artifacts artifacts\simtest
```

The ZIP reader rejects unsafe paths (absolute `/` paths, `..`, empty components and backslashes),
duplicate entries, unsupported compression methods, encrypted members, invalid CRCs and size
mismatches, and extracts into a private temporary directory. The writer likewise rejects absolute,
empty, dot-segment and duplicate entry names instead of silently rewriting them.

## 5. Simulated data labelling

Simulator data is never silently presented as hardware data:

- `manifest.source` is `simulated` and `manifest.simulation` records the scenario, seed, rate,
  noise scale, base coordinate and generator version.
- These READMEs, the library badges and the UI labels use SIMULATED / SIM wording.
- The five sample capture titles are prefixed `Simulated`, and the harness adds
  `notes: "Generated by fieldcam-simtest."`.
- Hardware captures use `source: device` and omit the `simulation` object.

Generation is deterministic for a given scenario/seed/config/sample-rate/window: the same inputs
yield the same sample values and summaries. UUIDs, creation timestamps and ZIP bytes can differ.

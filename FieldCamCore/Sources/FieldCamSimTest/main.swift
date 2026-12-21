import Foundation
import FieldCamCore

#if canImport(ucrt)
import ucrt
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

struct ReportCheck: Codable {
    var name: String
    var passed: Bool
    var detail: String
}

struct ReportCapture: Codable {
    var id: String
    var title: String
    var kind: String
    var source: String
    var scenario: String?
    var seed: UInt64?
    var zipFile: String
    var zipBytes: Int64
    var archiveEntryCount: Int
    var entryPaths: [String]
    var roles: [String]
    var counts: CaptureSampleCounts
    var checksum: String
    var passed: Bool
}

struct ReportExport: Codable {
    var zipFile: String
    var bytes: Int
    var captureCount: Int
    var entryCount: Int
    var entryPaths: [String]
}

struct VerificationReport: Codable {
    var generatedAt: Date
    var simulatorVersion: String
    var checks: [ReportCheck]
    var captures: [ReportCapture]
    var exportAll: ReportExport?
    var passed: Bool
}

enum HarnessError: Error, LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

// MARK: - Argument parsing

var outputDirectory = FileManager.default.currentDirectoryPath + "/simtest-output"
var photoPath: String?
var videoPath: String?
var thumbnailPath: String?
var seedOverride: UInt64?

var argIndex = 1
while argIndex < CommandLine.arguments.count {
    let arg = CommandLine.arguments[argIndex]
    func nextValue() throws -> String {
        guard argIndex + 1 < CommandLine.arguments.count else {
            throw HarnessError.message("Missing value for \(arg)")
        }
        argIndex += 1
        return CommandLine.arguments[argIndex]
    }
    switch arg {
    case "--output": outputDirectory = try nextValue()
    case "--photo": photoPath = try nextValue()
    case "--video": videoPath = try nextValue()
    case "--thumbnail": thumbnailPath = try nextValue()
    case "--seed": seedOverride = UInt64(try nextValue())
    case "--help", "-h":
        print("Usage: fieldcam-simtest [--output DIR] [--photo FILE.jpg] [--video FILE.mp4] [--thumbnail FILE.jpg] [--seed N]")
        exit(0)
    default:
        throw HarnessError.message("Unknown argument: \(arg)")
    }
    argIndex += 1
}

// MARK: - Helpers

var reportChecks: [ReportCheck] = []

func expect(_ name: String, _ condition: Bool, _ detail: String = "") {
    reportChecks.append(ReportCheck(name: name, passed: condition, detail: detail))
    print((condition ? "[PASS] " : "[FAIL] ") + name + (detail.isEmpty ? "" : " - " + detail))
}

func loadOptionalData(_ path: String?) throws -> Data? {
    guard let path = path else { return nil }
    return try Data(contentsOf: URL(fileURLWithPath: path))
}

func relativeZipPath(_ url: URL, base: URL) -> String {
    let basePath = base.standardizedFileURL.path
    let path = url.standardizedFileURL.path
    if path.hasPrefix(basePath) {
        var rel = String(path.dropFirst(basePath.count))
        while rel.hasPrefix("/") || rel.hasPrefix("\\") { rel.removeFirst() }
        return rel.replacingOccurrences(of: "\\", with: "/")
    }
    return url.lastPathComponent
}

do {
    let fm = FileManager.default
    let outputURL = URL(fileURLWithPath: outputDirectory, isDirectory: true)
    try fm.createDirectory(at: outputURL, withIntermediateDirectories: true)
    let libraryURL = outputURL.appendingPathComponent("library", isDirectory: true)
    if fm.fileExists(atPath: libraryURL.path) {
        try fm.removeItem(at: libraryURL)
    }
    let library = try CaptureLibrary(rootURL: libraryURL)

    let photoBytes = try loadOptionalData(photoPath)
    let videoBytes = try loadOptionalData(videoPath)
    let thumbnailBytes = try loadOptionalData(thumbnailPath)

    let photoData = photoBytes ?? Data("FieldCam simulated photo placeholder (no --photo supplied)".utf8)
    let videoData = videoBytes ?? Data("FieldCam simulated video placeholder (no --video supplied)".utf8)
    let photoContentType = photoBytes == nil ? "application/octet-stream" : "image/jpeg"
    let videoContentType = videoBytes == nil ? "application/octet-stream" : "video/mp4"

    // --- 1. Hashing primitives ---
    expect("SHA-256('abc') matches FIPS 180-4 vector", SHA256.hexDigest("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", SHA256.hexDigest("abc"))
    expect("SHA-256('') matches FIPS 180-4 vector", SHA256.hexDigest("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", SHA256.hexDigest(""))
    expect("SHA-256 two-block message", SHA256.hexDigest("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq") == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
    expect("CRC-32('123456789') matches standard check value", CRC32.checksum(Data("123456789".utf8)) == 0xCBF43926, CRC32.hexChecksum(Data("123456789".utf8)))

    // --- 2. Deflate + ZIP smoke checks ---
    let sampleText = String(repeating: "FieldCam ZIP compression test: timestamp, latitude, longitude, heading.\n", count: 200)
    let deflated = try Deflate.compress(Data(sampleText.utf8))
    expect("Deflate finds LZ77 matches on repetitive text", deflated.count < Data(sampleText.utf8).count / 4, "raw=\(Data(sampleText.utf8).count) compressed=\(deflated.count)")

    let zipProbeURL = outputURL.appendingPathComponent("probe.zip")
    let probeWriter = try ZipArchiveWriter(outputURL: zipProbeURL)
    let textInfo = try probeWriter.addEntry(path: "text/repeated.txt", data: Data(sampleText.utf8), compression: .automatic)
    let binaryInfo = try probeWriter.addEntry(path: "media/probe.jpg", data: Data((0..<4096).map { UInt8(($0 * 37) & 0xFF) }), compression: .automatic)
    let probeSummary = try probeWriter.finish()
    expect("ZIP compresses text entries with deflate", textInfo.method == 8 && textInfo.compressedSize < textInfo.uncompressedSize, "method=\(textInfo.method) \(textInfo.uncompressedSize)->\(textInfo.compressedSize)")
    expect("ZIP stores media entries without recompression", binaryInfo.method == 0 && binaryInfo.compressedSize == binaryInfo.uncompressedSize)
    expect("ZIP summary sizes are consistent", probeSummary.archiveBytes == Int((try Data(contentsOf: zipProbeURL)).count), "archiveBytes=\(probeSummary.archiveBytes)")

    // --- 3. Simulator determinism, physics and ranges ---
    let anchor = DateCoding.date(fromISO8601: "2026-12-20T09:00:00Z")!
    let baseSeed = seedOverride ?? 20261220

    let walkConfig = SimulationConfig(scenario: .walk, seed: baseSeed, sampleRateHz: 20)
    let walkA = SensorSimulator(config: walkConfig)
    let walkB = SensorSimulator(config: walkConfig)
    let walkFrames = walkA.readings(from: 0, to: 8.0, startDate: anchor)
    expect("20 Hz simulator yields 161 samples over 8 s inclusive", walkFrames.count == 161, "count=\(walkFrames.count)")
    expect("Simulator is deterministic across instances", walkFrames == walkB.readings(from: 0, to: 8.0, startDate: anchor))
    expect("reading(atElapsed:) equals indexed reading", walkA.reading(atElapsed: 3.0, startDate: anchor) == walkFrames[60])
    let otherSeedSim = SensorSimulator(config: SimulationConfig(scenario: .walk, seed: baseSeed + 1, sampleRateHz: 20))
    expect("Different seeds produce different noise", otherSeedSim.reading(index: 40, startDate: anchor) != walkFrames[40])
    let walkMeanSpeed = walkFrames.map { $0.location.speed }.reduce(0, +) / Double(walkFrames.count)
    expect("Walking speed is in a plausible range", walkMeanSpeed > 1.5 && walkMeanSpeed < 3.5, String(format: "mean=%.3f m/s", walkMeanSpeed))

    var headingsInRange = true
    var fieldMagnitudesInRange = true
    var gravityMagnitudesOK = true
    var timestampsIncreasing = true
    var pressuresInRange = true
    var prevTimestamp: Date?
    for f in walkFrames {
        let h = f.heading.trueHeading ?? -1
        if h < 0 || h >= 360 { headingsInRange = false }
        let fmag = f.sensor.magneticFieldMagnitudeMicrotesla
        if fmag < 30 || fmag > 60 { fieldMagnitudesInRange = false }
        let gmag = sqrt(f.sensor.gravityXG * f.sensor.gravityXG + f.sensor.gravityYG * f.sensor.gravityYG + f.sensor.gravityZG * f.sensor.gravityZG)
        if abs(gmag - 1.0) > 0.02 { gravityMagnitudesOK = false }
        if let prev = prevTimestamp, f.timestamp <= prev { timestampsIncreasing = false }
        prevTimestamp = f.timestamp
        if let p = f.sensor.pressureHectopascals, p < 990 || p > 1030 { pressuresInRange = false }
    }
    expect("Heading values stay in [0, 360)", headingsInRange)
    expect("Magnetic field magnitude is plausible (30-60 uT)", fieldMagnitudesInRange)
    expect("Gravity vector magnitude is approximately 1 g", gravityMagnitudesOK)
    expect("Pressure stays in a sea-level range", pressuresInRange)
    expect("Sample timestamps increase strictly", timestampsIncreasing)
    expect("Simulated posture is portrait", walkFrames.allSatisfy { $0.orientation.posture == .portrait && $0.sensor.attitudePitchDegrees > 60 })

    let driveSim = SensorSimulator(config: SimulationConfig(scenario: .drive, seed: baseSeed + 7, sampleRateHz: 20))
    let stillSim = SensorSimulator(config: SimulationConfig(scenario: .still, seed: baseSeed + 13, sampleRateHz: 20))
    let driveFrames = driveSim.readings(from: 0, to: 8.0, startDate: anchor)
    let stillFrames = stillSim.readings(from: 0, to: 8.0, startDate: anchor)
    let driveMeanSpeed = driveFrames.map { $0.location.speed }.reduce(0, +) / Double(driveFrames.count)
    let stillMeanSpeed = stillFrames.map { $0.location.speed }.reduce(0, +) / Double(stillFrames.count)
    let drivePeakAccel = driveFrames.map { $0.sensor.userAccelerationMagnitudeG }.max() ?? 0
    let stillPeakAccel = stillFrames.map { $0.sensor.userAccelerationMagnitudeG }.max() ?? 0
    expect("City drive is much faster than walking", driveMeanSpeed > walkMeanSpeed * 5, String(format: "drive=%.2f m/s walk=%.2f m/s", driveMeanSpeed, walkMeanSpeed))
    expect("Walking is faster than handheld still", walkMeanSpeed > stillMeanSpeed * 5, String(format: "walk=%.2f m/s still=%.3f m/s", walkMeanSpeed, stillMeanSpeed))
    expect("Drive acceleration exceeds static sway", drivePeakAccel > stillPeakAccel * 5, String(format: "drivePeak=%.3f g stillPeak=%.4f g", drivePeakAccel, stillPeakAccel))
    let driveYawRate = driveFrames.map { abs($0.sensor.rotationRateZRadS) }.reduce(0, +) / Double(driveFrames.count)
    expect("Drive yaw rate reflects a sustained turn", driveYawRate > 0.1, String(format: "mean|yawRate|=%.3f rad/s", driveYawRate))

    // --- 4. Rolling store windowing ---
    let store = CaptureSampleStore(retentionSeconds: 120)
    for reading in walkFrames {
        store.ingest(reading.snapshot)
    }
    let clip45 = store.clip(from: anchor.addingTimeInterval(4.0), to: anchor.addingTimeInterval(5.0))
    expect("Store window [4,5] s yields 21 samples per stream", clip45.locations.count == 21 && clip45.headings.count == 21 && clip45.orientations.count == 21 && clip45.sensors.count == 21, "counts=\(clip45.locations.count)/\(clip45.headings.count)/\(clip45.orientations.count)/\(clip45.sensors.count)")
    let summaryProbe = CaptureSummaryBuilder.summary(locations: clip45.locations, headings: clip45.headings, orientations: clip45.orientations, sensors: clip45.sensors)
    expect("Summary builder produces location/orientation/sensor summaries", summaryProbe.location != nil && summaryProbe.orientation != nil && summaryProbe.sensors != nil)
    if let loc = summaryProbe.location, let ori = summaryProbe.orientation, let sen = summaryProbe.sensors {
        expect("Summary statistics are finite and positive", loc.distanceMeters > 0 && ori.headingTravelDegrees > 0 && sen.accelerationMagnitudeRMSG > 0 && abs(sen.effectiveSampleRateHz - 20.0) < 0.5, String(format: "dist=%.2fm headingTravel=%.1fdeg peakAccel=%.3fg", loc.distanceMeters, ori.headingTravelDegrees, sen.accelerationMagnitudePeakG))
    }

    // --- 5. Build capture bundles ---
    let device = DeviceInfo.simulatedLab
    let camera = CameraInfo(position: "back", lens: "simulated", zoomFactor: 1.0, flashMode: "off", hasAudio: false, resolution: "simulated")
    var reportCaptures: [ReportCapture] = []
    var savedRecords: [CaptureRecord] = []

    func expectedRoles(_ options: CaptureOptions) -> [String] {
        var roles = ["metadata", "media"]
        roles.append("thumbnail")
        if options.recordLocation { roles += ["location-json", "location-csv", "location-geojson"] }
        if options.recordOrientation { roles += ["orientation-json", "orientation-csv", "heading-csv"] }
        if options.recordSensors { roles += ["sensors-json", "sensors-csv", "sensors-summary"] }
        return roles
    }

    func finishCapture(
        title: String,
        id: UUID = UUID(),
        kind: CaptureKind,
        source: CaptureSource,
        options: CaptureOptions,
        simulator: SensorSimulator?,
        clip: CaptureSampleClip,
        windowStart: Date,
        shutter: Date,
        windowEnd: Date,
        mediaFileName: String,
        mediaContentType: String,
        mediaData: Data,
        mediaDuration: TimeInterval?,
        thumbnail: Data?
    ) throws -> CaptureRecord {
        let draft = CaptureDraft(
            id: id,
            title: title,
            createdAt: windowEnd,
            kind: kind,
            source: source,
            options: options,
            window: CaptureWindow(start: windowStart, shutter: shutter, end: windowEnd),
            mediaFileName: mediaFileName,
            mediaContentType: mediaContentType,
            mediaData: mediaData,
            mediaDurationSeconds: mediaDuration,
            mediaPixelWidth: nil,
            mediaPixelHeight: nil,
            thumbnailJPEG: thumbnail,
            camera: camera,
            device: device,
            simulation: simulator?.simulationInfo,
            notes: "Generated by fieldcam-simtest.",
            samples: clip
        )
        let record = try library.save(draft: draft)
        let zipURL = library.zipURL(for: record)
        let zipData = try Data(contentsOf: zipURL)
        let manifest = try DateCoding.decodeJSON(CaptureManifest.self, from: try readZipMember(zipURL: zipURL, member: "manifest.json"))
        var captureChecksOK = true

        func captureExpect(_ condition: Bool, _ label: String) {
            reportChecks.append(ReportCheck(name: "[\(title)] \(label)", passed: condition, detail: ""))
            if !condition { captureChecksOK = false }
        }

        captureExpect(manifest.id == record.id, "manifest id equals record id")
        captureExpect(manifest.title == title, "manifest title round-trips")
        captureExpect(manifest.kind == kind, "manifest kind is \(kind.rawValue)")
        captureExpect(manifest.media.sha256 == SHA256.hexDigest(mediaData), "media SHA-256 matches input")
        captureExpect(manifest.media.byteSize == mediaData.count, "media byte size matches input")
        captureExpect(manifest.generator == CaptureBuilder.generatorName, "generator is stamped")
        captureExpect(manifest.schemaVersion == 1, "schema version is 1")

        let metadata = try DateCoding.decodeJSON(CaptureMetadata.self, from: try readZipMember(zipURL: zipURL, member: "metadata.json"))
        captureExpect(metadata.schemaVersion == 1, "metadata schema version is 1")
        captureExpect(
            metadata.app.name == device.appName
                && metadata.app.id == device.appId
                && metadata.app.version == device.appVersion
                && metadata.app.build == device.appBuild,
            "metadata app identity matches device info"
        )
        captureExpect(
            metadata.zip.id == record.id
                && metadata.zip.fileName == record.zipFileName
                && abs(metadata.zip.capturedAt.timeIntervalSince(record.createdAt)) < 0.001,
            "metadata ZIP identity matches record"
        )
        captureExpect(metadata.zip.exportedAt.timeIntervalSince1970 > 0, "metadata export time is recorded")

        for file in manifest.files {
            let actual = try readZipMember(zipURL: zipURL, member: file.path)
            let hashOK = SHA256.hexDigest(actual) == file.sha256
            let sizeOK = actual.count == file.byteSize
            captureExpect(hashOK && sizeOK, "member \(file.path) matches manifest hash and size")
            if file.role == "sensors-csv" {
                let text = String(decoding: actual, as: UTF8.self)
                let lines = text.split(separator: "\n")
                captureExpect(lines.count == (manifest.summary.sensors?.sampleCount ?? -1) + 1, "sensors.csv row count matches summary")
            }
            if file.role == "location-csv" {
                let text = String(decoding: actual, as: UTF8.self)
                let lines = text.split(separator: "\n")
                captureExpect(lines.count == (manifest.summary.location?.sampleCount ?? -1) + 1, "location.csv row count matches summary")
            }
        }

        let roles = manifest.files.map { $0.role }
        let expected = expectedRoles(options)
        captureExpect(roles == expected, "data roles follow toggles (expected \(expected.joined(separator: ",")), got \(roles.joined(separator: ",")))")
        if !options.recordLocation {
            captureExpect(!roles.contains { $0.hasPrefix("location") }, "GPS data absent when location toggle is off")
        }
        if !options.recordSensors {
            captureExpect(!roles.contains { $0.hasPrefix("sensors") }, "sensor data absent when sensor toggle is off")
        }
        if options.recordLocation, let locSummary = manifest.summary.location {
            captureExpect(manifest.files.first { $0.role == "location-geojson" } != nil && locSummary.sampleCount == manifest.files.first { $0.role == "location-csv" }?.recordCount, "location summary and files agree")
        }
        if options.recordSensors, let sensorSummary = manifest.summary.sensors {
            captureExpect(abs(sensorSummary.effectiveSampleRateHz - options.sensorSampleRateHz) < 0.05, "sensor sampling rate is \(options.sensorSampleRateHz) Hz (got \(String(format: "%.3f", sensorSummary.effectiveSampleRateHz)))")
            captureExpect(sensorSummary.sampleCount == clip.sensors.count, "sensor sample count matches clip")
        }
        if options.recordOrientation, let orientationSummary = manifest.summary.orientation {
            captureExpect(orientationSummary.headingSampleCount == clip.headings.count && orientationSummary.orientationSampleCount == clip.orientations.count, "orientation summary counts match clip")
        }
        if let sim = simulator {
            captureExpect(manifest.simulation == sim.simulationInfo, "simulation provenance is recorded")
        }
        let zipSHA = SHA256.hexDigest(zipData)
        captureExpect(record.zipByteSize == Int64(zipData.count), "record zip size matches file")

        reportCaptures.append(ReportCapture(
            id: record.id.uuidString,
            title: record.title,
            kind: record.kind.rawValue,
            source: record.source.rawValue,
            scenario: record.simulationScenario?.rawValue,
            seed: record.simulationSeed,
            zipFile: relativeZipPath(zipURL, base: outputURL),
            zipBytes: record.zipByteSize,
            archiveEntryCount: manifest.files.count + 2, // manifest.json + README.txt + listed files
            entryPaths: ["README.txt", "manifest.json"] + manifest.files.map { $0.path },
            roles: roles,
            counts: record.sampleCounts,
            checksum: zipSHA,
            passed: captureChecksOK
        ))
        savedRecords.append(record)
        print("Saved \(title) -> \(zipURL.lastPathComponent) (\(record.zipByteSize) bytes)")
        return record
    }

    // 5a. Walking photo, every recorder enabled, 1.5 s pre-roll and 0.35 s post-roll.
    do {
        let options = CaptureOptions()
        let sim = SensorSimulator(config: walkConfig)
        let start = anchor.addingTimeInterval(3.5)
        let shutter = anchor.addingTimeInterval(5.0)
        let end = anchor.addingTimeInterval(5.35)
        let clip = sim.sampleClip(from: 3.5, to: 5.35, startDate: anchor)
        _ = try finishCapture(
            title: "Simulated walking loop - photo",
            kind: .photo, source: .simulated, options: options, simulator: sim, clip: clip,
            windowStart: start, shutter: shutter, windowEnd: end,
            mediaFileName: "photo.jpg", mediaContentType: photoContentType, mediaData: photoData,
            mediaDuration: nil, thumbnail: thumbnailBytes
        )
    }

    // 5b. Privacy toggles: GPS and sensors off, orientation on.
    do {
        let options = CaptureOptions(recordLocation: false, recordOrientation: true, recordSensors: false, videoEnabled: false, sensorSampleRateHz: 20, preRollSeconds: 1.5, postRollSeconds: 0.35)
        let sim = SensorSimulator(config: walkConfig)
        let start = anchor.addingTimeInterval(4.5)
        let shutter = anchor.addingTimeInterval(6.0)
        let end = anchor.addingTimeInterval(6.35)
        // Deliberately pass every stream; the builder must gate off GPS and sensors.
        let clip = sim.sampleClip(from: 4.5, to: 6.35, startDate: anchor)
        _ = try finishCapture(
            title: "Simulated walking loop - GPS and sensors off",
            kind: .photo, source: .simulated, options: options, simulator: sim, clip: clip,
            windowStart: start, shutter: shutter, windowEnd: end,
            mediaFileName: "photo.jpg", mediaContentType: photoContentType, mediaData: photoData,
            mediaDuration: nil, thumbnail: thumbnailBytes
        )
    }

    // 5c. City drive video, 4 seconds (matching DemoMedia's 4 s clip), all sensors recording.
    do {
        let driveConfig = SimulationConfig(scenario: .drive, seed: (seedOverride ?? 20261220) &+ 7, sampleRateHz: 20)
        let options = CaptureOptions(recordLocation: true, recordOrientation: true, recordSensors: true, videoEnabled: true, sensorSampleRateHz: 20, preRollSeconds: 0, postRollSeconds: 0)
        let sim = SensorSimulator(config: driveConfig)
        let clip = sim.sampleClip(from: 0, to: 4.0, startDate: anchor)
        _ = try finishCapture(
            title: "Simulated city drive - video",
            kind: .video, source: .simulated, options: options, simulator: sim, clip: clip,
            windowStart: anchor, shutter: anchor, windowEnd: anchor.addingTimeInterval(4.0),
            mediaFileName: "video.mp4", mediaContentType: videoContentType, mediaData: videoData,
            mediaDuration: 4.0, thumbnail: thumbnailBytes ?? photoBytes
        )
    }

    // 5d. Handheld still photo.
    do {
        let stillConfig = SimulationConfig(scenario: .still, seed: (seedOverride ?? 20261220) &+ 13, sampleRateHz: 20)
        let options = CaptureOptions()
        let sim = SensorSimulator(config: stillConfig)
        let clip = sim.sampleClip(from: 2.5, to: 4.35, startDate: anchor)
        _ = try finishCapture(
            title: "Simulated handheld still - photo",
            kind: .photo, source: .simulated, options: options, simulator: sim, clip: clip,
            windowStart: anchor.addingTimeInterval(2.5), shutter: anchor.addingTimeInterval(4.0), windowEnd: anchor.addingTimeInterval(4.35),
            mediaFileName: "photo.jpg", mediaContentType: photoContentType, mediaData: photoData,
            mediaDuration: nil, thumbnail: thumbnailBytes
        )
    }

    // 5e. Camera-only photo: every data recorder off.
    do {
        let options = CaptureOptions(recordLocation: false, recordOrientation: false, recordSensors: false, videoEnabled: false, sensorSampleRateHz: 20, preRollSeconds: 0, postRollSeconds: 0)
        let sim = SensorSimulator(config: walkConfig)
        let clip = sim.sampleClip(from: 2.0, to: 2.0, startDate: anchor)
        _ = try finishCapture(
            title: "Simulated camera-only photo - all data toggles off",
            kind: .photo, source: .simulated, options: options, simulator: sim, clip: clip,
            windowStart: anchor.addingTimeInterval(2.0), shutter: anchor.addingTimeInterval(2.0), windowEnd: anchor.addingTimeInterval(2.0),
            mediaFileName: "photo.jpg", mediaContentType: photoContentType, mediaData: photoData,
            mediaDuration: nil, thumbnail: thumbnailBytes
        )
    }

    // --- 6. Library behaviors ---
    expect("Library lists 5 captures newest first", library.records.count == 5 && library.records[0].createdAt >= library.records[4].createdAt, "count=\(library.records.count)")
    let renameTarget = savedRecords[3]
    let renamed = try library.rename(id: renameTarget.id, title: "Simulated handheld still - renamed")
    expect("Rename updates the persisted title", renamed.title == "Simulated handheld still - renamed" && library.record(withID: renameTarget.id)?.title == renamed.title)
    do {
        _ = try library.rename(id: renameTarget.id, title: "   ")
        expect("Blank title is rejected", false)
    } catch {
        expect("Blank title is rejected", true)
    }
    let photoPhotosDate = Date()
    try library.markExportedToPhotos(id: savedRecords[2].id, date: photoPhotosDate)
    expect("Export-to-Photos timestamp is recorded", library.record(withID: savedRecords[2].id)?.exportedToPhotosAt != nil)

    let reopened = try CaptureLibrary(rootURL: libraryURL)
    expect("Library index survives reopening", reopened.records.count == 5 && reopened.record(withID: renameTarget.id)?.title == "Simulated handheld still - renamed")

    // Delete behavior on an isolated scratch library.
    do {
        let scratchRoot = fm.temporaryDirectory.appendingPathComponent("fieldcam-scratch-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: scratchRoot) }
        let scratch = try CaptureLibrary(rootURL: scratchRoot)
        let options = CaptureOptions(recordLocation: false, recordOrientation: false, recordSensors: false, videoEnabled: false, preRollSeconds: 0, postRollSeconds: 0)
        let draft = CaptureDraft(
            title: "Scratch photo", createdAt: anchor, kind: .photo, source: .simulated, options: options,
            window: CaptureWindow(start: anchor, shutter: anchor, end: anchor),
            mediaFileName: "photo.jpg", mediaContentType: "image/jpeg", mediaData: photoData,
            thumbnailJPEG: thumbnailBytes, device: device, simulation: SensorSimulator().simulationInfo
        )
        let saved = try scratch.save(draft: draft)
        let savedZip = scratch.zipURL(for: saved)
        let savedThumb = saved.thumbnailFileName.map { scratch.thumbnailsDirectoryURL.appendingPathComponent($0) }
        let existedBefore = fm.fileExists(atPath: savedZip.path) && (savedThumb.map { fm.fileExists(atPath: $0.path) } ?? true)
        try scratch.delete(id: saved.id)
        let removedAfter = !fm.fileExists(atPath: savedZip.path) && !(savedThumb.map { fm.fileExists(atPath: $0.path) } ?? false)
        let reloadedScratch = try CaptureLibrary(rootURL: scratchRoot)
        expect("Delete removes archive, thumbnail and index entry", existedBefore && removedAfter && reloadedScratch.records.isEmpty)
    }

    // --- 7. Export all ---
    let export = try library.exportAll(date: Date())
    let exportData = try Data(contentsOf: export.url)
    let exportEntries = try listZipEntries(exportData)
    let expectedExportPaths = [
        "README.txt", "export_manifest.json", "catalog.csv",
        "captures/\(savedRecords[0].zipFileName)", "captures/\(savedRecords[1].zipFileName)",
        "captures/\(savedRecords[2].zipFileName)", "captures/\(savedRecords[3].zipFileName)",
        "captures/\(savedRecords[4].zipFileName)"
    ]
    expect("Export-all contains catalog and all capture archives", export.captureCount == 5 && Set(exportEntries) == Set(expectedExportPaths), "entries=\(exportEntries.count)")
    expect("Export-all archive size matches result", export.archiveBytes == exportData.count, "bytes=\(exportData.count)")
    let exportManifestData = try readZipMember(zipURL: export.url, member: "export_manifest.json")
    let exportManifest = try DateCoding.decodeJSON(ExportManifest.self, from: exportManifestData)
    expect("Export manifest lists 5 captures and total bytes", exportManifest.captureCount == 5 && exportManifest.totalCaptureZipBytes == savedRecords.reduce(0) { $0 + $1.zipByteSize }, "total=\(exportManifest.totalCaptureZipBytes)")
    let catalog = String(decoding: try readZipMember(zipURL: export.url, member: "catalog.csv"), as: UTF8.self)
    expect("Catalog includes the renamed capture", catalog.contains("Simulated handheld still - renamed") && catalog.contains("captures/"))
    // Embedded capture zips must be byte-identical to the library originals.
    var embeddedMatch = true
    for record in savedRecords {
        let embedded = try readStoredZipMember(zipURL: export.url, member: "captures/\(record.zipFileName)")
        let original = try Data(contentsOf: library.zipURL(for: record))
        if embedded != original { embeddedMatch = false }
    }
    expect("Embedded capture archives are byte-identical to originals", embeddedMatch)
    expect("Last-export timestamps are recorded", library.records.allSatisfy { $0.lastExportedAt != nil })

    let exportReport = ReportExport(
        zipFile: relativeZipPath(export.url, base: outputURL),
        bytes: exportData.count,
        captureCount: export.captureCount,
        entryCount: exportEntries.count,
        entryPaths: exportEntries
    )

    let allPassed = reportChecks.allSatisfy { $0.passed }
    let report = VerificationReport(
        generatedAt: Date(),
        simulatorVersion: SensorSimulator.generatorVersion,
        checks: reportChecks,
        captures: reportCaptures,
        exportAll: exportReport,
        passed: allPassed
    )
    let reportData = try DateCoding.encodeJSON(report, prettyPrinted: true)
    try reportData.write(to: outputURL.appendingPathComponent("verification-report.json"), options: .atomic)

    let passedCount = reportChecks.filter { $0.passed }.count
    print("\n\(passedCount)/\(reportChecks.count) checks passed. Report: \(outputURL.appendingPathComponent("verification-report.json").path)")
    if !allPassed {
        print("One or more checks FAILED.")
        exit(1)
    }
} catch {
    fputs("fieldcam-simtest error: \(error.localizedDescription)\n", stderr)
    exit(1)
}

// MARK: - ZIP access helpers (backed by FieldCamCore.ZipArchiveReader)

func listZipEntries(_ data: Data) throws -> [String] {
    try ZipArchiveReader(data: data).paths
}

func readZipMember(zipURL: URL, member: String) throws -> Data {
    try ZipArchiveReader(url: zipURL).data(for: member)
}

func readStoredZipMember(zipURL: URL, member: String) throws -> Data {
    let reader = try ZipArchiveReader(url: zipURL)
    guard let entry = reader.entry(for: member), entry.method == 0 else {
        throw HarnessError.message("Member \(member) is not stored in the export archive")
    }
    return try reader.data(for: member)
}

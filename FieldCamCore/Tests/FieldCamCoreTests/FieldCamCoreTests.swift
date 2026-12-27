import XCTest
@testable import FieldCamCore

final class FieldCamCoreTests: XCTestCase {
    private let isoAnchor = Date(timeIntervalSince1970: 1_797_760_800) // 2026-12-20T08:40:00Z

    private func makeTempDirectory(_ label: String = "fieldcam-tests") throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeDraft(
        id: UUID = UUID(),
        kind: CaptureKind = .photo,
        options: CaptureOptions = .default,
        samples: CaptureSampleClip = CaptureSampleClip(),
        media: Data = Data("media-bytes".utf8),
        thumbnail: Data? = Data([0xFF, 0xD8, 0xFF, 0xD9]),
        start: Date? = nil,
        end: Date? = nil
    ) -> CaptureDraft {
        let anchor = isoAnchor
        let s = start ?? anchor
        let e = end ?? anchor.addingTimeInterval(2)
        let title = kind == .photo ? "Unit test photo" : "Unit test video"
        return CaptureDraft(
            id: id,
            title: title,
            createdAt: e,
            kind: kind,
            source: .simulated,
            options: options,
            window: CaptureWindow(start: s, shutter: s.addingTimeInterval(1), end: e),
            mediaFileName: kind == .photo ? "photo.jpg" : "video.mp4",
            mediaContentType: kind == .photo ? "image/jpeg" : "video/mp4",
            mediaData: media,
            mediaDurationSeconds: kind == .video ? 2.0 : nil,
            thumbnailJPEG: thumbnail,
            camera: CameraInfo(position: "back", lens: "simulated", zoomFactor: 1, flashMode: "off"),
            device: .simulatedLab,
            simulation: SensorSimulator().simulationInfo,
            samples: samples
        )
    }

    private func altitudeSensorSample(at timestamp: Date, relativeAltitude: Double) -> SensorSample {
        SensorSample(
            timestamp: timestamp,
            userAccelerationXG: 0, userAccelerationYG: 0, userAccelerationZG: 0,
            gravityXG: 0, gravityYG: 0, gravityZG: -1,
            rotationRateXRadS: 0, rotationRateYRadS: 0, rotationRateZRadS: 0,
            magneticFieldXMicrotesla: 0, magneticFieldYMicrotesla: 0, magneticFieldZMicrotesla: 0,
            magneticFieldAccuracy: 0,
            attitudeRollDegrees: 0, attitudePitchDegrees: 0, attitudeYawDegrees: 0,
            pressureHectopascals: 1013.25 - relativeAltitude * 0.1,
            relativeAltitudeMeters: relativeAltitude
        )
    }

    // MARK: Primitives

    func testSHA256Vectors() {
        XCTAssertEqual(SHA256.hexDigest(""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(SHA256.hexDigest("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(
            SHA256.hexDigest("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"),
            "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
        )
    }

    func testCRC32CheckValue() {
        XCTAssertEqual(CRC32.checksum(Data("123456789".utf8)), 0xCBF43926)
        XCTAssertEqual(CRC32.checksum(Data()), 0)
    }

    func testDeflateInflateRoundTrips() throws {
        var cases: [Data] = [
            Data(),
            Data([0]),
            Data("hello".utf8),
            Data("abcabcabcabcabcabcabcabcabc".utf8),
            Data((0..<256).map { UInt8($0) }),
            Data(String(repeating: "FieldCam records GPS, heading and motion samples inside a ZIP archive.\n", count: 400).utf8)
        ]
        // Deterministic pseudo-random payload.
        var x: UInt64 = 0x123456789ABCDEF
        var randomBytes = [UInt8]()
        for _ in 0..<4096 {
            x = x &* 6364136223846793005 &+ 1442695040888963407
            randomBytes.append(UInt8((x >> 33) & 0xFF))
        }
        cases.append(Data(randomBytes))

        for original in cases {
            let compressed = try Deflate.compress(original)
            let restored = try Inflate.decompress(compressed, expectedSize: original.count)
            XCTAssertEqual(restored, original, "round-trip failed for \(original.count) bytes")
        }
    }

    func testInflateRejectsTruncatedStream() throws {
        let compressed = try Deflate.compress(Data(String(repeating: "abc", count: 100).utf8))
        XCTAssertThrowsError(try Inflate.decompress(compressed.prefix(3)))
    }

    // MARK: ZIP

    func testZipRoundTripAcrossMethods() throws {
        let text = Data(String(repeating: "sensor,value\n1,2.5\n", count: 500).utf8)
        let media = Data((0..<3000).map { UInt8(($0 * 13) & 0xFF) })
        let entries = [
            ZipEntry(path: "README.txt", data: text, modificationDate: isoAnchor, compression: .automatic),
            ZipEntry(path: "media/photo.jpg", data: media, modificationDate: isoAnchor, compression: .automatic),
            ZipEntry(path: "data/small.txt", data: Data("tiny".utf8), modificationDate: isoAnchor, compression: .deflate)
        ]
        let archive = try ZipArchiveWriter.archiveData(entries: entries, modificationDate: isoAnchor)
        let reader = try ZipArchiveReader(data: archive)
        XCTAssertEqual(reader.paths, ["README.txt", "media/photo.jpg", "data/small.txt"])
        XCTAssertEqual(try reader.data(for: "README.txt"), text)
        XCTAssertEqual(try reader.data(for: "media/photo.jpg"), media)
        XCTAssertEqual(try reader.data(for: "data/small.txt"), Data("tiny".utf8))

        let textEntry = try XCTUnwrap(reader.entry(for: "README.txt"))
        XCTAssertEqual(textEntry.method, 8, "repetitive text should be deflated")
        XCTAssertLessThan(textEntry.compressedSize, textEntry.uncompressedSize)
        let mediaEntry = try XCTUnwrap(reader.entry(for: "media/photo.jpg"))
        XCTAssertEqual(mediaEntry.method, 0, "JPEG media must be stored, not recompressed")
        let smallEntry = try XCTUnwrap(reader.entry(for: "data/small.txt"))
        XCTAssertEqual(smallEntry.method, 0, "deflate falls back to store when it would grow the entry")

        let extractDir = try makeTempDirectory("extract")
        defer { try? FileManager.default.removeItem(at: extractDir) }
        let files = try reader.extractAll(to: extractDir)
        XCTAssertEqual(files.count, 3)
        XCTAssertEqual(try Data(contentsOf: extractDir.appendingPathComponent("media/photo.jpg")), media)
        XCTAssertThrowsError(try reader.data(for: "missing.txt"))
    }

    func testZipRejectsInvalidAndDuplicatePaths() throws {
        let url = try makeTempDirectory("zip-invalid").appendingPathComponent("a.zip")
        let writer = try ZipArchiveWriter(outputURL: url)
        XCTAssertThrowsError(try writer.addEntry(path: "../escape.txt", data: Data("x".utf8)))
        XCTAssertThrowsError(try writer.addEntry(path: "/absolute.txt", data: Data("x".utf8)))
        _ = try writer.addEntry(path: "ok.txt", data: Data("x".utf8))
        XCTAssertThrowsError(try writer.addEntry(path: "ok.txt", data: Data("y".utf8)))
        _ = try writer.finish()
        XCTAssertThrowsError(try writer.addEntry(path: "late.txt", data: Data("z".utf8)))
    }

    // MARK: Simulator and store

    func testSimulatorDeterminismAndRanges() throws {
        let config = SimulationConfig(scenario: .walk, seed: 42, sampleRateHz: 20)
        let a = SensorSimulator(config: config)
        let b = SensorSimulator(config: config)
        let frames = a.readings(from: 0, to: 5, startDate: isoAnchor)
        XCTAssertEqual(frames.count, 101)
        XCTAssertEqual(frames, b.readings(from: 0, to: 5, startDate: isoAnchor))
        XCTAssertEqual(a.reading(atElapsed: 2.0, startDate: isoAnchor), frames[40])
        XCTAssertEqual(frames[1].timestamp.timeIntervalSince(frames[0].timestamp), 0.05, accuracy: 1e-6)

        var previous = Date.distantPast
        for frame in frames {
            XCTAssertGreaterThan(frame.timestamp, previous)
            previous = frame.timestamp
            let heading = try XCTUnwrap(frame.heading.trueHeading)
            XCTAssertGreaterThanOrEqual(heading, 0)
            XCTAssertLessThan(heading, 360)
            XCTAssertGreaterThan(frame.location.speed, 0)
            XCTAssertLessThan(abs(frame.location.latitude - config.baseLatitude), 0.005)
            XCTAssertLessThan(abs(frame.location.longitude - config.baseLongitude), 0.005)
            let gravityMagnitude = sqrt(pow(frame.sensor.gravityXG, 2) + pow(frame.sensor.gravityYG, 2) + pow(frame.sensor.gravityZG, 2))
            XCTAssertEqual(gravityMagnitude, 1.0, accuracy: 0.001)
            XCTAssertGreaterThan(frame.sensor.magneticFieldMagnitudeMicrotesla, 30)
            XCTAssertLessThan(frame.sensor.magneticFieldMagnitudeMicrotesla, 60)
            XCTAssertNotNil(frame.sensor.pressureHectopascals)
            XCTAssertEqual(frame.orientation.posture, .portrait)
        }

        let otherSeed = SensorSimulator(config: SimulationConfig(scenario: .walk, seed: 43, sampleRateHz: 20))
        XCTAssertNotEqual(otherSeed.reading(index: 20, startDate: isoAnchor), frames[20])
    }

    func testScenarioDifferentiation() throws {
        func meanSpeed(_ scenario: SimulationScenario) -> Double {
            let sim = SensorSimulator(config: SimulationConfig(scenario: scenario, seed: 7, sampleRateHz: 20))
            let frames = sim.readings(from: 0, to: 8, startDate: isoAnchor)
            return frames.map { $0.location.speed }.reduce(0, +) / Double(frames.count)
        }
        let walk = meanSpeed(.walk)
        let drive = meanSpeed(.drive)
        let still = meanSpeed(.still)
        XCTAssertGreaterThan(drive, walk * 5)
        XCTAssertGreaterThan(walk, still * 5)

        let driveFrames = SensorSimulator(config: SimulationConfig(scenario: .drive, seed: 7, sampleRateHz: 20)).readings(from: 0, to: 8, startDate: isoAnchor)
        let stillFrames = SensorSimulator(config: SimulationConfig(scenario: .still, seed: 7, sampleRateHz: 20)).readings(from: 0, to: 8, startDate: isoAnchor)
        let drivePeak = try XCTUnwrap(driveFrames.map { $0.sensor.userAccelerationMagnitudeG }.max())
        let stillPeak = try XCTUnwrap(stillFrames.map { $0.sensor.userAccelerationMagnitudeG }.max())
        XCTAssertGreaterThan(drivePeak, stillPeak * 5)
        // The looping drive path has varying curvature; its sustained mean turn rate is
        // about 0.16 rad/s (roughly 9 degrees per second).
        XCTAssertGreaterThan(driveFrames.map { abs($0.sensor.rotationRateZRadS) }.reduce(0, +) / Double(driveFrames.count), 0.1)
    }

    func testSampleStoreWindowingAndPruning() throws {
        let sim = SensorSimulator(config: SimulationConfig(scenario: .walk, seed: 5, sampleRateHz: 20))
        let frames = sim.readings(from: 0, to: 10, startDate: isoAnchor)
        let store = CaptureSampleStore(retentionSeconds: 3)
        for frame in frames {
            store.ingest(frame.snapshot)
        }
        // Retention keeps only the last 3 seconds (indices 140...200 => 61 samples).
        XCTAssertEqual(store.sensors.count, 61)
        XCTAssertEqual(store.headings.count, 61)
        let clip = store.clip(from: isoAnchor.addingTimeInterval(8.5), to: isoAnchor.addingTimeInterval(9.0))
        XCTAssertEqual(clip.locations.count, 11)
        XCTAssertEqual(clip.sensors.count, 11)
        XCTAssertEqual(clip.orientations.count, 11)
        XCTAssertEqual(clip.headings.count, 11)
        XCTAssertTrue(store.clip(from: isoAnchor.addingTimeInterval(1), to: isoAnchor.addingTimeInterval(2)).sensors.isEmpty)
    }

    func testPostureClassifier() {
        XCTAssertEqual(PostureClassifier.posture(gravityX: 0.0, gravityY: -0.98, gravityZ: -0.2), .portrait)
        XCTAssertEqual(PostureClassifier.posture(gravityX: 0.0, gravityY: 0.98, gravityZ: -0.2), .portraitUpsideDown)
        XCTAssertEqual(PostureClassifier.posture(gravityX: 0.0, gravityY: 0.0, gravityZ: -1.0), .faceUp)
        XCTAssertEqual(PostureClassifier.posture(gravityX: 0.0, gravityY: 0.0, gravityZ: 1.0), .faceDown)
        XCTAssertEqual(PostureClassifier.posture(gravityX: 0.9, gravityY: 0.0, gravityZ: 0.1), .landscapeLeft)
        XCTAssertEqual(PostureClassifier.posture(gravityX: -0.9, gravityY: 0.0, gravityZ: 0.1), .landscapeRight)
    }

    // MARK: Capture builder

    func testBuilderGatesTogglesAndClampsWindow() throws {
        let sim = SensorSimulator(config: SimulationConfig(scenario: .walk, seed: 99, sampleRateHz: 20))
        let anchor = isoAnchor
        // Full 0...6 s data, but the capture window only covers [2, 3] s (21 samples at 20 Hz).
        var clip = sim.sampleClip(from: 0, to: 6, startDate: anchor)
        // Add a duplicate timestamp outside the window with a marker note to make sure it is excluded.
        clip.locations.insert(LocationSample(timestamp: anchor.addingTimeInterval(5.5), latitude: 0, longitude: 0, altitude: 0, horizontalAccuracy: 1, verticalAccuracy: 1, speed: 0, course: 0), at: 0)
        let options = CaptureOptions(recordLocation: false, recordOrientation: true, recordSensors: false, videoEnabled: false, sensorSampleRateHz: 20, preRollSeconds: 0, postRollSeconds: 0)
        let dir = try makeTempDirectory("builder")
        defer { try? FileManager.default.removeItem(at: dir) }
        let zipURL = dir.appendingPathComponent("capture.zip")
        let draft = makeDraft(options: options, samples: clip, start: anchor.addingTimeInterval(2), end: anchor.addingTimeInterval(3))
        let exportedAt = anchor.addingTimeInterval(30)
        let result = try CaptureBuilder.build(draft: draft, zipURL: zipURL, exportedAt: exportedAt)
        let manifest = result.manifest

        XCTAssertEqual(manifest.schemaVersion, 1)
        XCTAssertEqual(manifest.options.videoEnabled, false)
        XCTAssertEqual(manifest.window.durationSeconds, 1.0, accuracy: 1e-9)
        XCTAssertEqual(result.record.sampleCounts.locations, 0)
        XCTAssertEqual(result.record.sampleCounts.sensors, 0)
        XCTAssertEqual(result.record.sampleCounts.headings, 21)
        XCTAssertEqual(result.record.sampleCounts.orientations, 21)
        XCTAssertNil(manifest.summary.location)
        XCTAssertNil(manifest.summary.sensors)
        XCTAssertEqual(manifest.summary.orientation?.headingSampleCount, 21)
        XCTAssertFalse(result.record.hasLocation)
        XCTAssertFalse(result.record.hasSensors)
        XCTAssertTrue(result.record.hasOrientation)

        let roles = manifest.files.map { $0.role }
        XCTAssertEqual(roles, ["metadata", "media", "thumbnail", "orientation-json", "orientation-csv", "heading-csv"])
        XCTAssertEqual(manifest.media.sha256, SHA256.hexDigest(draft.mediaData))
        XCTAssertEqual(manifest.thumbnail?.path, "thumbnail.jpg")
        XCTAssertEqual(result.record.thumbnailFileName, "\(draft.id.uuidString).jpg")
        XCTAssertNotNil(manifest.simulation)
        XCTAssertEqual(manifest.simulation?.scenario, .walk)

        let reader = try ZipArchiveReader(url: zipURL)
        XCTAssertEqual(Set(reader.paths), Set(["README.txt", "manifest.json", "metadata.json", "media/photo.jpg", "thumbnail.jpg", "data/orientation.json", "data/orientation.csv", "data/heading.csv"]))
        let decoded = try DateCoding.decodeJSON(CaptureManifest.self, from: try reader.data(for: "manifest.json"))
        XCTAssertEqual(decoded, manifest)
        let metadata = try DateCoding.decodeJSON(CaptureMetadata.self, from: try reader.data(for: "metadata.json"))
        XCTAssertEqual(metadata.schemaVersion, 1)
        XCTAssertEqual(metadata.app, CaptureMetadataApp(name: draft.device.appName, id: draft.device.appId, version: draft.device.appVersion, build: draft.device.appBuild))
        XCTAssertEqual(metadata.zip.id, draft.id)
        XCTAssertEqual(metadata.zip.fileName, "capture.zip")
        XCTAssertEqual(metadata.zip.capturedAt, draft.createdAt)
        XCTAssertEqual(metadata.zip.exportedAt, exportedAt)
        for file in manifest.files {
            let member = try reader.data(for: file.path)
            XCTAssertEqual(SHA256.hexDigest(member), file.sha256)
            XCTAssertEqual(member.count, file.byteSize)
        }
        let orientation = try DateCoding.decodeJSON(OrientationDataDocument.self, from: try reader.data(for: "data/orientation.json"))
        XCTAssertEqual(orientation.orientationSamples.count, 21)
        XCTAssertEqual(orientation.headingSamples.count, 21)
        XCTAssertTrue(orientation.orientationSamples.allSatisfy { $0.timestamp >= anchor.addingTimeInterval(2) && $0.timestamp <= anchor.addingTimeInterval(3) })
        XCTAssertFalse(String(decoding: try reader.data(for: "README.txt"), as: UTF8.self).isEmpty)
    }

    func testBuilderStoresVideoAndAllData() throws {
        let sim = SensorSimulator(config: SimulationConfig(scenario: .drive, seed: 123, sampleRateHz: 20))
        let anchor = isoAnchor
        let clip = sim.sampleClip(from: 0, to: 4, startDate: anchor)
        let options = CaptureOptions(recordLocation: true, recordOrientation: true, recordSensors: true, videoEnabled: true, sensorSampleRateHz: 20, preRollSeconds: 0, postRollSeconds: 0)
        let dir = try makeTempDirectory("builder-video")
        defer { try? FileManager.default.removeItem(at: dir) }
        let zipURL = dir.appendingPathComponent("video.zip")
        let draft = CaptureDraft(
            title: "Drive video",
            createdAt: anchor.addingTimeInterval(4),
            kind: .video,
            source: .simulated,
            options: options,
            window: CaptureWindow(start: anchor, shutter: anchor, end: anchor.addingTimeInterval(4)),
            mediaFileName: "video.mp4",
            mediaContentType: "video/mp4",
            mediaData: Data("INVALID-MP4-PLACEHOLDER".utf8),
            mediaDurationSeconds: 4.0,
            thumbnailJPEG: Data([0xFF, 0xD8, 0xFF, 0xD9]),
            camera: CameraInfo(position: "back", lens: "simulated", zoomFactor: 1, flashMode: "off"),
            device: .simulatedLab,
            simulation: sim.simulationInfo,
            samples: clip
        )
        let result = try CaptureBuilder.build(draft: draft, zipURL: zipURL)
        XCTAssertEqual(result.manifest.kind, .video)
        XCTAssertEqual(result.manifest.options.videoEnabled, true)
        XCTAssertEqual(result.record.sampleCounts.sensors, 81)
        XCTAssertEqual(result.manifest.summary.sensors?.sampleCount, 81)
        XCTAssertEqual(result.manifest.summary.sensors?.effectiveSampleRateHz ?? 0, 20.0, accuracy: 0.01)
        XCTAssertEqual(result.manifest.summary.location?.sampleCount, 81)
        XCTAssertEqual(result.manifest.files.map { $0.role }, ["metadata", "media", "thumbnail", "location-json", "location-csv", "location-geojson", "orientation-json", "orientation-csv", "heading-csv", "sensors-json", "sensors-csv", "sensors-summary"])
        let reader = try ZipArchiveReader(url: zipURL)
        XCTAssertEqual(reader.entry(for: "media/video.mp4")?.method, 0)
        XCTAssertEqual(reader.entry(for: "data/sensors.csv")?.method, 8)
        let csv = String(decoding: try reader.data(for: "data/sensors.csv"), as: UTF8.self)
        XCTAssertEqual(csv.split(separator: "\n").count, 82)
        XCTAssertTrue(csv.hasPrefix("timestamp_iso,timestamp_unix,elapsed_s,"))
        let geo = try JSONSerialization.jsonObject(with: try reader.data(for: "data/location.geojson")) as? [String: Any]
        XCTAssertEqual(geo?["type"] as? String, "FeatureCollection")
        XCTAssertEqual((geo?["features"] as? [[String: Any]])?.count, 82) // 1 track + 81 points
    }

    func testBuilderAllTogglesOffAndValidation() throws {
        let dir = try makeTempDirectory("minimal")
        defer { try? FileManager.default.removeItem(at: dir) }
        let zipURL = dir.appendingPathComponent("minimal.zip")
        let options = CaptureOptions(recordLocation: false, recordOrientation: false, recordSensors: false, videoEnabled: false, preRollSeconds: 0, postRollSeconds: 0)
        let draft = makeDraft(options: options, samples: CaptureSampleClip(), media: Data("photo".utf8), thumbnail: nil, start: isoAnchor, end: isoAnchor)
        let result = try CaptureBuilder.build(draft: draft, zipURL: zipURL)
        XCTAssertEqual(result.manifest.files.map { $0.role }, ["metadata", "media"])
        let reader = try ZipArchiveReader(url: zipURL)
        XCTAssertEqual(Set(reader.paths), Set(["README.txt", "manifest.json", "metadata.json", "media/photo.jpg"]))
        XCTAssertNil(result.record.thumbnailFileName)
        XCTAssertNil(result.manifest.summary.location)
        XCTAssertNil(result.manifest.summary.orientation)
        XCTAssertNil(result.manifest.summary.sensors)

        var empty = draft
        empty.mediaData = Data()
        XCTAssertThrowsError(try CaptureBuilder.build(draft: empty, zipURL: dir.appendingPathComponent("empty.zip")))
        var badName = draft
        badName.mediaFileName = "../escape.jpg"
        XCTAssertThrowsError(try CaptureBuilder.build(draft: badName, zipURL: dir.appendingPathComponent("bad.zip")))
    }

    func testBuilderStreamsFileMediaAndTelemetry() throws {
        let sim = SensorSimulator(config: SimulationConfig(scenario: .walk, seed: 42, sampleRateHz: 20))
        let anchor = isoAnchor
        var clip = sim.sampleClip(from: 0, to: 6, startDate: anchor)
        clip.estimatedVelocitySamples = (0..<4).map { i in
            EstimatedVelocitySample(
                timestamp: anchor.addingTimeInterval(0.7 + Double(i)),
                speedMetersPerSecond: 1.8 + 0.1 * Double(i),
                source: .coreMotionPedometer,
                quality: .coarse,
                steps: 10 + i * 2,
                distanceMeters: 1.5 + Double(i),
                stepFrequencyHz: 1.8
            )
        }
        let options = CaptureOptions(recordLocation: true, recordOrientation: true, recordSensors: true, videoEnabled: true, sensorSampleRateHz: 20, preRollSeconds: 1.5, postRollSeconds: 0.35)
        let dir = try makeTempDirectory("streaming-builder")
        defer { try? FileManager.default.removeItem(at: dir) }
        let media = Data((0..<200_000).map { UInt8(($0 * 31 + 7) & 0xFF) })
        let mediaURL = dir.appendingPathComponent("source.mp4")
        try media.write(to: mediaURL)

        var streamDraft = makeDraft(
            kind: .video, options: options, samples: clip, media: media,
            start: anchor.addingTimeInterval(0.5), end: anchor.addingTimeInterval(4.35)
        )
        let legacyDraft = streamDraft
        let telemetryDir = dir.appendingPathComponent("telemetry", isDirectory: true)
        let recorder = try CaptureTelemetryRecorder(directoryURL: telemetryDir, id: streamDraft.id)
        recorder.append(clip)
        let telemetryLog = try recorder.finish()
        XCTAssertEqual(telemetryLog.allFileURLs.filter { FileManager.default.fileExists(atPath: $0.path) }.count, 5)

        streamDraft.mediaData = Data()
        streamDraft.mediaFileURL = mediaURL
        streamDraft.telemetryLog = telemetryLog
        streamDraft.samples = CaptureSampleClip()

        let legacyZip = dir.appendingPathComponent("legacy.zip")
        let streamZip = dir.appendingPathComponent("stream.zip")
        let legacy = try CaptureBuilder.build(draft: legacyDraft, zipURL: legacyZip)
        let streamed = try CaptureBuilder.build(draft: streamDraft, zipURL: streamZip)

        let streamedLocation = try XCTUnwrap(streamed.manifest.summary.location)
        let legacyLocation = try XCTUnwrap(legacy.manifest.summary.location)
        XCTAssertEqual(streamedLocation.sampleCount, legacyLocation.sampleCount)
        XCTAssertEqual(streamedLocation.minLatitude, legacyLocation.minLatitude)
        XCTAssertEqual(streamedLocation.maxLatitude, legacyLocation.maxLatitude)
        XCTAssertEqual(streamedLocation.minLongitude, legacyLocation.minLongitude)
        XCTAssertEqual(streamedLocation.maxLongitude, legacyLocation.maxLongitude)
        XCTAssertEqual(streamedLocation.distanceMeters, legacyLocation.distanceMeters, accuracy: 1e-9)
        XCTAssertEqual(streamedLocation.maxSpeedMetersPerSecond, legacyLocation.maxSpeedMetersPerSecond)
        XCTAssertEqual(streamedLocation.meanSpeedMetersPerSecond, legacyLocation.meanSpeedMetersPerSecond, accuracy: 1e-12)
        XCTAssertEqual(streamedLocation.start.latitude, legacyLocation.start.latitude)
        XCTAssertEqual(streamedLocation.start.longitude, legacyLocation.start.longitude)
        XCTAssertEqual(streamedLocation.end.latitude, legacyLocation.end.latitude)
        XCTAssertEqual(streamedLocation.end.longitude, legacyLocation.end.longitude)
        XCTAssertEqual(streamedLocation.start.timestamp.timeIntervalSince1970, legacyLocation.start.timestamp.timeIntervalSince1970, accuracy: 1e-6)
        XCTAssertEqual(streamedLocation.end.timestamp.timeIntervalSince1970, legacyLocation.end.timestamp.timeIntervalSince1970, accuracy: 1e-6)
        XCTAssertEqual(streamed.manifest.summary.orientation, legacy.manifest.summary.orientation, "orientation summary")
        XCTAssertEqual(streamed.manifest.summary.sensors, legacy.manifest.summary.sensors, "sensor summary")
        XCTAssertEqual(streamed.manifest.summary.estimatedVelocity, legacy.manifest.summary.estimatedVelocity, "estimated velocity summary")
        XCTAssertEqual(streamed.record.sampleCounts, legacy.record.sampleCounts)
        XCTAssertEqual(streamed.record.sampleCounts.estimatedVelocities, 4)
        XCTAssertEqual(streamed.record.sampleCounts.locations, 78)
        XCTAssertEqual(streamed.manifest.files.map { $0.role }, legacy.manifest.files.map { $0.role })
        XCTAssertEqual(streamed.manifest.media, legacy.manifest.media)
        XCTAssertEqual(streamed.manifest.media.sha256, SHA256.hexDigest(media))
        XCTAssertEqual(streamed.manifest.media.byteSize, media.count)

        let oldReader = try ZipArchiveReader(url: legacyZip)
        let newReader = try ZipArchiveReader(url: streamZip)
        let oldFiles = Dictionary(uniqueKeysWithValues: legacy.manifest.files.map { ($0.path, $0) })
        for file in streamed.manifest.files {
            let reference = try XCTUnwrap(oldFiles[file.path])
            switch file.path {
            case "metadata.json":
                continue
            case "data/location.json", "data/orientation.json", "data/sensors.json", "data/location.geojson", "data/estimated_velocity.json":
                continue
            default:
                XCTAssertEqual(file.sha256, reference.sha256, "streamed sidecar differs: \(file.path)")
                XCTAssertEqual(file.byteSize, reference.byteSize, "streamed sidecar size differs: \(file.path)")
            }
        }

        let locationA = try DateCoding.decodeJSON(LocationDataDocument.self, from: try oldReader.data(for: "data/location.json"))
        let locationB = try DateCoding.decodeJSON(LocationDataDocument.self, from: try newReader.data(for: "data/location.json"))
        XCTAssertEqual(locationB, locationA)
        let orientationA = try DateCoding.decodeJSON(OrientationDataDocument.self, from: try oldReader.data(for: "data/orientation.json"))
        let orientationB = try DateCoding.decodeJSON(OrientationDataDocument.self, from: try newReader.data(for: "data/orientation.json"))
        XCTAssertEqual(orientationB, orientationA)
        let sensorsA = try DateCoding.decodeJSON(SensorDataDocument.self, from: try oldReader.data(for: "data/sensors.json"))
        let sensorsB = try DateCoding.decodeJSON(SensorDataDocument.self, from: try newReader.data(for: "data/sensors.json"))
        XCTAssertEqual(sensorsB, sensorsA)

        let geoA = try XCTUnwrap(JSONSerialization.jsonObject(with: try oldReader.data(for: "data/location.geojson")) as? [String: Any])
        let geoB = try XCTUnwrap(JSONSerialization.jsonObject(with: try newReader.data(for: "data/location.geojson")) as? [String: Any])
        let featuresA = try XCTUnwrap(geoA["features"] as? [[String: Any]])
        let featuresB = try XCTUnwrap(geoB["features"] as? [[String: Any]])
        XCTAssertEqual(featuresB.count, featuresA.count)
        func trackCoordinates(_ features: [[String: Any]]) -> [[Double]]? {
            guard let track = features.first(where: { ($0["geometry"] as? [String: Any])?["type"] as? String == "LineString" }) else { return nil }
            return (track["geometry"] as? [String: Any])?["coordinates"] as? [[Double]]
        }
        XCTAssertEqual(trackCoordinates(featuresB), trackCoordinates(featuresA))
        func pointJSON(_ features: [[String: Any]]) throws -> Set<String> {
            let points = features.filter { ($0["geometry"] as? [String: Any])?["type"] as? String == "Point" }
            let data = try points.map { try JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
            return Set(data.map { String(decoding: $0, as: UTF8.self) })
        }
        XCTAssertEqual(try pointJSON(featuresB), try pointJSON(featuresA))

        // Streaming must not rely on any in-memory sample arrays.
        XCTAssertTrue(streamDraft.samples.locations.isEmpty)
    }

    func testZip64WriterAndStreamingFileEntryRoundTrip() throws {
        let dir = try makeTempDirectory("zip64")
        defer { try? FileManager.default.removeItem(at: dir) }
        var state: UInt64 = 0x123456789ABCDEF
        var payload = Data()
        for _ in 0..<300_000 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            payload.append(UInt8((state >> 33) & 0xFF))
        }
        let fileURL = dir.appendingPathComponent("payload.bin")
        try payload.write(to: fileURL)
        let digest = try FileDigestReader.compute(fileURL: fileURL)
        XCTAssertEqual(digest.byteSize, payload.count)
        XCTAssertEqual(digest.crc32, CRC32.checksum(payload))
        XCTAssertEqual(digest.sha256, SHA256.hexDigest(payload))

        let zipURL = dir.appendingPathComponent("zip64.zip")
        let writer = try ZipArchiveWriter(outputURL: zipURL, forceZip64: true)
        let text = Data("zip64 streaming round trip".utf8)
        _ = try writer.addEntry(path: "small.txt", data: text)
        let fileInfo = try writer.addEntry(path: "media/payload.bin", fileURL: fileURL, compression: .store, digest: digest)
        XCTAssertEqual(fileInfo.method, 0)
        XCTAssertEqual(fileInfo.uncompressedSize, payload.count)
        XCTAssertEqual(fileInfo.compressedSize, payload.count)
        let summary = try writer.finish()
        XCTAssertEqual(summary.entryCount, 2)

        let raw = try Data(contentsOf: zipURL)
        XCTAssertNotNil(raw.range(of: Data([0x50, 0x4B, 0x06, 0x06]))) // ZIP64 end-of-central-directory
        XCTAssertNotNil(raw.range(of: Data([0x50, 0x4B, 0x06, 0x07]))) // ZIP64 locator
        let reader = try ZipArchiveReader(url: zipURL)
        // The ZIP64 local extra field must follow the filename in the local header.
        let smallEntry = try XCTUnwrap(reader.entry(for: "small.txt"))
        let localNameStart = smallEntry.localHeaderOffset + 30
        let localName = raw.subdata(in: localNameStart..<(localNameStart + "small.txt".utf8.count))
        XCTAssertEqual(String(decoding: localName, as: UTF8.self), "small.txt")
        let payloadEntry = try XCTUnwrap(reader.entry(for: "media/payload.bin"))
        let payloadNameStart = payloadEntry.localHeaderOffset + 30
        XCTAssertEqual(String(decoding: raw.subdata(in: payloadNameStart..<(payloadNameStart + "media/payload.bin".utf8.count)), as: UTF8.self), "media/payload.bin")
        XCTAssertEqual(try reader.data(for: "small.txt"), text)
        XCTAssertEqual(try reader.data(for: "media/payload.bin"), payload)
        let extract = try makeTempDirectory("zip64-extract")
        defer { try? FileManager.default.removeItem(at: extract) }
        _ = try reader.extractAll(to: extract)
        XCTAssertEqual(try Data(contentsOf: extract.appendingPathComponent("media/payload.bin")), payload)
    }

    func testCaptureBuildReportsMonotonicProgress() throws {
        let directory = try makeTempDirectory("build-progress")
        defer { try? FileManager.default.removeItem(at: directory) }
        let draft = makeDraft(options: .default, samples: CaptureSampleClip())
        var values: [Double] = []
        _ = try CaptureBuilder.build(
            draft: draft, zipURL: directory.appendingPathComponent("progress.zip"),
            progress: { values.append($0) }
        )
        XCTAssertFalse(values.isEmpty)
        XCTAssertEqual(values.first ?? -1, 0.02, accuracy: 1e-12)
        XCTAssertEqual(values.last ?? -1, 1, accuracy: 1e-12)
        XCTAssertTrue(zip(values, values.dropFirst()).allSatisfy { $0 <= $1 }, "progress must be monotonic")
        XCTAssertTrue(values.contains { $0 > 0.3 && $0 < 1 }, "entry writes should report intermediate progress")
    }

    func testDeviceInfoDecodesLegacyManifestWithoutAppIdentity() throws {
        let legacyJSON = "{\"model\":\"iPhone\",\"systemName\":\"iOS\",\"systemVersion\":\"18.5\",\"appVersion\":\"1.0.0\",\"appBuild\":\"1\",\"localeIdentifier\":\"en_US\",\"timeZoneIdentifier\":\"UTC\"}"
        let decoded = try DateCoding.decodeJSON(DeviceInfo.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.model, "iPhone")
        XCTAssertEqual(decoded.appName, "FieldCam")
        XCTAssertEqual(decoded.appId, "com.fieldcam.app")
        XCTAssertEqual(decoded.appVersion, "1.0.0")
        XCTAssertEqual(decoded.appBuild, "1")
    }

    // MARK: Library

    func testLibraryLifecycleAndExportAll() throws {
        let root = try makeTempDirectory("library")
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try CaptureLibrary(rootURL: root)
        XCTAssertTrue(library.records.isEmpty)
        XCTAssertThrowsError(try library.exportAll())

        let sim = SensorSimulator(config: SimulationConfig(scenario: .walk, seed: 11, sampleRateHz: 20))
        let clip = sim.sampleClip(from: 0, to: 2, startDate: isoAnchor)

        let photoDraft = makeDraft(options: .default, samples: clip)
        let photo = try library.save(draft: photoDraft)
        XCTAssertTrue(FileManager.default.fileExists(atPath: library.zipURL(for: photo).path))
        XCTAssertNotNil(library.thumbnailURL(for: photo))
        XCTAssertEqual(photo.title, "Unit test photo")

        let videoDraft = CaptureDraft(
            id: UUID(), title: "Unit test video, with comma", createdAt: isoAnchor.addingTimeInterval(10),
            kind: .video, source: .device,
            options: CaptureOptions(recordLocation: true, recordOrientation: false, recordSensors: false, videoEnabled: true, preRollSeconds: 0, postRollSeconds: 0),
            window: CaptureWindow(start: isoAnchor, shutter: isoAnchor, end: isoAnchor.addingTimeInterval(2)),
            mediaFileName: "video.mp4", mediaContentType: "video/mp4", mediaData: Data("video-bytes".utf8),
            mediaDurationSeconds: 2.0, thumbnailJPEG: nil, camera: nil, device: .simulatedLab, simulation: nil, samples: clip
        )
        let video = try library.save(draft: videoDraft)
        XCTAssertEqual(library.pendingCaptureCount, 0, "successful saves must clear pending staging")
        XCTAssertEqual(library.records.map { $0.id }, [video.id, photo.id], "newest first")
        XCTAssertEqual(video.sampleCounts.locations, 41)
        XCTAssertEqual(video.sampleCounts.sensors, 0)
        XCTAssertEqual(video.sampleCounts.headings, 0)
        XCTAssertEqual(library.totalZipBytes, photo.zipByteSize + video.zipByteSize)

        XCTAssertEqual(try library.rename(id: photo.id, title: "  Renamed photo  ").title, "Renamed photo")
        XCTAssertThrowsError(try library.rename(id: photo.id, title: "   "))
        XCTAssertThrowsError(try library.rename(id: UUID(), title: "Missing"))
        let photosDate = Date(timeIntervalSince1970: 1_800_000_000)
        try library.markExportedToPhotos(id: video.id, date: photosDate)
        XCTAssertEqual(library.record(withID: video.id)?.exportedToPhotosAt, photosDate)

        let reopened = try CaptureLibrary(rootURL: root)
        XCTAssertEqual(reopened.records.count, 2)
        XCTAssertEqual(reopened.record(withID: photo.id)?.title, "Renamed photo")
        XCTAssertEqual(reopened.record(withID: video.id)?.exportedToPhotosAt, photosDate)

        let exportDate = Date(timeIntervalSince1970: 1_800_000_100)
        let export = try reopened.exportAll(date: exportDate)
        XCTAssertEqual(export.captureCount, 2)
        XCTAssertTrue(export.omittedCaptureIDs.isEmpty)
        XCTAssertTrue(export.url.lastPathComponent.hasPrefix("FieldCam-Export-"))
        XCTAssertTrue(export.url.lastPathComponent.hasSuffix(".zip"))
        let exportData = try Data(contentsOf: export.url)
        XCTAssertEqual(export.archiveBytes, exportData.count)

        let reader = try ZipArchiveReader(data: exportData)
        XCTAssertEqual(Set(reader.paths), Set(["README.txt", "export_manifest.json", "catalog.csv", "captures/\(photo.zipFileName)", "captures/\(video.zipFileName)"]))
        let manifest = try DateCoding.decodeJSON(ExportManifest.self, from: try reader.data(for: "export_manifest.json"))
        XCTAssertEqual(manifest.exportedAt, exportDate)
        XCTAssertEqual(manifest.captureCount, 2)
        XCTAssertEqual(manifest.totalCaptureZipBytes, photo.zipByteSize + video.zipByteSize)
        XCTAssertEqual(Set(manifest.captures.map { $0.id }), Set([photo.id, video.id]))
        let catalog = String(decoding: try reader.data(for: "catalog.csv"), as: UTF8.self)
        XCTAssertTrue(catalog.contains("\"Unit test video, with comma\""))
        XCTAssertTrue(catalog.contains("Renamed photo"))
        XCTAssertEqual(catalog.split(separator: "\n").count, 3)

        for record in [photo, video] {
            let embedded = try reader.data(for: "captures/\(record.zipFileName)")
            let original = try Data(contentsOf: reopened.zipURL(for: record))
            XCTAssertEqual(embedded, original)
            XCTAssertEqual(reopened.record(withID: record.id)?.lastExportedAt, exportDate)
        }


        // A selected export contains only the chosen capture and keeps the same catalog format.
        let selectedDate = Date(timeIntervalSince1970: 1_800_000_200)
        let selectedExport = try reopened.exportSelection([video.id], date: selectedDate)
        XCTAssertEqual(selectedExport.captureCount, 1)
        XCTAssertTrue(selectedExport.omittedCaptureIDs.isEmpty)
        let selectedReader = try ZipArchiveReader(data: try Data(contentsOf: selectedExport.url))
        XCTAssertEqual(Set(selectedReader.paths), Set(["README.txt", "export_manifest.json", "catalog.csv", "captures/\(video.zipFileName)"]))
        let selectedManifest = try DateCoding.decodeJSON(ExportManifest.self, from: try selectedReader.data(for: "export_manifest.json"))
        XCTAssertEqual(selectedManifest.captureCount, 1)
        XCTAssertEqual(selectedManifest.captures.map { $0.id }, [video.id])
        XCTAssertEqual(reopened.record(withID: video.id)?.lastExportedAt, selectedDate)
        XCTAssertEqual(reopened.record(withID: photo.id)?.lastExportedAt, exportDate)

        // Optional password protection: standard unzip must accept the password and verify CRCs.
        let protectedDate = Date(timeIntervalSince1970: 1_800_000_300)
        let protectedExport = try reopened.exportSelection([photo.id, video.id], date: protectedDate, password: "FieldCam unit test 123")
        let protectedData = try Data(contentsOf: protectedExport.url)
        XCTAssertEqual(protectedExport.archiveBytes, protectedData.count)
        XCTAssertEqual(protectedExport.captureCount, 2)
        let protectedReader = try ZipArchiveReader(data: protectedData)
        XCTAssertThrowsError(try protectedReader.data(for: "README.txt"))
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-t", "-P", "FieldCam unit test 123", protectedExport.url.path]
        let unzipOutput = Pipe()
        unzip.standardOutput = unzipOutput
        unzip.standardError = unzipOutput
        try unzip.run()
        let unzipText = String(decoding: unzipOutput.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        unzip.waitUntilExit()
        XCTAssertEqual(unzip.terminationStatus, 0, unzipText)
        XCTAssertEqual(reopened.record(withID: photo.id)?.lastExportedAt, protectedDate)

        // The exported archive can be extracted and each embedded capture opened and verified.
        let extraction = try makeTempDirectory("export-extract")
        defer { try? FileManager.default.removeItem(at: extraction) }
        _ = try reader.extractAll(to: extraction)
        let embeddedPhoto = try ZipArchiveReader(url: extraction.appendingPathComponent("captures/\(photo.zipFileName)"))
        let manifestPhoto = try DateCoding.decodeJSON(CaptureManifest.self, from: try embeddedPhoto.data(for: "manifest.json"))
        XCTAssertEqual(manifestPhoto.id, photo.id)
        XCTAssertEqual(manifestPhoto.files.count, 12)

        // Deleting removes files and index entries.
        try reopened.delete(id: photo.id)
        XCTAssertNil(reopened.record(withID: photo.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: reopened.zipURL(for: photo).path))
        XCTAssertEqual(try CaptureLibrary(rootURL: root).records.map { $0.id }, [video.id])
    }

    func testPendingCaptureRecoversAfterInterruptedPackaging() throws {
        let root = try makeTempDirectory("pending-recovery-root")
        let source = try makeTempDirectory("pending-recovery-source")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: source)
        }
        let id = UUID()
        let mediaURL = source.appendingPathComponent("clip.mov")
        try Data("video-bytes".utf8).write(to: mediaURL)

        let telemetryURL = source.appendingPathComponent("telemetry", isDirectory: true)
        let recorder = try CaptureTelemetryRecorder(directoryURL: telemetryURL, id: id)
        recorder.append(location: LocationSample(
            timestamp: isoAnchor, latitude: 10.7769, longitude: 106.7009, altitude: 12,
            horizontalAccuracy: 5, verticalAccuracy: 4, speed: 1.2, course: 90
        ))
        recorder.append(sensor: altitudeSensorSample(at: isoAnchor, relativeAltitude: 0))
        let telemetry = try recorder.finish()

        let depthURL = source.appendingPathComponent("depth", isDirectory: true)
        let depthWriter = try DepthFrameWriter(
            directoryURL: depthURL, width: 2, height: 2,
            accuracy: "absolute", quality: "high", isFiltered: false, intrinsics: nil
        )
        try depthWriter.append(timestamp: isoAnchor, depthMillimetres: [1000, 2000, 3000, 4000])
        let depth = try depthWriter.finish()

        let draft = CaptureDraft(
            id: id, title: "Recovered capture", createdAt: isoAnchor,
            kind: .video, source: .device,
            options: CaptureOptions(
                recordLocation: true, recordOrientation: false, recordSensors: true, videoEnabled: true,
                sensorSampleRateHz: 20, preRollSeconds: 0, postRollSeconds: 0, recordLiDARDepth: true
            ),
            window: CaptureWindow(start: isoAnchor, shutter: isoAnchor, end: isoAnchor.addingTimeInterval(1)),
            mediaFileName: "clip.mov", mediaContentType: "video/quicktime",
            mediaData: Data(), mediaFileURL: mediaURL, telemetryLog: telemetry,
            mediaDurationSeconds: 1, mediaPixelWidth: 1080, mediaPixelHeight: 1920,
            thumbnailJPEG: Data([0xFF, 0xD8, 0xFF, 0xD9]), camera: nil, device: .simulatedLab,
            simulation: nil, notes: nil, samples: CaptureSampleClip(), depthRecording: depth
        )

        let library = try CaptureLibrary(rootURL: root)
        let pendingURL = library.pendingDirectoryURL.appendingPathComponent(id.uuidString, isDirectory: true)
        try PendingCaptureStaging.stage(draft: draft, directoryURL: pendingURL)
        XCTAssertEqual(library.pendingCaptureCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: pendingURL.appendingPathComponent("pending.json").path))
        // A duplicate save for the same UUID must never replace the existing recoverable snapshot.
        XCTAssertThrowsError(try PendingCaptureStaging.stage(draft: draft, directoryURL: pendingURL)) { error in
            XCTAssertEqual(error as? PendingCaptureStagingError, .pendingAlreadyExists)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: pendingURL.appendingPathComponent("pending.json").path))
        let backupRoot = try makeTempDirectory("pending-recovery-backup")
        defer { try? FileManager.default.removeItem(at: backupRoot) }
        let pendingBackup = backupRoot.appendingPathComponent("snapshot", isDirectory: true)
        try FileManager.default.copyItem(at: pendingURL, to: pendingBackup)
        // Simulate the OS having removed the original temp sources after a crash; the hard links stay.
        try FileManager.default.removeItem(at: source)

        let reopened = try CaptureLibrary(rootURL: root)
        XCTAssertTrue(reopened.records.isEmpty)
        let report = reopened.recoverPendingCaptures()
        XCTAssertEqual(report.recoveredCaptureIDs, [id])
        XCTAssertTrue(report.failedCaptureIDs.isEmpty)
        XCTAssertEqual(reopened.records.count, 1)
        let record = try XCTUnwrap(reopened.record(withID: id))
        XCTAssertEqual(record.title, "Recovered capture")
        XCTAssertEqual(record.zipFileName, "\(id.uuidString).zip")
        XCTAssertEqual(reopened.pendingCaptureCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pendingURL.path))

        let reader = try ZipArchiveReader(url: reopened.zipURL(for: record))
        let manifest = try DateCoding.decodeJSON(CaptureManifest.self, from: try reader.data(for: "manifest.json"))
        XCTAssertEqual(manifest.id, id)
        XCTAssertEqual(try reader.data(for: "media/clip.mov"), Data("video-bytes".utf8))
        XCTAssertTrue(reader.contains(DepthRecordingInput.frameDataPath))
        XCTAssertEqual(try reader.data(for: DepthRecordingInput.frameDataPath).count, 8)
        XCTAssertNotNil(reopened.thumbnailURL(forID: id))

        // A second launch/recovery is a no-op and never creates a duplicate record.
        let again = try CaptureLibrary(rootURL: root)
        XCTAssertEqual(again.records.count, 1)
        XCTAssertEqual(again.pendingCaptureCount, 0)
        let second = again.recoverPendingCaptures()
        XCTAssertEqual(second.recoveredCount, 0)
        XCTAssertEqual(again.records.count, 1)

        let fm = FileManager.default
        // A restored pending snapshot is cleared only when the committed archive validates.
        try fm.copyItem(at: pendingBackup, to: pendingURL)
        let validReport = reopened.recoverPendingCaptures()
        XCTAssertEqual(validReport.clearedCaptureIDs, [id])
        XCTAssertEqual(validReport.recoveredCaptureIDs, [])
        XCTAssertEqual(reopened.records.count, 1)
        XCTAssertEqual(reopened.pendingCaptureCount, 0)

        // The index record and a file at the ZIP path are not enough: a corrupt archive must be
        // rebuilt from the staged snapshot, never allowed to erase that snapshot.
        let zipURL = reopened.zipURL(for: record)
        let originalZip = try Data(contentsOf: zipURL)
        try Data(originalZip.prefix(32)).write(to: zipURL, options: .atomic)
        try fm.copyItem(at: pendingBackup, to: pendingURL)
        let repaired = reopened.recoverPendingCaptures()
        XCTAssertEqual(repaired.recoveredCaptureIDs, [id])
        XCTAssertEqual(repaired.failedCaptureIDs, [])
        XCTAssertEqual(reopened.records.count, 1)
        XCTAssertEqual(reopened.pendingCaptureCount, 0)
        let repairedReader = try ZipArchiveReader(url: zipURL)
        let repairedManifest = try DateCoding.decodeJSON(CaptureManifest.self, from: try repairedReader.data(for: "manifest.json"))
        XCTAssertEqual(repairedManifest.id, id)
        XCTAssertEqual(try repairedReader.data(for: "media/clip.mov"), Data("video-bytes".utf8))
        XCTAssertEqual(try repairedReader.data(for: DepthRecordingInput.frameDataPath).count, 8)
    }

    func testPendingTelemetryFilesFollowCaptureIDAndRecoverLegacyNames() throws {
        let root = try makeTempDirectory("telemetry-id-library")
        let source = try makeTempDirectory("telemetry-id-source")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: source)
        }
        let fm = FileManager.default
        let anchor = isoAnchor
        let options = CaptureOptions(
            recordLocation: true, recordOrientation: false, recordSensors: true, videoEnabled: true,
            sensorSampleRateHz: 20, preRollSeconds: 0, postRollSeconds: 0
        )
        let location = LocationSample(
            timestamp: anchor, latitude: 10.7769, longitude: 106.7009, altitude: 12,
            horizontalAccuracy: 5, verticalAccuracy: 4, speed: 1.2, course: 90
        )
        let library = try CaptureLibrary(rootURL: root)

        // The app's live recorder uses its own UUID; drafting the capture later uses a different
        // ID. Staging must still make the files readable under the capture-ID URLs.
        let captureID = UUID()
        let recorderID = UUID()
        XCTAssertNotEqual(captureID, recorderID)
        let recorder = try CaptureTelemetryRecorder(directoryURL: source.appendingPathComponent("telemetry", isDirectory: true), id: recorderID)
        recorder.append(location: location)
        recorder.append(sensor: altitudeSensorSample(at: anchor, relativeAltitude: 0))
        var draft = makeDraft(id: captureID, kind: .video, options: options)
        draft.telemetryLog = try recorder.finish()
        let saved = try library.save(draft: draft)
        XCTAssertEqual(saved.id, captureID)
        XCTAssertEqual(saved.sampleCounts.locations, 1)
        XCTAssertEqual(saved.sampleCounts.sensors, 1)
        let savedReader = try ZipArchiveReader(url: library.zipURL(for: saved))
        XCTAssertTrue(savedReader.contains("data/location.json"))
        XCTAssertTrue(savedReader.contains("data/sensors.json"))

        // v1.4.0 wrote random-recorder-ID filenames into the real Pending/ snapshot while its
        // journal pointed at capture-ID names. A new build must resolve and recover that snapshot.
        let legacyCaptureID = UUID()
        let legacyRecorderID = UUID()
        let legacyRecorder = try CaptureTelemetryRecorder(directoryURL: source.appendingPathComponent("legacy-telemetry", isDirectory: true), id: legacyRecorderID)
        legacyRecorder.append(location: location)
        legacyRecorder.append(sensor: altitudeSensorSample(at: anchor, relativeAltitude: 0))
        var legacyDraft = makeDraft(id: legacyCaptureID, kind: .video, options: options)
        legacyDraft.telemetryLog = try legacyRecorder.finish()
        let pendingURL = library.pendingDirectoryURL.appendingPathComponent(legacyCaptureID.uuidString, isDirectory: true)
        try PendingCaptureStaging.stage(draft: legacyDraft, directoryURL: pendingURL)
        let stagedTelemetryDirectory = pendingURL.appendingPathComponent(PendingCaptureStaging.telemetryDirectoryName, isDirectory: true)
        let canonicalFiles = CaptureTelemetryLog(directoryURL: stagedTelemetryDirectory, id: legacyCaptureID).allFileURLs
        let legacyFiles = CaptureTelemetryLog(directoryURL: stagedTelemetryDirectory, id: legacyRecorderID).allFileURLs
        let mixedRecorderID = UUID()
        let mixedLocationURL = CaptureTelemetryLog(directoryURL: stagedTelemetryDirectory, id: mixedRecorderID).locationURL
        for index in canonicalFiles.indices {
            try fm.moveItem(at: canonicalFiles[index], to: index == 0 ? mixedLocationURL : legacyFiles[index])
        }
        XCTAssertFalse(fm.fileExists(atPath: canonicalFiles[0].path))
        XCTAssertThrowsError(try PendingCaptureStaging.loadDraft(from: pendingURL), "mixed recorder IDs must not be combined")
        try fm.moveItem(at: mixedLocationURL, to: legacyFiles[0])
        let loadedLegacy = try PendingCaptureStaging.loadDraft(from: pendingURL)
        let loadedLegacyLog = try XCTUnwrap(loadedLegacy.telemetryLog)
        XCTAssertEqual(loadedLegacyLog.locationURL.lastPathComponent, legacyFiles[0].lastPathComponent)
        XCTAssertTrue(fm.fileExists(atPath: loadedLegacyLog.locationURL.path))

        let recovered = library.recoverPendingCaptures()
        XCTAssertTrue(recovered.failures.isEmpty)
        XCTAssertEqual(recovered.recoveredCaptureIDs, [legacyCaptureID])
        XCTAssertEqual(recovered.failedCaptureIDs, [])
        XCTAssertEqual(library.pendingCaptureCount, 0)
        let legacyRecord = try XCTUnwrap(library.record(withID: legacyCaptureID))
        XCTAssertEqual(legacyRecord.sampleCounts.locations, 1)
        XCTAssertEqual(legacyRecord.sampleCounts.sensors, 1)
        let legacyReader = try ZipArchiveReader(url: library.zipURL(for: legacyRecord))
        XCTAssertTrue(legacyReader.contains("data/location.json"))
        XCTAssertTrue(legacyReader.contains("data/sensors.json"))
    }

    func testStorageBudgetIncludesDepthTelemetryAndSaturates() {
        let headroom = CaptureStorageBudget.minimumHeadroomBytes
        XCTAssertEqual(CaptureStorageBudget.requiredFreeBytes(videoBytes: 1_000, depthBytes: 2_000, telemetryBytes: 0), 3_000 + headroom)
        // Large telemetry sets a bigger allowance than the fixed minimum.
        let thirtyMiB: Int64 = 30 * 1024 * 1024
        XCTAssertEqual(CaptureStorageBudget.requiredFreeBytes(videoBytes: 1_000, depthBytes: 2_000, telemetryBytes: thirtyMiB), 3_000 + thirtyMiB * 6)
        XCTAssertEqual(CaptureStorageBudget.requiredFreeBytes(videoBytes: -1, depthBytes: -2, telemetryBytes: -3), headroom)
        XCTAssertEqual(CaptureStorageBudget.adding(Int64.max, 1), Int64.max)
        XCTAssertEqual(CaptureStorageBudget.adding(Int64.max, -1), Int64.max - 1)
        XCTAssertEqual(CaptureStorageBudget.requiredFreeBytesIncludingStagingCopy(videoBytes: 1_000, depthBytes: 2_000, telemetryBytes: 0), 3_000 + headroom + 3_000)
        let hugeFrames = [
            DepthFrameMetadata(index: 0, timestamp: isoAnchor, presentationTimeSeconds: nil, byteOffset: 0, byteLength: Int.max, minDepthMeters: nil, maxDepthMeters: nil, meanDepthMeters: nil),
            DepthFrameMetadata(index: 1, timestamp: isoAnchor, presentationTimeSeconds: nil, byteOffset: Int.max, byteLength: 1, minDepthMeters: nil, maxDepthMeters: nil, meanDepthMeters: nil)
        ]
        let hugeDepth = DepthRecordingInput(frameFileURL: URL(fileURLWithPath: "/unused"), width: 2, height: 2, accuracy: nil, quality: nil, isFiltered: false, intrinsics: nil, frames: hugeFrames)
        XCTAssertEqual(hugeDepth.expectedByteLength, Int.max)
        XCTAssertEqual(CaptureStorageBudget.requiredFreeBytes(videoBytes: Int64.max, depthBytes: 1, telemetryBytes: 0), Int64.max)
        XCTAssertEqual(CaptureStorageBudget.requiredFreeBytes(videoBytes: Int64.max, depthBytes: Int64.max, telemetryBytes: Int64.max), Int64.max)
    }

    func testStorageBudgetForDraftCountsDepthAndTelemetry() throws {
        let dir = try makeTempDirectory("storage-budget")
        defer { try? FileManager.default.removeItem(at: dir) }
        let writer = try DepthFrameWriter(
            directoryURL: dir.appendingPathComponent("depth"), width: 2, height: 2,
            accuracy: "absolute", quality: "high", isFiltered: false, intrinsics: nil
        )
        try writer.append(timestamp: isoAnchor, depthMillimetres: [1_000, 2_000, 3_000, 4_000])
        try writer.append(timestamp: isoAnchor.addingTimeInterval(0.1), depthMillimetres: [1_000, 2_000, 3_000, 4_000])
        let depth = try writer.finish()
        XCTAssertEqual(depth.expectedByteLength, 16)

        let telemetryDir = dir.appendingPathComponent("telemetry")
        let recorder = try CaptureTelemetryRecorder(directoryURL: telemetryDir, id: UUID())
        recorder.append(location: LocationSample(
            timestamp: isoAnchor, latitude: 10.7769, longitude: 106.7009, altitude: 12,
            horizontalAccuracy: 5, verticalAccuracy: 4, speed: 1.2, course: 90
        ))
        let telemetry = try recorder.finish()
        var draft = makeDraft(kind: .video, options: CaptureOptions(videoEnabled: true, recordLiDARDepth: true))
        let baseBytes = Int64(draft.mediaData.count + (draft.thumbnailJPEG?.count ?? 0))
        XCTAssertEqual(CaptureStorageBudget.payloadBytes(for: draft), baseBytes)
        XCTAssertEqual(CaptureStorageBudget.telemetryBytes(for: draft), 0)

        draft.depthRecording = depth
        draft.telemetryLog = telemetry
        let payload = baseBytes + Int64(depth.expectedByteLength)
        let logBytes = CaptureStorageBudget.telemetryBytes(for: draft)
        XCTAssertGreaterThan(logBytes, 0)
        XCTAssertEqual(CaptureStorageBudget.payloadBytes(for: draft), payload)
        XCTAssertEqual(
            CaptureStorageBudget.requiredFreeBytes(for: draft),
            CaptureStorageBudget.requiredFreeBytes(payloadBytes: payload, telemetryBytes: logBytes)
        )
        XCTAssertEqual(
            CaptureStorageBudget.requiredFreeBytesIncludingStagingCopy(for: draft),
            CaptureStorageBudget.requiredFreeBytes(payloadBytes: payload, telemetryBytes: logBytes) + payload
        )
        // Depth is ignored for photo drafts and when the opt-in toggle is off.
        var photo = draft; photo.kind = .photo
        XCTAssertEqual(CaptureStorageBudget.payloadBytes(for: photo), baseBytes)
        var disabled = draft; disabled.options.recordLiDARDepth = false
        XCTAssertEqual(CaptureStorageBudget.payloadBytes(for: disabled), baseBytes)
    }

    func testStoragePreflightRefusesExpensivePackagingAndPreservesPendingCapture() throws {
        let root = try makeTempDirectory("storage-preflight-root")
        let source = try makeTempDirectory("storage-preflight-depth")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: source)
        }
        let id = UUID()
        let writer = try DepthFrameWriter(
            directoryURL: source, width: 2, height: 2,
            accuracy: "absolute", quality: "high", isFiltered: false, intrinsics: nil
        )
        try writer.append(timestamp: isoAnchor, depthMillimetres: [1_000, 2_000, 3_000, 4_000])
        let depth = try writer.finish()
        var draft = makeDraft(id: id, kind: .video, options: CaptureOptions(videoEnabled: true, recordLiDARDepth: true))
        draft.depthRecording = depth
        let required = CaptureStorageBudget.requiredFreeBytes(for: draft)
        let fullBudget = CaptureStorageBudget.requiredFreeBytesIncludingStagingCopy(for: draft)
        XCTAssertGreaterThan(fullBudget, required)
        var available = fullBudget - 1
        let library = try CaptureLibrary(rootURL: root)

        XCTAssertThrowsError(try library.save(draft: draft, availableCapacity: { available })) { error in
            guard case CaptureLibraryError.insufficientStorage(let requiredBytes, let availableBytes) = error else {
                return XCTFail("expected insufficientStorage, got \(error)")
            }
            XCTAssertEqual(requiredBytes, fullBudget)
            XCTAssertEqual(availableBytes, available)
        }
        XCTAssertEqual(library.pendingCaptureCount, 1)
        XCTAssertTrue(library.records.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.zipURL(forID: id).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: library.pendingDirectoryURL.appendingPathComponent(id.uuidString).appendingPathComponent("pending.json").path))

        available = required - 1
        let blocked = library.recoverPendingCaptures(availableCapacity: { available })
        XCTAssertEqual(blocked.recoveredCount, 0)
        XCTAssertEqual(blocked.failedCaptureIDs, [id])
        XCTAssertTrue(blocked.failures.first?.contains("Not enough free space") ?? false)
        XCTAssertEqual(library.pendingCaptureCount, 1)
        XCTAssertTrue(library.records.isEmpty)

        available = required
        let recovered = library.recoverPendingCaptures(availableCapacity: { available })
        XCTAssertEqual(recovered.recoveredCaptureIDs, [id])
        XCTAssertTrue(recovered.failedCaptureIDs.isEmpty)
        XCTAssertEqual(library.pendingCaptureCount, 0)
        XCTAssertEqual(library.records.count, 1)
    }


    func testDiagnosticIssueLinkFitsURLBudgetAndKeepsFullReportForClipboard() throws {
        let log = String(repeating: "[2026-12-27T13:00:00Z] [INFO] [analysis] start kind=altitude locationSamples=50000 sensorSamples=50000 zipBytes=7230000000\n", count: 120)
        let body = "## What happened?\n\nFieldCam did not finish its previous foreground session normally.\n\n## Recent app log\n```\n" + log + "```\n"
        let report = DiagnosticCrashReport(title: "Bug report: FieldCam ended unexpectedly during its last session (1.4.0 build 24)", body: body)
        let link = try XCTUnwrap(DiagnosticIssueLinkBuilder.make(for: report))
        XCTAssertTrue(link.bodyWasTruncated)
        XCTAssertLessThanOrEqual(link.url.absoluteString.utf8.count, DiagnosticIssueLinkBuilder.maximumURLUTF8Bytes)
        XCTAssertEqual(link.clipboardText, report.body)
        let components = try XCTUnwrap(URLComponents(url: link.url, resolvingAgainstBaseURL: false))
        let items = components.queryItems ?? []
        XCTAssertEqual(items.first(where: { $0.name == "title" })?.value, report.title)
        let postedBody = try XCTUnwrap(items.first(where: { $0.name == "body" })?.value)
        XCTAssertTrue(postedBody.hasPrefix("## What happened?"))
        XCTAssertTrue(postedBody.contains("shortened to fit in this link"))
        XCTAssertEqual(postedBody.components(separatedBy: "```").count % 2, 1, "a clipped code block must be closed before the notice")

        let short = try XCTUnwrap(DiagnosticIssueLinkBuilder.make(for: DiagnosticCrashReport(title: "Short report", body: "Short body")))
        XCTAssertFalse(short.bodyWasTruncated)
        XCTAssertNil(short.clipboardText)
        let shortComponents = try XCTUnwrap(URLComponents(url: short.url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(shortComponents.queryItems?.first(where: { $0.name == "body" })?.value, "Short body")
    }

    func testDiagnosticJournalDetectsAbnormalExitAndBoundsLog() throws {
        let dir = try makeTempDirectory("diagnostic-journal")
        defer { try? FileManager.default.removeItem(at: dir) }
        let firstInfo = DiagnosticSessionInfo(
            appVersion: "1.4.0", appBuild: "24", model: "Test iPhone", systemName: "iOS", systemVersion: "17.5",
            sessionID: UUID(), startedAt: isoAnchor
        )
        let first = DiagnosticJournal(directoryURL: dir, maximumLogBytes: 512, maximumIssueBodyCharacters: 1_200)
        XCTAssertNil(first.beginSession(firstInfo))
        first.record("recording", "started depth=true mode=video")
        first.record("storage", "depthBytes=123456789 requiredBytes=123456789 availableBytes=0")
        // No markSessionEndedCleanly: the process looks like it vanished in the foreground. Reopen.
        let secondInfo = DiagnosticSessionInfo(
            appVersion: "1.4.0", appBuild: "24", model: "Test iPhone", systemName: "iOS", systemVersion: "17.5"
        )
        let second = DiagnosticJournal(directoryURL: dir, maximumLogBytes: 512, maximumIssueBodyCharacters: 1_200)
        let report = try XCTUnwrap(second.beginSession(secondInfo))
        XCTAssertTrue(report.title.contains("ended unexpectedly"))
        XCTAssertTrue(report.body.hasPrefix("## What happened?"))
        XCTAssertTrue(report.body.contains("Test iPhone"))
        XCTAssertTrue(report.body.contains("started depth=true mode=video"))
        XCTAssertLessThanOrEqual(report.body.count, 1_200)
        second.acknowledgeCrashReport()
        second.markSessionEndedCleanly(reason: "test")
        let third = DiagnosticJournal(directoryURL: dir, maximumLogBytes: 512, maximumIssueBodyCharacters: 1_200)
        XCTAssertNil(third.beginSession(secondInfo), "a clean background exit must not be reported as a crash")

        // A noisy session cannot grow the log beyond its cap; the newest entries survive.
        for index in 0..<80 {
            third.record("test", "message \(index) " + String(repeating: "x", count: 40))
        }
        let logURL = dir.appendingPathComponent("events.log")
        let logData = try Data(contentsOf: logURL)
        XCTAssertLessThanOrEqual(logData.count, 512)
        let logText = String(decoding: logData, as: UTF8.self)
        XCTAssertTrue(logText.contains("message 79"))
        XCTAssertFalse(logText.contains("message 0 "))
        third.clearLogs()
        XCTAssertFalse(FileManager.default.fileExists(atPath: logURL.path))

        // Background is clean, but a resumed foreground session that vanishes must be detected again.
        third.markSessionEndedCleanly(reason: "test background")
        let fourth = DiagnosticJournal(directoryURL: dir, maximumLogBytes: 512, maximumIssueBodyCharacters: 1_200)
        XCTAssertNil(fourth.beginSession(secondInfo))
        fourth.markSessionEndedCleanly(reason: "entered background")
        fourth.markSessionActive()
        let fifth = DiagnosticJournal(directoryURL: dir, maximumLogBytes: 512, maximumIssueBodyCharacters: 1_200)
        XCTAssertNotNil(fifth.beginSession(secondInfo))
    }

    func testCacheClearOnlyRemovesDisposableFiles() throws {
        let root = try makeTempDirectory("cache-library")
        let tempRoot = try makeTempDirectory("cache-temp")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: tempRoot)
        }
        let fm = FileManager.default
        func write(_ bytes: Int, _ url: URL) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 7, count: bytes).write(to: url)
        }
        let library = try CaptureLibrary(rootURL: root)
        // User data and library-owned caches must never be deleted by Clear Cache.
        try write(101, library.capturesDirectoryURL.appendingPathComponent("keep.zip"))
        try write(202, library.exportsDirectoryURL.appendingPathComponent("FieldCam-Export-keep.zip"))
        try write(303, library.thumbnailsDirectoryURL.appendingPathComponent("keep.jpg"))
        let orphanedAnalysisArchive = library.capturesDirectoryURL.appendingPathComponent(".\(UUID().uuidString)-\(UUID().uuidString).analysis.zip")
        try write(444, orphanedAnalysisArchive)
        let orphanedVelocityArchive = library.capturesDirectoryURL.appendingPathComponent(".\(UUID().uuidString)-\(UUID().uuidString).velocity.zip")
        try write(555, orphanedVelocityArchive)
        let unrelatedHidden = library.capturesDirectoryURL.appendingPathComponent(".keep-hidden.bin")
        try write(66, unrelatedHidden)
        // Crash remnants that the library does not count.
        try write(33, root.appendingPathComponent("tmp/partial.zip"))
        try write(22, library.exportsDirectoryURL.appendingPathComponent(".FieldCam-Export-x.zip.partial"))
        let pendingID = UUID()
        try write(123, library.pendingDirectoryURL.appendingPathComponent(pendingID.uuidString).appendingPathComponent("pending.json"))
        let emptyPendingID = UUID()
        try fm.createDirectory(at: library.pendingDirectoryURL.appendingPathComponent(emptyPendingID.uuidString), withIntermediateDirectories: true)
        try write(77, library.pendingDirectoryURL.appendingPathComponent(".\(pendingID.uuidString).staging-test").appendingPathComponent("media.bin"))
        try write(100, tempRoot.appendingPathComponent("FieldCamView/\(pendingID.uuidString)/media.bin"))
        try write(200, tempRoot.appendingPathComponent("FieldCam-depth-test/depth_frames.bin"))
        try write(50, tempRoot.appendingPathComponent("FieldCam-telemetry-test/location.jsonl"))
        try write(25, tempRoot.appendingPathComponent("FieldCam-build-test/work.dat"))
        try write(40, tempRoot.appendingPathComponent("FieldCam-Recording-test.mov"))
        try write(35, tempRoot.appendingPathComponent("FieldCam-Rendered-test.mp4"))
        try write(10, tempRoot.appendingPathComponent("fieldcam-analysis-test/work"))
        try write(9, tempRoot.appendingPathComponent("fieldcam-velocity-test/work"))
        try write(8, tempRoot.appendingPathComponent("FieldCam-fallback/library.json"))
        try write(7, tempRoot.appendingPathComponent("OtherApp/keep"))

        let before = library.cacheUsage(temporaryDirectory: tempRoot)
        XCTAssertEqual(before.temporaryBytes, 100 + 200 + 50 + 25 + 40 + 35 + 10 + 9)
        XCTAssertEqual(before.partialArchiveBytes, 33 + 22)
        XCTAssertEqual(before.orphanedAnalysisArchiveBytes, 444 + 555)
        XCTAssertEqual(before.orphanedStagingBytes, 77)
        XCTAssertEqual(before.pendingRecoveryBytes, 123)
        XCTAssertEqual(before.pendingRecoveryCount, 2)
        XCTAssertEqual(before.reclaimableBytes, 100 + 200 + 50 + 25 + 40 + 35 + 10 + 9 + 33 + 22 + 77 + 444 + 555)

        let safe = library.clearCache(includePendingCaptures: false, temporaryDirectory: tempRoot)
        XCTAssertTrue(safe.failures.isEmpty)
        XCTAssertEqual(safe.removedBytes, before.reclaimableBytes)
        XCTAssertEqual(safe.discardedPendingCaptures, 0)
        for kept in [
            library.capturesDirectoryURL.appendingPathComponent("keep.zip"),
            library.exportsDirectoryURL.appendingPathComponent("FieldCam-Export-keep.zip"),
            library.thumbnailsDirectoryURL.appendingPathComponent("keep.jpg"),
            library.pendingDirectoryURL.appendingPathComponent(pendingID.uuidString).appendingPathComponent("pending.json"),
            tempRoot.appendingPathComponent("FieldCam-fallback/library.json"),
            tempRoot.appendingPathComponent("OtherApp/keep"),
            unrelatedHidden
        ] { XCTAssertTrue(fm.fileExists(atPath: kept.path), kept.lastPathComponent) }
        XCTAssertFalse(fm.fileExists(atPath: orphanedAnalysisArchive.path))
        XCTAssertFalse(fm.fileExists(atPath: orphanedVelocityArchive.path))

        let protected = library.cacheUsage(temporaryDirectory: tempRoot)
        XCTAssertEqual(protected.reclaimableBytes, 0)
        XCTAssertEqual(protected.pendingRecoveryCount, 2)
        XCTAssertEqual(protected.pendingRecoveryBytes, 123)
        XCTAssertEqual(library.pendingCaptureCount, 2)

        let discarded = library.clearCache(includePendingCaptures: true, temporaryDirectory: tempRoot)
        XCTAssertTrue(discarded.failures.isEmpty)
        XCTAssertEqual(discarded.discardedPendingCaptures, 2)
        XCTAssertEqual(discarded.removedBytes, 123)
        XCTAssertEqual(library.cacheUsage(temporaryDirectory: tempRoot).pendingRecoveryCount, 0)
        XCTAssertEqual(library.pendingCaptureCount, 0)
        XCTAssertTrue(fm.fileExists(atPath: library.capturesDirectoryURL.appendingPathComponent("keep.zip").path))
    }

    func testLibraryRecoversFromCorruptIndex() throws {
        let root = try makeTempDirectory("corrupt-index")
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("not json".utf8).write(to: root.appendingPathComponent("library.json"))
        let library = try CaptureLibrary(rootURL: root)
        XCTAssertTrue(library.records.isEmpty)
        let backups = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("library.corrupt-") }
        XCTAssertEqual(backups.count, 1)
    }

    func testPhotoCaptureWindowIncludesLocationArrivingBeforePhotoFinishes() {
        let shutter = Date(timeIntervalSince1970: 1_797_760_800)
        let completed = shutter.addingTimeInterval(1.2)
        let window = CaptureWindow.photo(
            shutter: shutter,
            preRollSeconds: 1.5,
            postRollSeconds: 0.35,
            captureCompletedAt: completed
        )
        XCTAssertEqual(window.start, shutter.addingTimeInterval(-1.5))
        XCTAssertEqual(window.end, completed)
        XCTAssertEqual(window.durationSeconds, 2.7, accuracy: 0.0001)

        let store = CaptureSampleStore()
        store.ingest(location: LocationSample(
            timestamp: shutter.addingTimeInterval(0.9),
            latitude: 10.7769, longitude: 106.7009, altitude: 10,
            horizontalAccuracy: 8, verticalAccuracy: 12, speed: 1.2, course: 90
        ))
        XCTAssertEqual(store.clip(from: window.start, to: window.end).locations.count, 1)

        // Once the photo completes early, the nominal post-roll still wins.
        let fast = CaptureWindow.photo(
            shutter: shutter, preRollSeconds: 1.5, postRollSeconds: 0.35,
            captureCompletedAt: shutter.addingTimeInterval(0.1)
        )
        XCTAssertEqual(fast.end, shutter.addingTimeInterval(0.35))
    }

    func testEstimatedVelocityDatasetIsSeparateAndSummarized() throws {
        let anchor = isoAnchor
        let sim = SensorSimulator(config: SimulationConfig(scenario: .walk, seed: 321, sampleRateHz: 20))
        var clip = sim.sampleClip(from: 0, to: 3, startDate: anchor)
        clip.estimatedVelocitySamples = [
            EstimatedVelocitySample(timestamp: anchor.addingTimeInterval(0.25), speedMetersPerSecond: 1.2, source: .coreMotionPedometer, quality: .coarse, steps: 2, distanceMeters: 0.8, stepFrequencyHz: 1.7),
            EstimatedVelocitySample(timestamp: anchor.addingTimeInterval(1.25), speedMetersPerSecond: 1.8, source: .coreMotionPedometer, quality: .coarse, steps: 6, distanceMeters: 2.4, stepFrequencyHz: 1.8),
            EstimatedVelocitySample(timestamp: anchor.addingTimeInterval(2.25), speedMetersPerSecond: 2.4, source: .coreMotionPedometer, quality: .coarse, steps: 11, distanceMeters: 3.9, stepFrequencyHz: 1.9),
            // Outside the capture window: must not leak into the archive.
            EstimatedVelocitySample(timestamp: anchor.addingTimeInterval(5.0), speedMetersPerSecond: 99, source: .coreMotionPedometer, quality: .coarse)
        ]
        let options = CaptureOptions(recordLocation: true, recordOrientation: true, recordSensors: true, videoEnabled: false, sensorSampleRateHz: 20, preRollSeconds: 0, postRollSeconds: 0)
        let draft = makeDraft(options: options, samples: clip, start: anchor.addingTimeInterval(0.2), end: anchor.addingTimeInterval(2.4))
        let dir = try makeTempDirectory("estimated-velocity")
        defer { try? FileManager.default.removeItem(at: dir) }
        let zipURL = dir.appendingPathComponent("velocity.zip")
        let result = try CaptureBuilder.build(draft: draft, zipURL: zipURL)
        let manifest = result.manifest

        XCTAssertEqual(result.record.sampleCounts.estimatedVelocities, 3)
        XCTAssertEqual(manifest.summary.estimatedVelocity?.sampleCount, 3)
        XCTAssertEqual(manifest.summary.estimatedVelocity?.source, .coreMotionPedometer)
        XCTAssertEqual(manifest.summary.estimatedVelocity?.quality, .coarse)
        XCTAssertEqual(manifest.summary.estimatedVelocity?.meanSpeedMetersPerSecond ?? 0, 1.8, accuracy: 1e-12)
        XCTAssertEqual(manifest.summary.estimatedVelocity?.minSpeedMetersPerSecond ?? 0, 1.2, accuracy: 1e-12)
        XCTAssertEqual(manifest.summary.estimatedVelocity?.maxSpeedMetersPerSecond ?? 0, 2.4, accuracy: 1e-12)
        let roles = manifest.files.map { $0.role }
        XCTAssertTrue(roles.contains("estimated-velocity-json"))
        XCTAssertTrue(roles.contains("estimated-velocity-csv"))
        XCTAssertTrue(roles.contains("estimated-velocity-summary"))

        let reader = try ZipArchiveReader(url: zipURL)
        let velocityDoc = try DateCoding.decodeJSON(EstimatedVelocityDataDocument.self, from: try reader.data(for: "data/estimated_velocity.json"))
        XCTAssertEqual(velocityDoc.count, 3)
        XCTAssertEqual(velocityDoc.samples.map { $0.timestamp }, clip.estimatedVelocitySamples.prefix(3).map { $0.timestamp })
        XCTAssertEqual(velocityDoc.samples.map { $0.speedMetersPerSecond }, [1.2, 1.8, 2.4])
        XCTAssertTrue(velocityDoc.samples.allSatisfy { $0.source == .coreMotionPedometer && $0.quality == .coarse })
        XCTAssertTrue(velocityDoc.samples.allSatisfy { $0.directionDegrees == nil && $0.velocityXMetersPerSecond == nil })
        let summaryDoc = try DateCoding.decodeJSON(EstimatedVelocitySummaryDocument.self, from: try reader.data(for: "data/estimated_velocity_summary.json"))
        XCTAssertEqual(summaryDoc.summary, manifest.summary.estimatedVelocity)

        let csv = String(decoding: try reader.data(for: "data/estimated_velocity.csv"), as: UTF8.self)
        let csvLines = csv.split(separator: "\n").map(String.init)
        XCTAssertEqual(csvLines.count, 4)
        XCTAssertEqual(csvLines[0], CaptureCSV.estimatedVelocityHeader)
        XCTAssertTrue(csvLines[1].contains("core_motion_pedometer,coarse"))
        XCTAssertFalse(csv.contains("99"))

        // The independent dataset must not alter or replace the original GPS samples.
        let lower = anchor.addingTimeInterval(0.2) - 0.001
        let upper = anchor.addingTimeInterval(2.4) + 0.001
        let expectedGPS = clip.locations.filter { $0.timestamp >= lower && $0.timestamp <= upper }.sorted { $0.timestamp < $1.timestamp }
        XCTAssertFalse(expectedGPS.isEmpty)
        let locationDoc = try DateCoding.decodeJSON(LocationDataDocument.self, from: try reader.data(for: "data/location.json"))
        func canonical(_ samples: [LocationSample]) -> [LocationSample] {
            samples.sorted { lhs, rhs in
                if lhs.timestamp != rhs.timestamp { return lhs.timestamp < rhs.timestamp }
                if lhs.latitude != rhs.latitude { return lhs.latitude < rhs.latitude }
                if lhs.longitude != rhs.longitude { return lhs.longitude < rhs.longitude }
                return lhs.speed < rhs.speed
            }
        }
        let actualGPS = canonical(locationDoc.samples)
        let orderedExpectedGPS = canonical(expectedGPS)
        XCTAssertEqual(actualGPS.count, orderedExpectedGPS.count)
        // Times are serialized at millisecond precision; compare values with tolerances rather
        // than Date/struct bit equality. This still proves the GPS samples were not modified.
        for (actual, expected) in zip(actualGPS, orderedExpectedGPS) {
            XCTAssertEqual(actual.timestamp.timeIntervalSince1970, expected.timestamp.timeIntervalSince1970, accuracy: 0.001)
            XCTAssertEqual(actual.latitude, expected.latitude, accuracy: 1e-12)
            XCTAssertEqual(actual.longitude, expected.longitude, accuracy: 1e-12)
            XCTAssertEqual(actual.altitude, expected.altitude, accuracy: 1e-12)
            XCTAssertEqual(actual.horizontalAccuracy, expected.horizontalAccuracy, accuracy: 1e-12)
            XCTAssertEqual(actual.verticalAccuracy, expected.verticalAccuracy, accuracy: 1e-12)
            XCTAssertEqual(actual.speed, expected.speed, accuracy: 1e-12)
            XCTAssertEqual(actual.course, expected.course, accuracy: 1e-12)
            XCTAssertEqual(actual.floor, expected.floor)
        }
        XCTAssertEqual(manifest.summary.location?.sampleCount, expectedGPS.count)

        // Older captures have no estimatedVelocitySamples key and must still decode.
        let encoded = try DateCoding.encodeJSON(CaptureSampleClip(locations: [expectedGPS[0]]))
        var legacyObject = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        legacyObject.removeValue(forKey: "estimatedVelocitySamples")
        let legacyData = try JSONSerialization.data(withJSONObject: legacyObject)
        let legacyClip = try DateCoding.decodeJSON(CaptureSampleClip.self, from: legacyData)
        XCTAssertEqual(legacyClip.locations.count, 1)
        XCTAssertTrue(legacyClip.estimatedVelocitySamples.isEmpty)
    }

    func testAltitudeFusionIsGPSAnchoredAndSeparate() throws {
        let anchor = isoAnchor
        let id = UUID()
        let generatedAt = anchor.addingTimeInterval(10)
        let sensors = (0...8).map { index in
            altitudeSensorSample(at: anchor.addingTimeInterval(Double(index) * 0.25), relativeAltitude: Double(index) * 0.25)
        }
        var locations: [LocationSample] = []
        let gpsAltitudes = [100.6, 100.4, 101.4, 101.2, 102.2]
        for index in 0...4 {
            locations.append(LocationSample(
                timestamp: anchor.addingTimeInterval(Double(index) * 0.5),
                latitude: 10.7769, longitude: 106.7009, altitude: gpsAltitudes[index],
                horizontalAccuracy: 5, verticalAccuracy: 4, speed: 1, course: 90
            ))
        }
        // Invalid vertical accuracy must not influence the offset or the GPS count.
        locations.append(LocationSample(
            timestamp: anchor.addingTimeInterval(1.25), latitude: 10.7769, longitude: 106.7009,
            altitude: 999, horizontalAccuracy: 5, verticalAccuracy: -1, speed: 1, course: 90
        ))
        let originalLocations = locations
        let originalSensors = sensors

        let document = try AltitudeFusion.analyze(
            captureId: id, locations: locations, sensors: sensors, generatedAt: generatedAt
        )
        XCTAssertEqual(document.captureId, id)
        XCTAssertEqual(document.generatedAt, generatedAt)
        XCTAssertEqual(document.algorithm, AltitudeFusion.algorithm)
        XCTAssertEqual(document.algorithmVersion, AltitudeFusion.algorithmVersion)
        XCTAssertEqual(document.dataSources, AltitudeFusion.dataSources)
        XCTAssertEqual(document.count, 9)
        XCTAssertEqual(document.summary.gpsFixCount, 5)
        XCTAssertEqual(document.summary.matchedGPSAnchorCount, 5)
        XCTAssertEqual(document.summary.offsetMeters, 100.16, accuracy: 1e-12)
        XCTAssertEqual(document.summary.quality, .good)
        XCTAssertEqual(document.samples[0].fusedAltitudeMeters, 100.16, accuracy: 1e-12)
        XCTAssertEqual(document.samples[4].fusedAltitudeMeters, 101.16, accuracy: 1e-12)
        XCTAssertEqual(document.samples[8].fusedAltitudeMeters, 102.16, accuracy: 1e-12)
        XCTAssertEqual(document.samples[4].gpsReferenceAltitudeMeters, 101.4, accuracy: 1e-12)
        XCTAssertEqual(document.samples[1].gpsReferenceTimeDeltaSeconds, 0.25, accuracy: 1e-9)
        XCTAssertEqual(
            document.samples.last!.fusedAltitudeMeters - document.samples.first!.fusedAltitudeMeters,
            2.0, accuracy: 1e-12
        )
        XCTAssertTrue(document.samples.allSatisfy { $0.confidence.isFinite && (0...1).contains($0.confidence) })
        XCTAssertTrue(document.samples.allSatisfy { $0.quality == AltitudeFusion.quality(for: $0.confidence) })
        XCTAssertGreaterThan(document.summary.meanConfidence, 0.65)
        XCTAssertEqual(locations, originalLocations)
        XCTAssertEqual(sensors, originalSensors)

        // Pressure-only sensors still produce relative altitude change via the standard atmosphere.
        var pressureOnly = sensors
        for index in pressureOnly.indices { pressureOnly[index].relativeAltitudeMeters = nil }
        let fallback = try AltitudeFusion.analyze(
            captureId: id, locations: originalLocations, sensors: pressureOnly, generatedAt: generatedAt
        )
        XCTAssertEqual(fallback.samples.count, 9)
        XCTAssertEqual(fallback.samples.first?.barometricRelativeAltitudeMeters ?? -1, 0, accuracy: 1e-12)
        XCTAssertGreaterThan(fallback.samples.last?.barometricRelativeAltitudeMeters ?? 0, 0)

        var noBarometer = sensors
        for index in noBarometer.indices {
            noBarometer[index].relativeAltitudeMeters = nil
            noBarometer[index].pressureHectopascals = nil
        }
        XCTAssertThrowsError(try AltitudeFusion.analyze(captureId: id, locations: originalLocations, sensors: noBarometer)) { error in
            XCTAssertTrue(error.localizedDescription.localizedCaseInsensitiveContains("barometric"))
        }
    }

    func testAltitudeFusionPenalizesInconsistentGPSAnchors() throws {
        let anchor = isoAnchor
        let sensors = (0...8).map { index in
            altitudeSensorSample(at: anchor.addingTimeInterval(Double(index) * 0.25), relativeAltitude: 0)
        }
        let gpsAltitudes = [100.0, -100.0, 100.0, -100.0, 100.0]
        var locations: [LocationSample] = []
        for index in 0...4 {
            locations.append(LocationSample(
                timestamp: anchor.addingTimeInterval(Double(index) * 0.5),
                latitude: 10.7769, longitude: 106.7009, altitude: gpsAltitudes[index],
                horizontalAccuracy: 5, verticalAccuracy: 4, speed: 1, course: 90
            ))
        }
        let document = try AltitudeFusion.analyze(
            captureId: UUID(), locations: locations, sensors: sensors, generatedAt: anchor.addingTimeInterval(10)
        )
        XCTAssertGreaterThan(document.summary.residualStdDevMeters, 90)
        XCTAssertLessThan(document.summary.meanConfidence, 0.1)
        XCTAssertEqual(document.summary.quality, .low)
        XCTAssertTrue(document.summary.warnings.contains { $0.localizedCaseInsensitiveContains("disagree") })
        XCTAssertGreaterThan(document.summary.offsetUncertaintyMeters, 10)
    }

    func testDepthFrameWriterStreamsAndIndexesFrames() throws {
        let directory = try makeTempDirectory("depth-writer")
        defer { try? FileManager.default.removeItem(at: directory) }
        let writer = try DepthFrameWriter(directoryURL: directory.appendingPathComponent("depth", isDirectory: true), width: 2, height: 2, accuracy: "absolute", quality: "high", isFiltered: false, intrinsics: nil)
        XCTAssertNoThrow(try writer.append(timestamp: isoAnchor, presentationTimeSeconds: 1.25, depthMillimetres: [0, 1000, 2000, 65535]))
        XCTAssertNoThrow(try writer.append(timestamp: isoAnchor.addingTimeInterval(0.1), depthMillimetres: [3000, 4000, 0, 5000]))
        let input = try writer.finish()
        XCTAssertEqual(input.frames.count, 2)
        XCTAssertEqual(input.width, 2)
        XCTAssertEqual(input.frames[0].byteOffset, 0)
        XCTAssertEqual(input.frames[0].byteLength, 8)
        XCTAssertEqual(input.frames[1].byteOffset, 8)
        XCTAssertEqual(input.frames[0].minDepthMeters ?? -1, 1, accuracy: 1e-12)
        XCTAssertEqual(input.frames[0].maxDepthMeters ?? -1, 2, accuracy: 1e-12)
        XCTAssertEqual(input.frames[0].meanDepthMeters ?? 0, 1.5, accuracy: 1e-12)
        XCTAssertEqual(input.frames[0].presentationTimeSeconds ?? 0, 1.25, accuracy: 1e-12)
        XCTAssertEqual(input.expectedByteLength, 16)
        let bytes = try Data(contentsOf: input.frameFileURL)
        XCTAssertEqual(bytes.count, 16)
        let words = bytes.withUnsafeBytes { Array($0.bindMemory(to: UInt16.self)) }
        XCTAssertEqual(words.map { Int(UInt16(littleEndian: $0)) }, [0, 1000, 2000, 65535, 3000, 4000, 0, 5000])
        let document = DepthRecordingIndexDocument(captureId: UUID(), input: input)
        XCTAssertEqual(document.frameCount, 2)
        XCTAssertEqual(document.format, DepthRecordingInput.formatName)
        XCTAssertEqual(document.frameDataFile, DepthRecordingInput.frameDataPath)

        // Legacy CaptureOptions JSON without the new key must still decode, with the depth option off.
        let legacy = Data("{\"recordLocation\":true,\"recordOrientation\":true,\"recordSensors\":true,\"videoEnabled\":false,\"sensorSampleRateHz\":20,\"preRollSeconds\":1.5,\"postRollSeconds\":0.35}".utf8)
        let decoded = try JSONDecoder().decode(CaptureOptions.self, from: legacy)
        XCTAssertFalse(decoded.recordLiDARDepth)
    }

    func testDepthArchiveEntriesAreWrittenOnlyWhenEnabledAndVideo() throws {
        let dir = try makeTempDirectory("depth-builder")
        defer { try? FileManager.default.removeItem(at: dir) }
        let writer = try DepthFrameWriter(directoryURL: dir.appendingPathComponent("source-depth", isDirectory: true), width: 2, height: 2, accuracy: "absolute", quality: "high", isFiltered: false, intrinsics: nil)
        try writer.append(timestamp: isoAnchor, depthMillimetres: [1000, 1000, 1000, 1000])
        try writer.append(timestamp: isoAnchor.addingTimeInterval(0.1), depthMillimetres: [2000, 2000, 2000, 2000])
        let input = try writer.finish()
        let options = CaptureOptions(recordLocation: false, recordOrientation: false, recordSensors: false, videoEnabled: true, sensorSampleRateHz: 20, preRollSeconds: 0, postRollSeconds: 0, recordLiDARDepth: true)
        var draft = makeDraft(kind: .video, options: options, start: isoAnchor, end: isoAnchor.addingTimeInterval(1))
        draft.depthRecording = input
        let zipURL = dir.appendingPathComponent("depth-enabled.zip")
        let result = try CaptureBuilder.build(draft: draft, zipURL: zipURL)
        XCTAssertTrue(result.manifest.options.recordLiDARDepth)
        let roles = result.manifest.files.map { $0.role }
        XCTAssertTrue(roles.contains("depth-index"))
        XCTAssertTrue(roles.contains("depth-frames"))
        let reader = try ZipArchiveReader(url: zipURL)
        let index = try DateCoding.decodeJSON(DepthRecordingIndexDocument.self, from: try reader.data(for: DepthRecordingInput.indexPath))
        XCTAssertEqual(index.captureId, draft.id)
        XCTAssertEqual(index.frameCount, 2)
        XCTAssertEqual(index.frames.map { $0.meanDepthMeters ?? 0 }, [1, 2])
        XCTAssertEqual(try reader.data(for: DepthRecordingInput.frameDataPath).count, input.expectedByteLength)
        XCTAssertEqual(result.manifest.files.first { $0.role == "depth-frames" }?.recordCount, 2)

        var disabled = draft
        disabled.id = UUID()
        disabled.options.recordLiDARDepth = false
        let disabledZip = dir.appendingPathComponent("depth-disabled.zip")
        let disabledResult = try CaptureBuilder.build(draft: disabled, zipURL: disabledZip)
        XCTAssertFalse(disabledResult.manifest.files.contains { $0.role == "depth-index" || $0.role == "depth-frames" })
        XCTAssertFalse(try ZipArchiveReader(url: disabledZip).contains(DepthRecordingInput.frameDataPath))
    }

    func testReconstructedAltitudeArchiveInstallPreservesOriginalsAndReplacesDerivedFiles() throws {
        let anchor = isoAnchor
        let id = UUID()
        let start = anchor
        let end = anchor.addingTimeInterval(2)
        var clip = CaptureSampleClip()
        for index in 0...4 {
            clip.locations.append(LocationSample(
                timestamp: anchor.addingTimeInterval(Double(index) * 0.5),
                latitude: 10.7769, longitude: 106.7009,
                altitude: 100.2 + Double(index) * 0.3,
                horizontalAccuracy: 5, verticalAccuracy: 3, speed: 1, course: 90
            ))
        }
        for index in 0...20 {
            clip.sensors.append(altitudeSensorSample(
                at: anchor.addingTimeInterval(Double(index) * 0.1), relativeAltitude: Double(index) * 0.1
            ))
        }
        let options = CaptureOptions(
            recordLocation: true, recordOrientation: false, recordSensors: true, videoEnabled: false,
            sensorSampleRateHz: 20, preRollSeconds: 0, postRollSeconds: 0
        )
        let draft = makeDraft(id: id, options: options, samples: clip, start: start, end: end)
        let directory = try makeTempDirectory("altitude-analysis")
        defer { try? FileManager.default.removeItem(at: directory) }
        let zipURL = directory.appendingPathComponent("altitude.zip")
        let built = try CaptureBuilder.build(draft: draft, zipURL: zipURL)
        let originalManifest = built.manifest
        let originalReader = try ZipArchiveReader(url: zipURL)
        var originalData: [String: Data] = [:]
        for file in originalManifest.files { originalData[file.path] = try originalReader.data(for: file.path) }
        XCTAssertFalse(CaptureAnalysisArchive.hasReconstructedAltitude(originalManifest))

        let generatedAt = anchor.addingTimeInterval(30)
        let document = try AltitudeFusion.analyze(
            captureId: id, locations: clip.locations, sensors: clip.sensors, generatedAt: generatedAt
        )
        let installed = try CaptureAnalysisArchive.installReconstructedAltitude(
            document, in: zipURL, modificationDate: generatedAt
        )
        let archiveAfterInstall = try Data(contentsOf: zipURL)
        XCTAssertEqual(installed.archiveByteSize, Int64(archiveAfterInstall.count))
        let reader = try ZipArchiveReader(data: archiveAfterInstall)
        let manifest = try DateCoding.decodeJSON(CaptureManifest.self, from: try reader.data(for: "manifest.json"))
        XCTAssertEqual(manifest.id, id)
        XCTAssertEqual(manifest.summary, originalManifest.summary)
        XCTAssertEqual(manifest.files.count, originalManifest.files.count + 3)
        XCTAssertTrue(CaptureAnalysisArchive.hasReconstructedAltitude(manifest))
        XCTAssertEqual(Set(reader.paths).count, reader.paths.count, "rewritten ZIP must not contain duplicate entries")
        XCTAssertEqual(
            Set(manifest.files.map { $0.path }),
            Set(reader.paths).subtracting(["README.txt", "manifest.json"])
        )

        for original in originalManifest.files {
            let current = manifest.files.first { $0.path == original.path }
            XCTAssertEqual(current, original)
            XCTAssertEqual(try reader.data(for: original.path), originalData[original.path])
        }
        for file in manifest.files {
            XCTAssertEqual(try reader.data(for: file.path).count, file.byteSize)
            XCTAssertEqual(SHA256.hexDigest(try reader.data(for: file.path)), file.sha256)
        }

        let decoded = try DateCoding.decodeJSON(
            ReconstructedAltitudeDocument.self,
            from: try reader.data(for: CaptureAnalysisArchive.reconstructedAltitudeJSONPath)
        )
        XCTAssertEqual(decoded.captureId, id)
        XCTAssertEqual(decoded.count, document.samples.count)
        XCTAssertEqual(decoded.summary.offsetMeters, document.summary.offsetMeters, accuracy: 1e-12)
        XCTAssertEqual(decoded.algorithmVersion, AltitudeFusion.algorithmVersion)
        XCTAssertEqual(decoded.dataSources, AltitudeFusion.dataSources)
        let csv = String(decoding: try reader.data(for: CaptureAnalysisArchive.reconstructedAltitudeCSVPath), as: UTF8.self)
        let csvLines = csv.split(separator: "\n").map(String.init)
        XCTAssertEqual(csvLines.count, document.samples.count + 1)
        XCTAssertEqual(csvLines.first, CaptureCSV.reconstructedAltitudeHeader)
        XCTAssertTrue(csvLines.dropFirst().allSatisfy { $0.hasSuffix(",good") || $0.hasSuffix(",fair") || $0.hasSuffix(",low") })
        let summaryDoc = try DateCoding.decodeJSON(
            SpatialAnalysisSummaryDocument.self,
            from: try reader.data(for: CaptureAnalysisArchive.spatialAnalysisSummaryPath)
        )
        XCTAssertEqual(summaryDoc.captureId, id)
        XCTAssertEqual(summaryDoc.analyses.count, 1)
        let entry = try XCTUnwrap(summaryDoc.analyses.first)
        XCTAssertEqual(entry.kind, "reconstructed_altitude")
        XCTAssertEqual(entry.algorithm, AltitudeFusion.algorithm)
        XCTAssertEqual(entry.algorithmVersion, AltitudeFusion.algorithmVersion)
        XCTAssertEqual(entry.status, "complete")
        XCTAssertEqual(entry.sampleCount, document.samples.count)
        XCTAssertEqual(entry.quality, document.summary.quality)
        XCTAssertEqual(entry.derivedFiles, [
            CaptureAnalysisArchive.reconstructedAltitudeJSONPath,
            CaptureAnalysisArchive.reconstructedAltitudeCSVPath,
            CaptureAnalysisArchive.spatialAnalysisSummaryPath
        ])

        // A repeat run must replace, not duplicate, the three derived entries while originals remain identical.
        let rerunAt = anchor.addingTimeInterval(60)
        let rerun = try AltitudeFusion.analyze(
            captureId: id, locations: clip.locations, sensors: clip.sensors, generatedAt: rerunAt
        )
        let reinstalled = try CaptureAnalysisArchive.installReconstructedAltitude(rerun, in: zipURL, modificationDate: rerunAt)
        XCTAssertEqual(reinstalled.manifest.files.count, manifest.files.count)
        let derivedRoles = reinstalled.manifest.files.map { $0.role }.filter {
            CaptureAnalysisArchive.reconstructedAltitudeRoles.contains($0)
        }
        XCTAssertEqual(derivedRoles.count, 3)
        let rerunReader = try ZipArchiveReader(url: zipURL)
        for (path, data) in originalData { XCTAssertEqual(try rerunReader.data(for: path), data) }
        let rerunDoc = try DateCoding.decodeJSON(
            ReconstructedAltitudeDocument.self,
            from: try rerunReader.data(for: CaptureAnalysisArchive.reconstructedAltitudeJSONPath)
        )
        XCTAssertEqual(rerunDoc.generatedAt.timeIntervalSince1970, rerunAt.timeIntervalSince1970, accuracy: 0.001)

        // A modified extracted payload must be rejected by the manifest-hash guard before any
        // archive bytes are replaced.
        let tamperDirectory = directory.appendingPathComponent("tampered-source", isDirectory: true)
        try FileManager.default.createDirectory(at: tamperDirectory, withIntermediateDirectories: true)
        _ = try ZipArchiveReader(url: zipURL).extractAll(to: tamperDirectory)
        let tamperedSensors = tamperDirectory.appendingPathComponent("data/sensors.csv")
        var tamperedData = try Data(contentsOf: tamperedSensors)
        tamperedData.append(0x0A)
        try tamperedData.write(to: tamperedSensors, options: .atomic)
        let beforeTamperInstall = try Data(contentsOf: zipURL)
        XCTAssertThrowsError(try CaptureAnalysisArchive.installReconstructedAltitude(
            rerun, in: zipURL, extractedDirectory: tamperDirectory
        ))
        XCTAssertEqual(try Data(contentsOf: zipURL), beforeTamperInstall)

        // A document for another capture must be rejected without changing the archive.
        let wrong = try AltitudeFusion.analyze(
            captureId: UUID(), locations: clip.locations, sensors: clip.sensors, generatedAt: rerunAt
        )
        let beforeRejected = try Data(contentsOf: zipURL)
        XCTAssertThrowsError(try CaptureAnalysisArchive.installReconstructedAltitude(wrong, in: zipURL))
        XCTAssertEqual(try Data(contentsOf: zipURL), beforeRejected)
    }

    func testFramePixelCopyFailuresDoNotAllowAppend() {
        XCTAssertTrue(FramePixelCopyResult.copied.allowsAppend)
        XCTAssertFalse(FramePixelCopyResult.missingBaseAddress.allowsAppend)
        XCTAssertFalse(FramePixelCopyResult.contextUnavailable.allowsAppend)
    }

    func testReconstructedVelocityUsesDepthScaleAndCapsGPSFallback() throws {
        let anchor = isoAnchor
        let id = UUID()
        let generatedAt = anchor.addingTimeInterval(10)
        let depthObservation = VisualMotionObservation(
            startTime: anchor,
            endTime: anchor.addingTimeInterval(0.5),
            translationXPixels: 10, translationYPixels: 0,
            depthMeters: 2, focalLengthPixels: 400, focalLengthIsApproximate: false,
            rotationMagnitudeDegrees: 0.5, accelerationRmsG: 0.1,
            hasMotionContext: true
        )
        let fallbackObservation = VisualMotionObservation(
            startTime: anchor.addingTimeInterval(0.5),
            endTime: anchor.addingTimeInterval(1.0),
            translationXPixels: 4, translationYPixels: 0,
            fallbackDistanceMeters: 0.4, fallbackSource: .gps,
            rotationMagnitudeDegrees: 0.5, accelerationRmsG: 0.1,
            hasMotionContext: true
        )
        let skipped = VisualMotionObservation(
            startTime: anchor.addingTimeInterval(1.0),
            endTime: anchor.addingTimeInterval(1.5),
            translationXPixels: 0, translationYPixels: 0
        )
        let document = try ReconstructedVelocityAnalyzer.analyze(
            captureId: id, generatedAt: generatedAt,
            observations: [depthObservation, fallbackObservation, skipped],
            videoDurationSeconds: 1.6
        )
        XCTAssertEqual(document.samples.count, 2)
        XCTAssertEqual(document.summary.skippedObservationCount, 1)
        XCTAssertEqual(document.samples[0].method, .lidarDepthFlow)
        XCTAssertEqual(document.samples[0].distanceMeters, 0.05, accuracy: 1e-12)
        XCTAssertEqual(document.samples[0].estimatedSpeedMetersPerSecond, 0.1, accuracy: 1e-12)
        XCTAssertEqual(document.samples[0].imageTranslationDirectionDegrees, 90, accuracy: 1e-9)
        XCTAssertEqual(document.samples[0].depthMeters, 2)
        XCTAssertEqual(document.samples[0].confidence, 0.38, accuracy: 1e-12)
        XCTAssertEqual(document.samples[0].quality, .low)
        XCTAssertEqual(document.samples[1].method, .gpsScaledFlow)
        XCTAssertEqual(document.samples[1].estimatedSpeedMetersPerSecond, 0.8, accuracy: 1e-12)
        XCTAssertEqual(document.samples[1].confidence, 0.16, accuracy: 1e-12)
        XCTAssertEqual(document.samples[1].quality, .low)
        XCTAssertEqual(document.samples[1].imageTranslationDirectionDegrees, 90, accuracy: 1e-9)
        XCTAssertNil(document.samples[1].depthMeters)
        XCTAssertEqual(document.summary.totalDistanceMeters, 0.45, accuracy: 1e-12)
        XCTAssertEqual(document.summary.meanSpeedMetersPerSecond, 0.45, accuracy: 1e-12)
        XCTAssertEqual(document.summary.depthBackedCount, 1)
        XCTAssertEqual(document.summary.gpsScaledCount, 1)
        XCTAssertEqual(document.summary.quality, .low)
        XCTAssertTrue(document.dataSources.contains("lidar.depth_mean"))
        XCTAssertTrue(document.dataSources.contains("location.gps_speed_scale"))
        XCTAssertFalse(document.dataSources.contains { $0.contains("orientation") || $0.contains("heading") })
        XCTAssertTrue(document.summary.warnings.contains { $0.contains("not a visual displacement estimate") })
        XCTAssertLessThanOrEqual(document.summary.maximumConfidence, 0.45)
        let csv = String(decoding: CaptureCSV.reconstructedVelocityCSV(document.samples, captureStart: anchor), as: UTF8.self)
        let lines = csv.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines.first, CaptureCSV.reconstructedVelocityHeader)
        XCTAssertTrue(lines[1].hasSuffix(",low,lidar_depth_assisted_flow"))
        XCTAssertTrue(lines[2].hasSuffix(",low,gps_speed_scaled_flow"))
        XCTAssertFalse(lines[0].contains("world_direction_deg"))
        XCTAssertTrue(lines[0].contains("image_translation_direction_deg"))
    }

    func testVelocityArchiveInstallPreservesOriginalsAndMergesSummaryWithAltitude() throws {
        let anchor = isoAnchor
        let id = UUID()
        let start = anchor
        let end = anchor.addingTimeInterval(2)
        var clip = CaptureSampleClip()
        for index in 0...4 {
            clip.locations.append(LocationSample(
                timestamp: anchor.addingTimeInterval(Double(index) * 0.5),
                latitude: 10.7769, longitude: 106.7009,
                altitude: 100.2 + Double(index) * 0.3,
                horizontalAccuracy: 5, verticalAccuracy: 3, speed: 1, course: 90
            ))
        }
        for index in 0...20 {
            clip.sensors.append(altitudeSensorSample(
                at: anchor.addingTimeInterval(Double(index) * 0.1), relativeAltitude: Double(index) * 0.1
            ))
        }
        let options = CaptureOptions(
            recordLocation: true, recordOrientation: false, recordSensors: true, videoEnabled: false,
            sensorSampleRateHz: 20, preRollSeconds: 0, postRollSeconds: 0
        )
        let draft = makeDraft(id: id, options: options, samples: clip, start: start, end: end)
        let directory = try makeTempDirectory("velocity-analysis")
        defer { try? FileManager.default.removeItem(at: directory) }
        let zipURL = directory.appendingPathComponent("velocity.zip")
        let built = try CaptureBuilder.build(draft: draft, zipURL: zipURL)
        let originalManifest = built.manifest
        let originalReader = try ZipArchiveReader(url: zipURL)
        var originalData: [String: Data] = [:]
        for file in originalManifest.files { originalData[file.path] = try originalReader.data(for: file.path) }
        XCTAssertFalse(CaptureAnalysisArchive.hasReconstructedVelocity(originalManifest))

        let altitudeDoc = try AltitudeFusion.analyze(
            captureId: id, locations: clip.locations, sensors: clip.sensors, generatedAt: anchor.addingTimeInterval(20)
        )
        _ = try CaptureAnalysisArchive.installReconstructedAltitude(altitudeDoc, in: zipURL)
        let observation = VisualMotionObservation(
            startTime: anchor, endTime: anchor.addingTimeInterval(0.5),
            translationXPixels: 10, translationYPixels: 0, depthMeters: 2,
            focalLengthPixels: 400, focalLengthIsApproximate: false
        )
        let velocityDoc = try ReconstructedVelocityAnalyzer.analyze(
            captureId: id, generatedAt: anchor.addingTimeInterval(30),
            observations: [observation], videoDurationSeconds: 2
        )
        let installed = try CaptureAnalysisArchive.installReconstructedVelocity(
            velocityDoc, in: zipURL, modificationDate: anchor.addingTimeInterval(30)
        )
        XCTAssertEqual(installed.manifest.files.count, originalManifest.files.count + 5)
        XCTAssertTrue(CaptureAnalysisArchive.hasReconstructedVelocity(installed.manifest))
        let reader = try ZipArchiveReader(url: zipURL)
        for (path, data) in originalData { XCTAssertEqual(try reader.data(for: path), data) }
        for file in installed.manifest.files {
            XCTAssertEqual(try reader.data(for: file.path).count, file.byteSize)
            XCTAssertEqual(SHA256.hexDigest(try reader.data(for: file.path)), file.sha256)
        }
        var summaryDoc = try DateCoding.decodeJSON(
            SpatialAnalysisSummaryDocument.self,
            from: try reader.data(for: CaptureAnalysisArchive.spatialAnalysisSummaryPath)
        )
        XCTAssertEqual(summaryDoc.analyses.count, 2)
        XCTAssertEqual(Set(summaryDoc.analyses.map { $0.kind }), ["reconstructed_altitude", "reconstructed_velocity"])
        let velocityEntry = try XCTUnwrap(summaryDoc.analyses.first { $0.kind == "reconstructed_velocity" })
        XCTAssertEqual(velocityEntry.status, "experimental")
        XCTAssertEqual(velocityEntry.sampleCount, 1)
        XCTAssertEqual(velocityEntry.derivedFiles, [
            CaptureAnalysisArchive.reconstructedVelocityJSONPath,
            CaptureAnalysisArchive.reconstructedVelocityCSVPath,
            CaptureAnalysisArchive.spatialAnalysisSummaryPath
        ])
        let decodedVelocity = try DateCoding.decodeJSON(
            ReconstructedVelocityDocument.self,
            from: try reader.data(for: CaptureAnalysisArchive.reconstructedVelocityJSONPath)
        )
        XCTAssertEqual(decodedVelocity.samples.count, 1)
        XCTAssertEqual(decodedVelocity.summary.totalDistanceMeters, 0.05, accuracy: 1e-12)

        // Rerunning altitude must keep the velocity entry and its JSON/CSV instead of replacing the shared index.
        let rerunAltitude = try AltitudeFusion.analyze(
            captureId: id, locations: clip.locations, sensors: clip.sensors, generatedAt: anchor.addingTimeInterval(45)
        )
        let reinstalled = try CaptureAnalysisArchive.installReconstructedAltitude(
            rerunAltitude, in: zipURL, modificationDate: anchor.addingTimeInterval(45)
        )
        XCTAssertEqual(reinstalled.manifest.files.count, originalManifest.files.count + 5)
        let afterRerun = try ZipArchiveReader(url: zipURL)
        summaryDoc = try DateCoding.decodeJSON(
            SpatialAnalysisSummaryDocument.self,
            from: try afterRerun.data(for: CaptureAnalysisArchive.spatialAnalysisSummaryPath)
        )
        XCTAssertEqual(summaryDoc.analyses.count, 2)
        XCTAssertEqual(Set(summaryDoc.analyses.map { $0.kind }), ["reconstructed_altitude", "reconstructed_velocity"])
        XCTAssertEqual(try afterRerun.data(for: CaptureAnalysisArchive.reconstructedVelocityJSONPath), try reader.data(for: CaptureAnalysisArchive.reconstructedVelocityJSONPath))
        for (path, data) in originalData { XCTAssertEqual(try afterRerun.data(for: path), data) }
        XCTAssertEqual(Set(afterRerun.paths).count, afterRerun.paths.count)

        // Reinstalling velocity must replace its own files and leave exactly one merged entry per kind.
        let afterVelocityRerun = try CaptureAnalysisArchive.installReconstructedVelocity(
            velocityDoc, in: zipURL, modificationDate: anchor.addingTimeInterval(50)
        )
        XCTAssertEqual(afterVelocityRerun.manifest.files.count, originalManifest.files.count + 5)
        let velocityRerunReader = try ZipArchiveReader(url: zipURL)
        let summaryAfterVelocityRerun = try DateCoding.decodeJSON(
            SpatialAnalysisSummaryDocument.self,
            from: try velocityRerunReader.data(for: CaptureAnalysisArchive.spatialAnalysisSummaryPath)
        )
        XCTAssertEqual(summaryAfterVelocityRerun.analyses.count, 2)
        XCTAssertEqual(Set(summaryAfterVelocityRerun.analyses.map { $0.kind }), ["reconstructed_altitude", "reconstructed_velocity"])
        for (path, data) in originalData { XCTAssertEqual(try velocityRerunReader.data(for: path), data) }

        // Reverse install order on a fresh archive: velocity first, then altitude, must also preserve both entries.
        let reverseURL = directory.appendingPathComponent("velocity-reverse.zip")
        // A second CaptureBuilder call stamps metadata.json with a new exportedAt, so snapshot
        // this fresh archive's own originals rather than comparing it with the first build.
        let reverseBuilt = try CaptureBuilder.build(draft: draft, zipURL: reverseURL)
        let reverseOriginalReader = try ZipArchiveReader(url: reverseURL)
        var reverseOriginalData: [String: Data] = [:]
        for file in reverseBuilt.manifest.files { reverseOriginalData[file.path] = try reverseOriginalReader.data(for: file.path) }
        _ = try CaptureAnalysisArchive.installReconstructedVelocity(velocityDoc, in: reverseURL)
        let afterReverse = try CaptureAnalysisArchive.installReconstructedAltitude(altitudeDoc, in: reverseURL)
        XCTAssertEqual(afterReverse.manifest.files.count, reverseBuilt.manifest.files.count + 5)
        let reverseReader = try ZipArchiveReader(url: reverseURL)
        let reverseSummary = try DateCoding.decodeJSON(
            SpatialAnalysisSummaryDocument.self,
            from: try reverseReader.data(for: CaptureAnalysisArchive.spatialAnalysisSummaryPath)
        )
        XCTAssertEqual(reverseSummary.analyses.count, 2)
        XCTAssertEqual(Set(reverseSummary.analyses.map { $0.kind }), ["reconstructed_altitude", "reconstructed_velocity"])
        for (path, data) in reverseOriginalData { XCTAssertEqual(try reverseReader.data(for: path), data) }
    }
    func testTitleAndFileComponentFormatting() {
        let date = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(CaptureNaming.timestampFileComponent(date: date, timeZone: TimeZone(secondsFromGMT: 0)!), "19700101-000000")
        XCTAssertEqual(DateCoding.iso8601String(from: date), "1970-01-01T00:00:00.000Z")
        XCTAssertEqual(CaptureSummaryBuilder.normalizeHeading(-10), 350)
        XCTAssertEqual(CaptureSummaryBuilder.shortestDelta(from: 350, to: 10), 20)
    }
}

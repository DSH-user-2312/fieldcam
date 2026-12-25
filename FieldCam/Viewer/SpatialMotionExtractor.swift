import Foundation
import AVFoundation
import Vision

struct SpatialMotionExtractorOutput: Sendable {
    let observations: [VisualMotionObservation]
    let videoDurationSeconds: Double
    let sampledFrameCount: Int
}

enum SpatialMotionExtractorError: Error, LocalizedError {
    case invalidVideo
    case noReadableFrames

    var errorDescription: String? {
        switch self {
        case .invalidVideo: return "This video has no usable duration for spatial analysis."
        case .noReadableFrames: return "FieldCam could not read enough video frames for spatial analysis."
        }
    }
}

/// On-device frame-pair extraction for phase 3. It never writes to the video or sidecar files.
/// Work is bounded to at most 120 sampled frames; long videos simply use a wider interval.
enum SpatialMotionExtractor {
    static let maximumSampledFrameCount = 120
    static let minimumIntervalSeconds = 0.5
    static let maximumImageEdge = 480.0
    static let fallbackHorizontalFieldOfViewDegrees = 65.0

    static func extract(
        mediaURL: URL,
        window: CaptureWindow,
        depth: DepthRecordingIndexDocument?,
        locationSamples: [LocationSample],
        sensorSamples: [SensorSample],
        progress: ((Double) -> Void)? = nil
    ) throws -> SpatialMotionExtractorOutput {
        let asset = AVURLAsset(url: mediaURL)
        let duration = CMTimeGetSeconds(asset.duration)
        guard duration.isFinite, duration >= 0.2 else { throw SpatialMotionExtractorError.invalidVideo }

        let interval = max(minimumIntervalSeconds, duration / Double(maximumSampledFrameCount - 1))
        var times: [Double] = [0]
        var t = interval
        while t < duration - 0.05, times.count < maximumSampledFrameCount - 1 {
            times.append(t)
            t += interval
        }
        if let last = times.last, duration - last > 0.05 {
            times.append(min(duration - 0.001, max(0, duration - 0.01)))
        }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maximumImageEdge, height: maximumImageEdge)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.05, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)

        var observations: [VisualMotionObservation] = []
        var previousImage: CGImage?
        var previousSeconds: Double?
        var readableFrames = 0

        for (index, requestedSeconds) in times.enumerated() {
            if Task.isCancelled { throw CancellationError() }
            var actual = CMTime.zero
            let requested = CMTime(seconds: requestedSeconds, preferredTimescale: 600)
            guard let image = try? generator.copyCGImage(at: requested, actualTime: &actual) else { continue }
            let actualSeconds = CMTimeGetSeconds(actual)
            guard actualSeconds.isFinite else { continue }
            readableFrames += 1

            if let previousImage, let previousSeconds,
               actualSeconds > previousSeconds + 0.01,
               let translation = translationalMotion(from: previousImage, to: image) {
                let startDate = window.shutter.addingTimeInterval(previousSeconds)
                let endDate = window.shutter.addingTimeInterval(actualSeconds)
                let motion = motionContext(
                    start: startDate, end: endDate, samples: sensorSamples
                )
                let gpsSpeed = gpsSpeedContext(start: startDate, end: endDate, samples: locationSamples)
                let depthValue = meanDepth(
                    start: startDate, end: endDate, midpoint: startDate.addingTimeInterval((actualSeconds - previousSeconds) / 2),
                    in: depth
                )
                let focal = focalLength(for: image, depth: depth)
                observations.append(VisualMotionObservation(
                    startTime: startDate,
                    endTime: endDate,
                    translationXPixels: Double(translation.x),
                    translationYPixels: Double(translation.y),
                    depthMeters: depthValue,
                    focalLengthPixels: focal?.pixels,
                    focalLengthIsApproximate: focal?.isApproximate ?? true,
                    fallbackDistanceMeters: gpsSpeed.map { $0 * (actualSeconds - previousSeconds) },
                    fallbackSource: gpsSpeed == nil ? nil : .gps,
                    rotationMagnitudeDegrees: motion.rotationDegrees,
                    accelerationRmsG: motion.accelerationRmsG,
                    hasMotionContext: motion.hasSamples
                ))
            }
            previousImage = image
            previousSeconds = actualSeconds
            progress?(Double(index + 1) / Double(max(1, times.count)))
        }

        guard readableFrames >= 2, !observations.isEmpty else { throw SpatialMotionExtractorError.noReadableFrames }
        return SpatialMotionExtractorOutput(
            observations: observations,
            videoDurationSeconds: duration,
            sampledFrameCount: readableFrames
        )
    }

    /// Returns the translation that aligns the newer image onto the previous image. This is a
    /// 2D image-registration value only: its sign convention and relation to camera motion must
    /// be validated on controlled recordings before it is used as a movement direction.
    private static func translationalMotion(from previous: CGImage, to current: CGImage) -> CGPoint? {
        let request = VNTranslationalImageRegistrationRequest(targetedCGImage: current, options: [:])
        let handler = VNImageRequestHandler(cgImage: previous, options: [:])
        do { try handler.perform([request]) } catch { return nil }
        guard let observation = request.results?.first else { return nil }
        let transform = observation.alignmentTransform
        guard transform.tx.isFinite, transform.ty.isFinite else { return nil }
        return CGPoint(x: transform.tx, y: transform.ty)
    }

    private static func motionContext(start: Date, end: Date, samples: [SensorSample]) -> (rotationDegrees: Double, accelerationRmsG: Double, hasSamples: Bool) {
        let range = timeRange(samples, start: start, end: end, timestamp: { $0.timestamp })
        guard !range.isEmpty else { return (0, 0, false) }
        let interval = samples[range]
        let rotationSquared = interval.reduce(0.0) { $0 + $1.rotationRateMagnitudeRadS * $1.rotationRateMagnitudeRadS }
        let rotationRateRms = sqrt(rotationSquared / Double(interval.count))
        let accelerationSquared = interval.reduce(0.0) { $0 + $1.userAccelerationMagnitudeG * $1.userAccelerationMagnitudeG }
        return (
            rotationRateRms * end.timeIntervalSince(start) * 180 / .pi,
            sqrt(accelerationSquared / Double(interval.count)),
            true
        )
    }

    private static func gpsSpeedContext(start: Date, end: Date, samples: [LocationSample]) -> Double? {
        let range = timeRange(samples, start: start, end: end, timestamp: { $0.timestamp })
        let velocities = samples[range].map(\.speed).filter { $0.isFinite && $0 >= 0 }
        if !velocities.isEmpty { return velocities.reduce(0, +) / Double(velocities.count) }
        // A 1 Hz GPS stream can miss a half-second registration interval; borrow the nearest fix only.
        let midpoint = start.addingTimeInterval(end.timeIntervalSince(start) / 2)
        guard let nearest = nearestSample(to: midpoint, in: samples, timestamp: { $0.timestamp }),
              nearest.speed.isFinite, nearest.speed >= 0,
              abs(nearest.timestamp.timeIntervalSince(midpoint)) <= 1.5 else { return nil }
        return nearest.speed
    }

    private static func meanDepth(start: Date, end: Date, midpoint: Date, in depth: DepthRecordingIndexDocument?) -> Double? {
        guard let depth else { return nil }
        let range = timeRange(depth.frames, start: start, end: end, timestamp: { $0.timestamp })
        let inInterval = depth.frames[range].compactMap(\.meanDepthMeters)
        if !inInterval.isEmpty { return inInterval.reduce(0, +) / Double(inInterval.count) }
        guard let nearest = nearestSample(to: midpoint, in: depth.frames, timestamp: { $0.timestamp }),
              abs(nearest.timestamp.timeIntervalSince(midpoint)) <= 0.25 else { return nil }
        return nearest.meanDepthMeters
    }

    /// The capture sidecars are chronological. Binary-search the inclusive [start, end] range so
    /// each of the up-to-119 intervals does not scan all 50,000 possible samples.
    private static func timeRange<T>(_ samples: [T], start: Date, end: Date, timestamp: (T) -> Date) -> Range<Int> {
        let lower = firstIndex(in: samples) { timestamp($0) >= start }
        let upper = firstIndex(in: samples) { timestamp($0) > end }
        return lower..<max(lower, upper)
    }

    private static func firstIndex<T>(in samples: [T], where predicate: (T) -> Bool) -> Int {
        var low = 0
        var high = samples.count
        while low < high {
            let middle = (low + high) / 2
            if predicate(samples[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }

    private static func nearestSample<T>(to date: Date, in samples: [T], timestamp: (T) -> Date) -> T? {
        guard !samples.isEmpty else { return nil }
        let upper = firstIndex(in: samples) { timestamp($0) >= date }
        if upper == 0 { return samples[0] }
        if upper == samples.count { return samples[samples.count - 1] }
        return abs(timestamp(samples[upper - 1]).timeIntervalSince(date)) <= abs(timestamp(samples[upper]).timeIntervalSince(date)) ? samples[upper - 1] : samples[upper]
    }

    private static func focalLength(for image: CGImage, depth: DepthRecordingIndexDocument?) -> (pixels: Double, isApproximate: Bool)? {
        let maximumEdge = Double(max(image.width, image.height))
        if let intrinsics = depth?.intrinsics,
           intrinsics.referenceWidth > 0, intrinsics.referenceHeight > 0,
           intrinsics.fxPixels.isFinite, intrinsics.fyPixels.isFinite,
           intrinsics.fxPixels > 0, intrinsics.fyPixels > 0 {
            let referenceEdge = Double(max(intrinsics.referenceWidth, intrinsics.referenceHeight))
            let scale = maximumEdge / referenceEdge
            let focal = (intrinsics.fxPixels + intrinsics.fyPixels) / 2 * scale
            if focal.isFinite, focal > 20 { return (focal, false) }
        }
        let halfFieldOfView = fallbackHorizontalFieldOfViewDegrees / 2 * .pi / 180
        let focal = maximumEdge / (2 * tan(halfFieldOfView))
        return focal.isFinite && focal > 20 ? (focal, true) : nil
    }
}

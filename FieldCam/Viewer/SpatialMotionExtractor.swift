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
        orientationSamples: [OrientationSample],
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
                let orientation = nearestOrientation(to: startDate.addingTimeInterval((actualSeconds - previousSeconds) / 2), in: orientationSamples)
                let gps = gpsContext(start: startDate, end: endDate, samples: locationSamples)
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
                    fallbackDistanceMeters: gps.validSpeedMetersPerSecond.map { $0 * (actualSeconds - previousSeconds) },
                    fallbackSource: gps.validSpeedMetersPerSecond == nil ? nil : .gps,
                    headingDegrees: orientation?.trueHeadingDegrees,
                    gpsCourseDegrees: gps.courseDegrees,
                    rotationMagnitudeDegrees: motion.rotationDegrees,
                    accelerationRmsG: motion.accelerationRmsG,
                    hasMotionContext: motion.hasSamples,
                    hasOrientationContext: (orientation?.trueHeadingDegrees ?? -1) >= 0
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

    /// Returns the alignment translation that moves the newer image onto the previous image.
    /// With a right-moving camera the scene shifts left in the new image, so this translation
    /// points in the camera's movement direction in the upright image plane.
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
        let interval = samples.filter { $0.timestamp >= start && $0.timestamp <= end }
        guard !interval.isEmpty else { return (0, 0, false) }
        let rotationSquared = interval.reduce(0.0) { $0 + $1.rotationRateMagnitudeRadS * $1.rotationRateMagnitudeRadS }
        let rotationRateRms = sqrt(rotationSquared / Double(interval.count))
        let accelerationSquared = interval.reduce(0.0) { $0 + $1.userAccelerationMagnitudeG * $1.userAccelerationMagnitudeG }
        return (
            rotationRateRms * end.timeIntervalSince(start) * 180 / .pi,
            sqrt(accelerationSquared / Double(interval.count)),
            true
        )
    }

    private static func nearestOrientation(to timestamp: Date, in samples: [OrientationSample]) -> OrientationSample? {
        guard !samples.isEmpty else { return nil }
        let target = timestamp.timeIntervalSince1970
        var low = 0
        var high = samples.count
        while low < high {
            let middle = (low + high) / 2
            if samples[middle].timestamp.timeIntervalSince1970 < target { low = middle + 1 } else { high = middle }
        }
        if low == 0 { return samples[0] }
        if low == samples.count { return samples[samples.count - 1] }
        return abs(samples[low - 1].timestamp.timeIntervalSince1970 - target) <= abs(samples[low].timestamp.timeIntervalSince1970 - target) ? samples[low - 1] : samples[low]
    }

    private static func gpsContext(start: Date, end: Date, samples: [LocationSample]) -> (validSpeedMetersPerSecond: Double?, courseDegrees: Double?) {
        let interval = samples.filter { $0.timestamp >= start && $0.timestamp <= end }
        let velocities = interval.map(\.speed).filter { $0.isFinite && $0 >= 0 }
        let course = interval.reversed().first { $0.course.isFinite && $0.course >= 0 }?.course
        if !velocities.isEmpty {
            return (velocities.reduce(0, +) / Double(velocities.count), course)
        }
        // A 1 Hz GPS stream can miss a half-second registration interval; borrow the nearest fix only.
        let midpoint = start.addingTimeInterval(end.timeIntervalSince(start) / 2)
        guard let nearest = nearestLocation(to: midpoint, in: samples),
              nearest.speed.isFinite, nearest.speed >= 0,
              abs(nearest.timestamp.timeIntervalSince(midpoint)) <= 1.5 else { return (nil, course) }
        return (nearest.speed, course ?? (nearest.course.isFinite && nearest.course >= 0 ? nearest.course : nil))
    }

    private static func nearestLocation(to timestamp: Date, in samples: [LocationSample]) -> LocationSample? {
        guard !samples.isEmpty else { return nil }
        let target = timestamp.timeIntervalSince1970
        var low = 0
        var high = samples.count
        while low < high {
            let middle = (low + high) / 2
            if samples[middle].timestamp.timeIntervalSince1970 < target { low = middle + 1 } else { high = middle }
        }
        if low == 0 { return samples[0] }
        if low == samples.count { return samples[samples.count - 1] }
        return abs(samples[low - 1].timestamp.timeIntervalSince1970 - target) <= abs(samples[low].timestamp.timeIntervalSince1970 - target) ? samples[low - 1] : samples[low]
    }

    private static func meanDepth(start: Date, end: Date, midpoint: Date, in depth: DepthRecordingIndexDocument?) -> Double? {
        guard let depth else { return nil }
        let inInterval = depth.frames.filter { $0.timestamp >= start && $0.timestamp <= end }.compactMap(\.meanDepthMeters)
        if !inInterval.isEmpty {
            return inInterval.reduce(0, +) / Double(inInterval.count)
        }
        let nearest = depth.frames.min { abs($0.timestamp.timeIntervalSince(midpoint)) < abs($1.timestamp.timeIntervalSince(midpoint)) }
        guard let nearest, abs(nearest.timestamp.timeIntervalSince(midpoint)) <= 0.25 else { return nil }
        return nearest.meanDepthMeters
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

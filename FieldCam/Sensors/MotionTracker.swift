import Foundation
import Combine
import CoreMotion

/// Streams CoreMotion device-motion and barometer readings as normalized SensorSamples.
/// The callback fires on a private serial queue; callers are responsible for hopping to the main queue.
final class MotionTracker: ObservableObject {
    private let motionManager = CMMotionManager()
    private let altimeter = CMAltimeter()
    private let motionQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.fieldcam.motion"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private let altimeterQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.fieldcam.altimeter"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        return queue
    }()

    private let stateLock = NSLock()
    private var pressureHPa: Double?
    private var relativeAltitudeMeters: Double?

    @Published private(set) var isAvailable: Bool = true
    @Published private(set) var hasBarometer: Bool = CMAltimeter.isRelativeAltitudeAvailable()
    private(set) var currentRateHz: Double = 0

    var onSample: ((SensorSample) -> Void)?

    var isDeviceMotionAvailable: Bool {
        motionManager.isDeviceMotionAvailable
    }

    func start(rateHz: Double) {
        stop()
        guard motionManager.isDeviceMotionAvailable else {
            isAvailable = false
            return
        }
        isAvailable = true
        let clampedRate = max(1.0, min(rateHz, 100.0))
        currentRateHz = clampedRate
        motionManager.deviceMotionUpdateInterval = 1.0 / clampedRate

        if CMAltimeter.isRelativeAltitudeAvailable() {
            altimeter.startRelativeAltitudeUpdates(to: altimeterQueue) { [weak self] data, _ in
                guard let self = self, let data = data else { return }
                self.stateLock.lock()
                self.pressureHPa = data.pressure.doubleValue * 10.0 // kPa -> hPa
                self.relativeAltitudeMeters = data.relativeAltitude.doubleValue
                self.stateLock.unlock()
            }
        }

        let frames = CMMotionManager.availableAttitudeReferenceFrames()
        let frame: CMAttitudeReferenceFrame = frames.contains(.xMagneticNorthZVertical) ? .xMagneticNorthZVertical : .xArbitraryZVertical
        motionManager.startDeviceMotionUpdates(using: frame, to: motionQueue) { [weak self] motion, _ in
            guard let self = self, let motion = motion else { return }
            self.stateLock.lock()
            let pressure = self.pressureHPa
            let relativeAltitude = self.relativeAltitudeMeters
            self.stateLock.unlock()
            let sample = Self.makeSample(from: motion, pressureHPa: pressure, relativeAltitude: relativeAltitude)
            self.onSample?(sample)
        }
    }

    func stop() {
        if motionManager.isDeviceMotionActive {
            motionManager.stopDeviceMotionUpdates()
        }
        if CMAltimeter.isRelativeAltitudeAvailable() {
            altimeter.stopRelativeAltitudeUpdates()
        }
        stateLock.lock()
        pressureHPa = nil
        relativeAltitudeMeters = nil
        stateLock.unlock()
        currentRateHz = 0
    }

    private static func normalizeSigned(_ degrees: Double) -> Double {
        let value = (degrees + 180).truncatingRemainder(dividingBy: 360)
        let normalized = value < 0 ? value + 360 : value
        return normalized - 180
    }

    private static func normalizeYaw(_ degrees: Double) -> Double {
        let value = degrees.truncatingRemainder(dividingBy: 360)
        return value < 0 ? value + 360 : value
    }

    private static func makeSample(from motion: CMDeviceMotion, pressureHPa: Double?, relativeAltitude: Double?) -> SensorSample {
        let attitude = motion.attitude
        let radiansToDegrees = 180.0 / Double.pi
        let field = motion.magneticField
        return SensorSample(
            timestamp: Date(),
            userAccelerationXG: motion.userAcceleration.x,
            userAccelerationYG: motion.userAcceleration.y,
            userAccelerationZG: motion.userAcceleration.z,
            gravityXG: motion.gravity.x,
            gravityYG: motion.gravity.y,
            gravityZG: motion.gravity.z,
            rotationRateXRadS: motion.rotationRate.x,
            rotationRateYRadS: motion.rotationRate.y,
            rotationRateZRadS: motion.rotationRate.z,
            magneticFieldXMicrotesla: field.field.x,
            magneticFieldYMicrotesla: field.field.y,
            magneticFieldZMicrotesla: field.field.z,
            magneticFieldAccuracy: Int(field.accuracy.rawValue),
            attitudeRollDegrees: normalizeSigned(attitude.roll * radiansToDegrees),
            attitudePitchDegrees: normalizeSigned(attitude.pitch * radiansToDegrees),
            attitudeYawDegrees: normalizeYaw(attitude.yaw * radiansToDegrees),
            pressureHectopascals: pressureHPa,
            relativeAltitudeMeters: relativeAltitude
        )
    }
}

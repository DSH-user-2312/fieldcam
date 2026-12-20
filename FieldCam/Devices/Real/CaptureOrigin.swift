import Foundation

/// Production builds always capture from real device hardware.
enum CaptureOrigin {
    static let source: CaptureSource = .device
    static let simulationInfo: SimulationInfo? = nil
}

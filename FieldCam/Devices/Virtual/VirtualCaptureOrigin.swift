import Foundation

/// Captures produced by the virtual-device target are provenance-labelled simulated.
enum CaptureOrigin {
    static let source: CaptureSource = .simulated
    static var simulationInfo: SimulationInfo? { VirtualDeviceConfiguration.shared.simulationInfo }
}

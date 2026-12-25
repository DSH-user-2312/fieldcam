import Foundation

/// Disk-space planning shared by recording and capture packaging.
///
/// The live movie, LiDAR depth stream and telemetry logs are already on disk while a
/// recording runs. Packaging writes a second copy of the payload into the capture ZIP while
/// those sources are still present, so the free-space requirement must include every recorded
/// stream. Text sidecars can expand while they are converted; the historical six-times telemetry
/// allowance is kept as a floor. All arithmetic saturates instead of overflowing.
public enum CaptureStorageBudget {
    public static let minimumHeadroomBytes: Int64 = 128 * 1024 * 1024
    public static let telemetryExpansionFactor: Int64 = 6

    /// Bytes that must remain available to finish packaging `payloadBytes` of already-written
    /// media/depth plus `telemetryBytes` of raw JSON-Lines logs.
    public static func requiredFreeBytes(payloadBytes: Int64, telemetryBytes: Int64) -> Int64 {
        let payload = max(0, payloadBytes)
        let telemetry = max(0, telemetryBytes)
        let (expanded, multiplicationOverflow) = telemetry.multipliedReportingOverflow(by: telemetryExpansionFactor)
        let telemetryAllowance = multiplicationOverflow ? Int64.max : expanded
        let headroom = max(minimumHeadroomBytes, telemetryAllowance)
        let (required, additionOverflow) = payload.addingReportingOverflow(headroom)
        return additionOverflow ? Int64.max : required
    }

    /// The same requirement when the caller has only the live recording counters.
    public static func requiredFreeBytes(videoBytes: Int64, depthBytes: Int64, telemetryBytes: Int64) -> Int64 {
        let payload = adding(max(0, videoBytes), max(0, depthBytes))
        return requiredFreeBytes(payloadBytes: payload, telemetryBytes: telemetryBytes)
    }

    /// Up-front budget for `save`: the archive copy plus the worst-case staging copy (when a
    /// filesystem cannot hard-link and must copy), plus the same telemetry/fixed headroom.
    public static func requiredFreeBytesIncludingStagingCopy(payloadBytes: Int64, telemetryBytes: Int64) -> Int64 {
        let payload = max(0, payloadBytes)
        return adding(requiredFreeBytes(payloadBytes: payload, telemetryBytes: telemetryBytes), payload)
    }

    public static func requiredFreeBytesIncludingStagingCopy(for draft: CaptureDraft) -> Int64 {
        requiredFreeBytesIncludingStagingCopy(payloadBytes: payloadBytes(for: draft), telemetryBytes: telemetryBytes(for: draft))
    }

    public static func requiredFreeBytesIncludingStagingCopy(videoBytes: Int64, depthBytes: Int64, telemetryBytes: Int64) -> Int64 {
        let payload = adding(max(0, videoBytes), max(0, depthBytes))
        return requiredFreeBytesIncludingStagingCopy(payloadBytes: payload, telemetryBytes: telemetryBytes)
    }

    /// Size of the file-backed or in-memory payload that will be written into the archive.
    public static func payloadBytes(for draft: CaptureDraft) -> Int64 {
        var total: Int64
        if let mediaURL = draft.mediaFileURL {
            total = fileSize(at: mediaURL)
        } else {
            total = Int64(draft.mediaData.count)
        }
        if draft.kind == .video, draft.options.recordLiDARDepth, let depth = draft.depthRecording {
            total = adding(total, Int64(depth.expectedByteLength))
        }
        if let thumbnail = draft.thumbnailJPEG {
            total = adding(total, Int64(thumbnail.count))
        }
        return total
    }

    public static func telemetryBytes(for draft: CaptureDraft) -> Int64 {
        guard let log = draft.telemetryLog else { return 0 }
        var total: Int64 = 0
        for url in log.allFileURLs {
            total = adding(total, fileSize(at: url))
        }
        return total
    }

    /// The preflight requirement for a complete capture, before staging or rebuilding its ZIP.
    public static func requiredFreeBytes(for draft: CaptureDraft) -> Int64 {
        requiredFreeBytes(payloadBytes: payloadBytes(for: draft), telemetryBytes: telemetryBytes(for: draft))
    }

    private static func fileSize(at url: URL) -> Int64 {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else { return 0 }
        return size.int64Value
    }

    /// Saturating Int64 addition shared by storage accounting and live recording counters.
    public static func adding(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int64.max : sum
    }
}

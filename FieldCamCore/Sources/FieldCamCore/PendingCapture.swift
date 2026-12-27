import Foundation

/// A fully staged capture waiting for ZIP assembly. It lives under the library's Pending/ directory,
/// so a crash during packaging does not destroy the recording. `draft` contains only staged file
/// URLs plus all capture metadata; the envelope is written last with an atomic write.
public struct PendingCaptureEnvelope: Codable, Sendable {
    public var schemaVersion: Int
    public var stagedAt: Date
    public var draft: CaptureDraft

    public init(schemaVersion: Int = 1, stagedAt: Date = Date(), draft: CaptureDraft) {
        self.schemaVersion = schemaVersion
        self.stagedAt = stagedAt
        self.draft = draft
    }
}

public struct CaptureRecoveryReport: Equatable, Sendable {
    public var recoveredCaptureIDs: [UUID]
    public var clearedCaptureIDs: [UUID]
    public var failedCaptureIDs: [UUID]
    public var failures: [String]

    public init(recoveredCaptureIDs: [UUID] = [], clearedCaptureIDs: [UUID] = [], failedCaptureIDs: [UUID] = [], failures: [String] = []) {
        self.recoveredCaptureIDs = recoveredCaptureIDs
        self.clearedCaptureIDs = clearedCaptureIDs
        self.failedCaptureIDs = failedCaptureIDs
        self.failures = failures
    }

    public var recoveredCount: Int { recoveredCaptureIDs.count }
    public var clearedCount: Int { clearedCaptureIDs.count }
    public var failedCount: Int { failedCaptureIDs.count }
}

public enum PendingCaptureStagingError: Error, LocalizedError, Equatable {
    case missingSource(String)
    case pendingAlreadyExists
    case unsupportedSchema(Int)
    case missingStagedMedia
    case missingStagedTelemetry
    case missingStagedDepth

    public var errorDescription: String? {
        switch self {
        case .missingSource(let name): return "A recording source is missing: \(name)."
        case .pendingAlreadyExists: return "A durable pending snapshot already exists for this capture and was left untouched."
        case .unsupportedSchema(let version): return "Pending capture has an unsupported schema version: \(version)."
        case .missingStagedMedia: return "The staged capture has no media file."
        case .missingStagedTelemetry: return "The staged capture has no telemetry directory."
        case .missingStagedDepth: return "The staged capture has no depth data file."
        }
    }
}

/// Crash-safe staging for `CaptureLibrary.save`. The staged files use hard links when the default
/// temp directory and Documents live on the same volume (normal on iOS); otherwise it copies once.
enum PendingCaptureStaging {
    static let journalFileName = "pending.json"
    static let mediaFileName = "media.bin"
    static let telemetryDirectoryName = "telemetry"
    static let depthFileName = "depth_frames.bin"

    static func stage(draft: CaptureDraft, directoryURL: URL, allowCopy: Bool = true) throws {
        let fm = FileManager.default
        // Never replace an existing recoverable snapshot. Build a sibling and promote only when complete.
        guard !fm.fileExists(atPath: directoryURL.path) else { throw PendingCaptureStagingError.pendingAlreadyExists }
        let stagingURL = directoryURL.deletingLastPathComponent()
            .appendingPathComponent(".\(directoryURL.lastPathComponent).staging-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingURL, withIntermediateDirectories: true)
        do {
            var staged = draft
            let mediaURL = stagingURL.appendingPathComponent(mediaFileName)
            if let source = draft.mediaFileURL {
                guard fm.fileExists(atPath: source.path) else { throw PendingCaptureStagingError.missingSource(source.lastPathComponent) }
                try linkOrCopy(from: source, to: mediaURL, allowCopy: allowCopy)
            } else {
                guard !draft.mediaData.isEmpty else { throw CaptureBuilderError.emptyMedia }
                try draft.mediaData.write(to: mediaURL, options: .atomic)
            }
            staged.mediaFileURL = mediaURL
            staged.mediaData = Data()

            if let log = draft.telemetryLog {
                let telemetryDirectory = stagingURL.appendingPathComponent(telemetryDirectoryName, isDirectory: true)
                try fm.createDirectory(at: telemetryDirectory, withIntermediateDirectories: true)
                // Telemetry files are named for the running recorder's UUID until capture time.
                // Re-key every stream to the capture UUID here; `loadDraft` restores those links.
                let stagedLog = CaptureTelemetryLog(directoryURL: telemetryDirectory, id: draft.id)
                for (source, destination) in zip(log.allFileURLs, stagedLog.allFileURLs) {
                    guard fm.fileExists(atPath: source.path) else {
                        throw PendingCaptureStagingError.missingSource(source.lastPathComponent)
                    }
                    try linkOrCopy(from: source, to: destination, allowCopy: allowCopy)
                }
                staged.telemetryLog = stagedLog
            }

            if var depth = draft.depthRecording {
                guard fm.fileExists(atPath: depth.frameFileURL.path) else { throw PendingCaptureStagingError.missingSource(depth.frameFileURL.lastPathComponent) }
                let destination = stagingURL.appendingPathComponent(depthFileName)
                try linkOrCopy(from: depth.frameFileURL, to: destination, allowCopy: allowCopy)
                depth.frameFileURL = destination
                staged.depthRecording = depth
            }

            let envelope = PendingCaptureEnvelope(draft: staged)
            let data = try DateCoding.encodeJSON(envelope, prettyPrinted: false)
            try data.write(to: stagingURL.appendingPathComponent(journalFileName), options: .atomic)
            // Validate the snapshot before it becomes visible as the capture's pending record.
            _ = try loadDraft(from: stagingURL)
            try fm.moveItem(at: stagingURL, to: directoryURL)
        } catch {
            try? fm.removeItem(at: stagingURL)
            throw error
        }
    }

    /// Decode a complete pending capture and rebase all staged URLs onto this directory. The saved
    /// envelope is never trusted for filesystem paths; it only contributes the capture metadata.
    static func loadDraft(from directoryURL: URL) throws -> CaptureDraft {
        let fm = FileManager.default
        let envelope = try DateCoding.decodeJSON(
            PendingCaptureEnvelope.self,
            from: try Data(contentsOf: directoryURL.appendingPathComponent(journalFileName))
        )
        guard envelope.schemaVersion == 1 else { throw PendingCaptureStagingError.unsupportedSchema(envelope.schemaVersion) }
        var draft = envelope.draft
        let mediaURL = directoryURL.appendingPathComponent(mediaFileName)
        guard fm.fileExists(atPath: mediaURL.path) else { throw PendingCaptureStagingError.missingStagedMedia }
        draft.mediaFileURL = mediaURL
        draft.mediaData = Data()
        if draft.telemetryLog != nil {
            let telemetryDirectory = directoryURL.appendingPathComponent(telemetryDirectoryName, isDirectory: true)
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: telemetryDirectory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                throw PendingCaptureStagingError.missingStagedTelemetry
            }
            // v1.4.0 staged telemetry under the recorder's UUID while writing canonical URLs into
            // pending.json. Resolve those already-stranded snapshots by role suffix; never guess
            // if a suffix is ambiguous, and never delete the snapshot on a resolution failure.
            draft.telemetryLog = try resolvedTelemetryLog(directoryURL: telemetryDirectory, draftID: draft.id)
        }
        if var depth = draft.depthRecording {
            let depthURL = directoryURL.appendingPathComponent(depthFileName)
            guard fm.fileExists(atPath: depthURL.path) else { throw PendingCaptureStagingError.missingStagedDepth }
            depth.frameFileURL = depthURL
            draft.depthRecording = depth
        }
        return draft
    }

    /// Returns the expected capture-ID URLs when present, otherwise accepts the sole legacy
    /// recorder-ID file for each stream role. This recovers snapshots created by v1.4.0's
    /// mismatched staging names without weakening the all-streams validation for new saves.
    private static func resolvedTelemetryLog(directoryURL: URL, draftID: UUID) throws -> CaptureTelemetryLog {
        let fm = FileManager.default
        let canonical = CaptureTelemetryLog(directoryURL: directoryURL, id: draftID)
        let expectedURLs = canonical.allFileURLs
        let missing = expectedURLs.filter { !fm.fileExists(atPath: $0.path) }
        if missing.isEmpty { return canonical }
        // Legacy fallback is all-or-nothing. Mixing canonical and external names, or mixing
        // recorder UUIDs, would mean the snapshot came from different staging runs.
        guard missing.count == expectedURLs.count else {
            throw PendingCaptureStagingError.missingSource(missing[0].lastPathComponent)
        }
        let children = (try? fm.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: nil, options: [])) ?? []
        var resolved = canonical
        var legacyID: UUID?
        for index in expectedURLs.indices {
            let expected = expectedURLs[index]
            let suffix = String(expected.lastPathComponent.dropFirst(draftID.uuidString.count))
            let candidates = children.filter { !$0.hasDirectoryPath && $0.lastPathComponent.hasSuffix(suffix) }
            guard candidates.count == 1,
                  let candidateID = UUID(uuidString: String(candidates[0].lastPathComponent.dropLast(suffix.count))) else {
                throw PendingCaptureStagingError.missingSource(expected.lastPathComponent)
            }
            if let legacyID {
                guard legacyID == candidateID else {
                    throw PendingCaptureStagingError.missingSource(expected.lastPathComponent)
                }
            } else {
                legacyID = candidateID
            }
            switch index {
            case 0: resolved.locationURL = candidates[0]
            case 1: resolved.headingURL = candidates[0]
            case 2: resolved.orientationURL = candidates[0]
            case 3: resolved.sensorURL = candidates[0]
            case 4: resolved.estimatedVelocityURL = candidates[0]
            default: break
            }
        }
        return resolved
    }

    private static func linkOrCopy(from source: URL, to destination: URL, allowCopy: Bool = true) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        do {
            try fm.linkItem(at: source, to: destination)
        } catch {
            guard allowCopy else { throw error }
            try fm.copyItem(at: source, to: destination)
        }
    }
}

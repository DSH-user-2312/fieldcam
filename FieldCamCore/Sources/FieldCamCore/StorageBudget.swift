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

/// Byte counts for disposable cache/temp data and protected recovery snapshots.
public struct CaptureCacheUsage: Equatable, Sendable {
    public var temporaryBytes: Int64
    public var partialArchiveBytes: Int64
    /// Full-size hidden archive copies left behind by an interrupted altitude/motion replace.
    public var orphanedAnalysisArchiveBytes: Int64
    public var orphanedStagingBytes: Int64
    public var pendingRecoveryBytes: Int64
    public var pendingRecoveryCount: Int

    public init(temporaryBytes: Int64 = 0, partialArchiveBytes: Int64 = 0, orphanedStagingBytes: Int64 = 0, pendingRecoveryBytes: Int64 = 0, pendingRecoveryCount: Int = 0, orphanedAnalysisArchiveBytes: Int64 = 0) {
        self.temporaryBytes = temporaryBytes
        self.partialArchiveBytes = partialArchiveBytes
        self.orphanedAnalysisArchiveBytes = orphanedAnalysisArchiveBytes
        self.orphanedStagingBytes = orphanedStagingBytes
        self.pendingRecoveryBytes = pendingRecoveryBytes
        self.pendingRecoveryCount = pendingRecoveryCount
    }

    /// Safe to remove without touching saved captures, exports, thumbnails or recovery snapshots.
    public var reclaimableBytes: Int64 {
        CaptureStorageBudget.adding(
            temporaryBytes,
            CaptureStorageBudget.adding(
                partialArchiveBytes,
                CaptureStorageBudget.adding(orphanedStagingBytes, orphanedAnalysisArchiveBytes)
            )
        )
    }

    public var hasPendingRecovery: Bool { pendingRecoveryCount > 0 || pendingRecoveryBytes > 0 }
}

public struct CaptureCacheClearResult: Equatable, Sendable {
    public var removedBytes: Int64
    public var discardedPendingCaptures: Int
    public var failures: [String]

    public init(removedBytes: Int64 = 0, discardedPendingCaptures: Int = 0, failures: [String] = []) {
        self.removedBytes = removedBytes
        self.discardedPendingCaptures = discardedPendingCaptures
        self.failures = failures
    }
}

/// Audits and clears only known disposable FieldCam paths. Captures, completed exports and
/// thumbnails are never candidates. Visible Pending/ snapshots are recovery data, not cache:
/// callers must explicitly opt into discarding them after telling the user.
public enum CaptureCache {
    private static let temporaryPrefixes = [
        "FieldCamView", "FieldCam-build-", "FieldCam-depth-", "FieldCam-telemetry-",
        "FieldCam-Rendered-", "FieldCam-Recording-", "FieldCam-VirtualVideo-",
        "fieldcam-analysis-", "fieldcam-velocity-"
    ]

    public static func usage(libraryRoot: URL, temporaryDirectory: URL = FileManager.default.temporaryDirectory) -> CaptureCacheUsage {
        let temporary = temporaryEntries(temporaryDirectory: temporaryDirectory)
        let tmpChildren = directoryChildren(libraryRoot.appendingPathComponent("tmp", isDirectory: true))
        let exportPartials = directoryChildren(libraryRoot.appendingPathComponent("Exports", isDirectory: true)).filter(isExportPartial)
        let pending = pendingEntries(libraryRoot: libraryRoot)
        return CaptureCacheUsage(
            temporaryBytes: totalBytes(of: temporary),
            partialArchiveBytes: totalBytes(of: tmpChildren) + totalBytes(of: exportPartials),
            orphanedStagingBytes: totalBytes(of: pending.orphanedStaging),
            pendingRecoveryBytes: totalBytes(of: pending.captures),
            pendingRecoveryCount: pending.captures.count,
            orphanedAnalysisArchiveBytes: totalBytes(of: orphanedAnalysisArchives(libraryRoot: libraryRoot))
        )
    }

    @discardableResult
    public static func clear(
        libraryRoot: URL,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory,
        includePendingCaptures: Bool = false
    ) -> CaptureCacheClearResult {
        var result = CaptureCacheClearResult()
        for entry in temporaryEntries(temporaryDirectory: temporaryDirectory) {
            remove(entry, result: &result)
        }
        for entry in directoryChildren(libraryRoot.appendingPathComponent("tmp", isDirectory: true)) {
            remove(entry, result: &result)
        }
        for entry in directoryChildren(libraryRoot.appendingPathComponent("Exports", isDirectory: true)).filter(isExportPartial) {
            remove(entry, result: &result)
        }
        for entry in orphanedAnalysisArchives(libraryRoot: libraryRoot) {
            remove(entry, result: &result)
        }
        let pending = pendingEntries(libraryRoot: libraryRoot)
        for entry in pending.orphanedStaging {
            remove(entry, result: &result)
        }
        if includePendingCaptures {
            for entry in pending.captures {
                if remove(entry, result: &result) { result.discardedPendingCaptures += 1 }
            }
        }
        return result
    }

    private static func temporaryEntries(temporaryDirectory: URL) -> [URL] {
        directoryChildren(temporaryDirectory).filter { url in
            temporaryPrefixes.contains { url.lastPathComponent.hasPrefix($0) }
        }
    }

    private static func pendingEntries(libraryRoot: URL) -> (captures: [URL], orphanedStaging: [URL]) {
        let children = directoryChildren(libraryRoot.appendingPathComponent("Pending", isDirectory: true))
        let staging = children.filter { $0.lastPathComponent.hasPrefix(".") }
        // Hidden staging directories are leftovers from a stage that was never promoted; only
        // visible UUID directories are recovery candidates. Hidden non-staging files are left alone.
        return (children.filter { !$0.lastPathComponent.hasPrefix(".") && isDirectory($0) },
                staging.filter { $0.lastPathComponent.contains(".staging-") && isDirectory($0) })
    }

    private static let analysisArchiveSuffixes = [".analysis.zip", ".velocity.zip"]

    /// Hidden sibling outputs from `CaptureAnalysisArchive` are named
    /// `.<capture UUID>-<attempt UUID>.analysis.zip` or `.velocity.zip`. They are disposable
    /// only if the complete two-UUID naming pattern is present; unrelated hidden capture files
    /// must never be swept up by Clear Cache.
    private static func orphanedAnalysisArchives(libraryRoot: URL) -> [URL] {
        let captures = libraryRoot.appendingPathComponent("Captures", isDirectory: true)
        return directoryChildren(captures).filter { url in
            guard !isDirectory(url) else { return false }
            let name = url.lastPathComponent
            guard name.hasPrefix(".") else { return false }
            for suffix in analysisArchiveSuffixes where name.hasSuffix(suffix) {
                let stem = String(name.dropFirst().dropLast(suffix.count))
                guard stem.count == 73 else { continue }
                let divider = stem.index(stem.startIndex, offsetBy: 36)
                guard stem[divider] == "-" else { continue }
                let first = String(stem[..<divider])
                let second = String(stem[stem.index(after: divider)...])
                if UUID(uuidString: first) != nil, UUID(uuidString: second) != nil { return true }
            }
            return false
        }
    }

    private static func isExportPartial(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        return name.hasPrefix(".") && name.hasSuffix(".partial") && !isDirectory(url)
    }

    private static func directoryChildren(_ url: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [])) ?? []
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue
    }

    private static func fileBytes(_ url: URL) -> Int64 {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else { return 0 }
        return size.int64Value
    }

    private static func totalFileBytes(_ url: URL) -> Int64 {
        if !isDirectory(url) { return fileBytes(url) }
        var total: Int64 = 0
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil) else { return 0 }
        while let child = enumerator.nextObject() as? URL {
            if !isDirectory(child) { total = CaptureStorageBudget.adding(total, fileBytes(child)) }
        }
        return total
    }

    private static func totalBytes(of urls: [URL]) -> Int64 {
        urls.reduce(0) { CaptureStorageBudget.adding($0, totalFileBytes($1)) }
    }

    @discardableResult
    private static func remove(_ url: URL, result: inout CaptureCacheClearResult) -> Bool {
        let bytes = totalFileBytes(url)
        do {
            try FileManager.default.removeItem(at: url)
            result.removedBytes = CaptureStorageBudget.adding(result.removedBytes, bytes)
            return true
        } catch {
            if result.failures.count < 8 { result.failures.append(error.localizedDescription) }
            return false
        }
    }
}

import Foundation
import Combine

@MainActor
final class LibraryStore: ObservableObject {
    let library: CaptureLibrary

    @Published private(set) var records: [CaptureRecord] = []
    @Published private(set) var isSaving = false
    @Published private(set) var saveProgress: Double?
    @Published private(set) var isExporting = false
    @Published private(set) var isRecoveringPendingCaptures = false
    @Published private(set) var isClearingCache = false
    @Published private(set) var cacheUsage = CaptureCacheUsage()
    @Published private(set) var startupWarning: String?

    /// Kept so a new save waits for launch-time pending-capture recovery and cannot race it.
    private var pendingRecoveryTask: Task<Void, Never>?

    init() {
        let root = Self.defaultRootURL()
        if let opened = try? CaptureLibrary(rootURL: root) {
            self.library = opened
            self.records = opened.records
        } else {
            // Extremely unlikely, but never crash at launch: fall back to a temporary library.
            let fallbackRoot = FileManager.default.temporaryDirectory.appendingPathComponent("FieldCam-fallback", isDirectory: true)
            let opened = try! CaptureLibrary(rootURL: fallbackRoot)
            self.library = opened
            self.records = opened.records
            self.startupWarning = "Documents storage was unavailable. Captures are being kept in temporary storage for this session."
        }
        if self.library.pendingCaptureCount > 0 {
            isRecoveringPendingCaptures = true
            pendingRecoveryTask = Task { [weak self] in await self?.finishPendingRecovery() }
        }
    }

    /// Rebuilds any capture whose ZIP packaging was interrupted, then refreshes the library. The
    /// staged `Pending/` inputs stay for the next launch if recovery fails.
    private func finishPendingRecovery() async {
        let root = library.rootURL
        DiagnosticJournal.shared.record("recovery", "started pending=\(library.pendingCaptureCount)")
        let report = await Task.detached(priority: .userInitiated) { () -> CaptureRecoveryReport in
            guard let background = try? CaptureLibrary(rootURL: root) else {
                return CaptureRecoveryReport(failures: ["The capture library could not be reopened for pending-capture recovery."])
            }
            return background.recoverPendingCaptures(availableCapacity: { DeviceStorage.availableBytes(at: root) })
        }.value
        reload()
        if report.recoveredCount > 0 {
            DiagnosticJournal.shared.record("recovery", "recovered=\(report.recoveredCount) cleared=\(report.clearedCount) failed=\(report.failedCount)")
            startupWarning = "Recovered \(report.recoveredCount) capture\(report.recoveredCount == 1 ? "" : "s") from an interrupted ZIP packaging."
        }
        if report.failedCount > 0 || !report.failures.isEmpty {
            let detail = report.failures.first.map { " \($0)" } ?? ""
            DiagnosticJournal.shared.record("recovery", "failed=\(report.failedCount) reasons=\(report.failures.joined(separator: " | "))", level: .error)
            startupWarning = "\(report.failedCount) interrupted capture\(report.failedCount == 1 ? "" : "s") could not be recovered yet.\(detail) The staged data is still stored and will be retried next launch."
        }
        isRecoveringPendingCaptures = false
    }

    static func defaultRootURL() -> URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("FieldCam", isDirectory: true)
    }

    func reload() {
        try? library.reload()
        records = library.records
    }

    /// Builds and stores the capture ZIP off the main thread, then refreshes the published list.
    func save(draft: CaptureDraft) async throws -> CaptureRecord {
        if let pendingRecoveryTask { await pendingRecoveryTask.value }
        isSaving = true
        saveProgress = 0
        defer {
            isSaving = false
            saveProgress = nil
        }
        let root = library.rootURL
        let progressHandler: (Double) -> Void = { [weak self] value in
            Task { @MainActor [weak self] in
                guard let self, self.isSaving else { return }
                self.saveProgress = max(self.saveProgress ?? 0, min(1, max(0, value)))
            }
        }
        let record = try await Task.detached(priority: .userInitiated) {
            let backgroundLibrary = try CaptureLibrary(rootURL: root)
            return try backgroundLibrary.save(
                draft: draft, progress: progressHandler,
                availableCapacity: { DeviceStorage.availableBytes(at: root) }
            )
        }.value
        reload()
        return record
    }

    /// Scan only known FieldCam temporary/cache locations off the main thread.
    func refreshCacheUsage() {
        let root = library.rootURL
        Task { [weak self] in
            let usage = await Task.detached(priority: .utility) {
                CaptureCache.usage(libraryRoot: root)
            }.value
            guard !Task.isCancelled else { return }
            self?.cacheUsage = usage
        }
    }

    /// Clears disposable cache data. By default it protects recoverable Pending/ snapshots.
    /// includePendingCaptures is the explicit destructive opt-in supplied by the confirmation UI.
    func clearCache(includePendingCaptures: Bool, foregroundBusy: Bool) async -> CaptureCacheClearResult {
        if foregroundBusy || isSaving || isExporting || isRecoveringPendingCaptures || isClearingCache {
            return CaptureCacheClearResult(failures: ["Wait for the active camera, viewer, save, export, or recovery operation to finish."])
        }
        isClearingCache = true
        defer { isClearingCache = false }
        let root = library.rootURL
        let outcome = await Task.detached(priority: .userInitiated) { () -> (CaptureCacheClearResult, CaptureCacheUsage) in
            let background = try? CaptureLibrary(rootURL: root)
            let result = background?.clearCache(includePendingCaptures: includePendingCaptures)
                ?? CaptureCacheClearResult(failures: ["The capture library could not be reopened for cache cleanup."])
            return (result, CaptureCache.usage(libraryRoot: root))
        }.value
        cacheUsage = outcome.1
        if includePendingCaptures && outcome.0.discardedPendingCaptures > 0 && library.pendingCaptureCount == 0 {
            startupWarning = nil
        }
        return outcome.0
    }

    func exportAll() async throws -> LibraryExportResult {
        isExporting = true
        defer { isExporting = false }
        let root = library.rootURL
        let result = try await Task.detached(priority: .userInitiated) {
            let backgroundLibrary = try CaptureLibrary(rootURL: root)
            return try backgroundLibrary.exportAll()
        }.value
        reload()
        return result
    }

    /// Exports only the selected captures into one ZIP (optionally password-protected).
    func exportSelection(ids: Set<UUID>, password: String? = nil) async throws -> LibraryExportResult {
        isExporting = true
        defer { isExporting = false }
        let root = library.rootURL
        let selected = ids
        let result = try await Task.detached(priority: .userInitiated) {
            let backgroundLibrary = try CaptureLibrary(rootURL: root)
            return try backgroundLibrary.exportSelection(selected, password: password)
        }.value
        reload()
        return result
    }

    func delete(id: UUID) throws {
        try library.delete(id: id)
        reload()
    }

    func delete(ids: Set<UUID>) throws {
        for id in ids {
            if library.record(withID: id) != nil {
                try library.delete(id: id)
            }
        }
        reload()
    }

    func rename(id: UUID, title: String) throws {
        try library.rename(id: id, title: title)
        reload()
    }

    func markExportedToPhotos(id: UUID) {
        try? library.markExportedToPhotos(id: id)
        reload()
    }

    /// An in-archive analysis rewrite can change the ZIP byte size without changing capture data.
    func syncArchiveByteSize(id: UUID, byteSize: Int64) throws {
        try library.updateZipByteSize(id: id, byteSize: byteSize)
        reload()
    }

    func zipURL(for record: CaptureRecord) -> URL {
        library.zipURL(for: record)
    }

    func thumbnailURL(for record: CaptureRecord) -> URL? {
        library.thumbnailURL(for: record)
    }

    var totalZipBytes: Int64 {
        records.reduce(0) { $0 + $1.zipByteSize }
    }

    var totalExportBytes: Int64 {
        library.totalExportBytes
    }

    var latestThumbnailURL: URL? {
        guard let first = records.first else { return nil }
        return library.thumbnailURL(for: first)
    }
}

/// What the OS says can still be written to the volume holding a URL.
enum DeviceStorage {
    static func availableBytes(at url: URL) -> Int64? {
        var candidates: [Int64] = []
        if let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey]) {
            if let important = values.volumeAvailableCapacityForImportantUsage { candidates.append(important) }
            if let actual = values.volumeAvailableCapacity { candidates.append(Int64(actual)) }
        }
        if let attributes = try? FileManager.default.attributesOfFileSystem(forPath: url.path),
           let free = attributes[.systemFreeSize] as? NSNumber {
            candidates.append(free.int64Value)
        }
        return candidates.min()
    }
}

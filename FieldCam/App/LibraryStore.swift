import Foundation
import Combine

@MainActor
final class LibraryStore: ObservableObject {
    let library: CaptureLibrary

    @Published private(set) var records: [CaptureRecord] = []
    @Published private(set) var isSaving = false
    @Published private(set) var isExporting = false
    @Published private(set) var startupWarning: String?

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
        isSaving = true
        defer { isSaving = false }
        let root = library.rootURL
        let record = try await Task.detached(priority: .userInitiated) {
            let backgroundLibrary = try CaptureLibrary(rootURL: root)
            return try backgroundLibrary.save(draft: draft)
        }.value
        reload()
        return record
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

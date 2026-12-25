import Foundation

public enum CaptureLibraryError: Error, LocalizedError {
    case notFound(UUID)
    case invalidTitle
    case noCaptures
    case missingArchive(String)
    case insufficientStorage(requiredBytes: Int64, availableBytes: Int64)

    public var errorDescription: String? {
        switch self {
        case .notFound(let id): return "Capture \(id.uuidString) was not found in the library."
        case .invalidTitle: return "A capture title cannot be empty."
        case .noCaptures: return "There are no captures to export."
        case .missingArchive(let name): return "Capture archive is missing: \(name)"
        case .insufficientStorage(let requiredBytes, let availableBytes):
            return "Not enough free space to package this capture: \(requiredBytes) bytes required, \(max(0, availableBytes)) bytes available. Free up space, then reopen FieldCam to retry."
        }
    }
}

public struct LibraryIndex: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var updatedAt: Date
    public var records: [CaptureRecord]

    public init(schemaVersion: Int = 1, updatedAt: Date = Date(), records: [CaptureRecord] = []) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.records = records
    }
}

public struct ExportCaptureEntry: Codable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var createdAt: Date
    public var kind: CaptureKind
    public var source: CaptureSource
    public var durationSeconds: Double
    public var archivePath: String
    public var zipByteSize: Int64
    public var mediaPath: String
    public var mediaSHA256: String
    public var sampleCounts: CaptureSampleCounts
    public var hasLocation: Bool
    public var hasOrientation: Bool
    public var hasSensors: Bool
    public var simulationScenario: SimulationScenario?
    public var simulationSeed: UInt64?
    public var notes: String?
}

public struct ExportManifest: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var generator: String
    public var exportedAt: Date
    public var captureCount: Int
    public var totalCaptureZipBytes: Int64
    public var archiveName: String
    public var captures: [ExportCaptureEntry]
}

public struct LibraryExportResult: Sendable {
    public let url: URL
    public let captureCount: Int
    public let archiveBytes: Int
    public let exportedAt: Date
    public let omittedCaptureIDs: [UUID]
}

/// Durable on-disk capture library. Layout under `rootURL`:
/// - `Captures/<uuid>.zip`   complete capture archives (source of truth)
/// - `Thumbnails/<uuid>.jpg` small previews used by the library grid
/// - `Exports/`            generated "export all" archives
/// - `Pending/<uuid>/`      crash-safe staged captures awaiting packaging or cleanup
/// - `library.json`         ordered capture index
public final class CaptureLibrary {
    /// Returns currently available bytes on the volume holding the library. `nil` means capacity
    /// could not be determined; callers may still rely on the build's own write-error handling.
    public typealias StorageCapacityProvider = () -> Int64?

    /// Serializes save/recovery across `CaptureLibrary` instances in this process. The app mostly
    /// uses one background instance per operation; this closes the remaining multi-instance race.
    private static let mutationLock = NSLock()

    public let rootURL: URL
    public let capturesDirectoryURL: URL
    public let thumbnailsDirectoryURL: URL
    public let exportsDirectoryURL: URL
    public let pendingDirectoryURL: URL
    public let indexURL: URL
    public private(set) var records: [CaptureRecord] = []

    public init(rootURL: URL) throws {
        self.rootURL = rootURL
        self.capturesDirectoryURL = rootURL.appendingPathComponent("Captures", isDirectory: true)
        self.thumbnailsDirectoryURL = rootURL.appendingPathComponent("Thumbnails", isDirectory: true)
        self.exportsDirectoryURL = rootURL.appendingPathComponent("Exports", isDirectory: true)
        self.pendingDirectoryURL = rootURL.appendingPathComponent("Pending", isDirectory: true)
        self.indexURL = rootURL.appendingPathComponent("library.json")
        let fm = FileManager.default
        for directory in [rootURL, capturesDirectoryURL, thumbnailsDirectoryURL, exportsDirectoryURL, pendingDirectoryURL] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try load()
    }

    // MARK: Loading and persistence

    private func load() throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: indexURL.path) {
            do {
                let data = try Data(contentsOf: indexURL)
                let index = try DateCoding.decodeJSON(LibraryIndex.self, from: data)
                records = index.records
            } catch {
                // Keep a copy of an unreadable index for diagnostics instead of failing app launch.
                let backupName = "library.corrupt-\(Int(Date().timeIntervalSince1970)).json"
                let backupURL = rootURL.appendingPathComponent(backupName)
                try? fm.removeItem(at: backupURL)
                try? fm.copyItem(at: indexURL, to: backupURL)
                records = []
            }
        }
        if reconcileMissingArchives() || !fm.fileExists(atPath: indexURL.path) {
            try persist()
        }
    }

    public func reload() throws {
        try load()
    }

    private func persist() throws {
        records.sort { lhs, rhs in
            if lhs.createdAt == rhs.createdAt { return lhs.id.uuidString > rhs.id.uuidString }
            return lhs.createdAt > rhs.createdAt
        }
        let index = LibraryIndex(schemaVersion: 1, updatedAt: Date(), records: records)
        let data = try DateCoding.encodeJSON(index, prettyPrinted: true)
        try data.write(to: indexURL, options: .atomic)
    }

    /// Drops index entries whose archive file no longer exists. Returns true when anything changed.
    @discardableResult
    public func reconcileMissingArchives() -> Bool {
        let fm = FileManager.default
        let before = records.count
        records.removeAll { record in
            !fm.fileExists(atPath: zipURL(for: record).path)
        }
        records.sort { lhs, rhs in
            if lhs.createdAt == rhs.createdAt { return lhs.id.uuidString > rhs.id.uuidString }
            return lhs.createdAt > rhs.createdAt
        }
        return records.count != before
    }

    // MARK: Lookup helpers

    public func record(withID id: UUID) -> CaptureRecord? {
        records.first { $0.id == id }
    }

    public func zipURL(for record: CaptureRecord) -> URL {
        capturesDirectoryURL.appendingPathComponent(record.zipFileName)
    }

    public func zipURL(forID id: UUID) -> URL {
        capturesDirectoryURL.appendingPathComponent("\(id.uuidString).zip")
    }

    public func thumbnailURL(for record: CaptureRecord) -> URL? {
        guard let name = record.thumbnailFileName, !name.isEmpty else { return nil }
        let url = thumbnailsDirectoryURL.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func thumbnailURL(forID id: UUID) -> URL? {
        guard let record = record(withID: id) else { return nil }
        return thumbnailURL(for: record)
    }

    public var totalZipBytes: Int64 {
        records.reduce(0) { $0 + $1.zipByteSize }
    }

    public var totalExportBytes: Int64 {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: exportsDirectoryURL, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for url in urls {
            if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) {
                total += Int64(size)
            }
        }
        return total
    }

    /// Cache accounting serialized with save/recovery so a cleanup cannot race a pending rebuild.
    public func cacheUsage(temporaryDirectory: URL = FileManager.default.temporaryDirectory) -> CaptureCacheUsage {
        Self.mutationLock.lock()
        defer { Self.mutationLock.unlock() }
        return CaptureCache.usage(libraryRoot: rootURL, temporaryDirectory: temporaryDirectory)
    }

    /// Removes allow-listed disposable files. Saved captures, completed exports and thumbnails
    /// are never touched. Pending recovery captures require an explicit opt-in from the user.
    @discardableResult
    public func clearCache(
        includePendingCaptures: Bool = false,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory
    ) -> CaptureCacheClearResult {
        Self.mutationLock.lock()
        defer { Self.mutationLock.unlock() }
        return CaptureCache.clear(
            libraryRoot: rootURL, temporaryDirectory: temporaryDirectory,
            includePendingCaptures: includePendingCaptures
        )
    }

    // MARK: Mutations

    /// Number of durable staging entries currently awaiting packaging, recovery or cleanup.
    public var pendingCaptureCount: Int {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(
            at: pendingDirectoryURL, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        )) ?? []
        return urls.reduce(0) { count, url in
            var isDirectory: ObjCBool = false
            return fm.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue ? count + 1 : count
        }
    }

    /// Stages the draft in `Pending/<id>/` first, so a crash or termination during ZIP assembly can
    /// never destroy the only copy of the recording. The staged entry is removed only after the
    /// final archive and `library.json` have both been committed.
    @discardableResult
    public func save(
        draft: CaptureDraft, progress: ((Double) -> Void)? = nil,
        availableCapacity: StorageCapacityProvider? = nil
    ) throws -> CaptureRecord {
        Self.mutationLock.lock()
        defer { Self.mutationLock.unlock() }
        progress?(0.01)
        let pendingURL = pendingDirectoryURL.appendingPathComponent(draft.id.uuidString, isDirectory: true)
        // Check before staging: a filesystem without hard-link support copies the payload while
        // staging, then the ZIP needs another copy. If even that worst case does not fit, try a
        // link-only snapshot solely to preserve the capture, then fail before writing the archive.
        let budget = CaptureStorageBudget.requiredFreeBytesIncludingStagingCopy(for: draft)
        if let availableCapacity, let availableBytes = availableCapacity(), availableBytes < budget {
            try? PendingCaptureStaging.stage(draft: draft, directoryURL: pendingURL, allowCopy: false)
            throw CaptureLibraryError.insufficientStorage(requiredBytes: budget, availableBytes: availableBytes)
        }
        try PendingCaptureStaging.stage(draft: draft, directoryURL: pendingURL)
        let stagedDraft = try PendingCaptureStaging.loadDraft(from: pendingURL)
        return try publishStagedCapture(
            stagedDraft, pendingDirectoryURL: pendingURL, progress: progress,
            availableCapacity: availableCapacity
        )
    }

    /// Retry every durable pending capture. Already-committed captures only lose their left-over
    /// staging directory; incomplete ones are rebuilt from their staged files and added to the index.
    @discardableResult
    public func recoverPendingCaptures(availableCapacity: StorageCapacityProvider? = nil) -> CaptureRecoveryReport {
        Self.mutationLock.lock()
        defer { Self.mutationLock.unlock() }
        let fm = FileManager.default
        var report = CaptureRecoveryReport()
        let urls = (try? fm.contentsOfDirectory(
            at: pendingDirectoryURL, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        )) ?? []
        for directory in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue,
                  let id = UUID(uuidString: directory.lastPathComponent) else { continue }
            if let existing = record(withID: id), hasIntactCommittedArchive(for: existing) {
                do {
                    try fm.removeItem(at: directory)
                    report.clearedCaptureIDs.append(id)
                } catch {
                    report.failedCaptureIDs.append(id)
                    report.failures.append(error.localizedDescription)
                }
                continue
            }
            do {
                let draft = try PendingCaptureStaging.loadDraft(from: directory)
                _ = try publishStagedCapture(
                    draft, pendingDirectoryURL: directory, availableCapacity: availableCapacity
                )
                report.recoveredCaptureIDs.append(id)
            } catch {
                report.failedCaptureIDs.append(id)
                report.failures.append(error.localizedDescription)
            }
        }
        return report
    }

    /// An index row alone is not enough to clear the only pending copy: the archive must open,
    /// its manifest must decode with the same capture id, and every listed member must exist.
    private func hasIntactCommittedArchive(for record: CaptureRecord) -> Bool {
        guard let reader = try? ZipArchiveReader(url: zipURL(for: record)),
              let manifestData = try? reader.data(for: "manifest.json"),
              let manifest = try? DateCoding.decodeJSON(CaptureManifest.self, from: manifestData),
              manifest.id == record.id else { return false }
        let present = Set(reader.paths)
        guard present.contains(manifest.media.path) else { return false }
        return manifest.files.allSatisfy { present.contains($0.path) }
    }

    /// Builds the archive into a temporary file first, then atomically moves it into the library.
    private func publishStagedCapture(
        _ draft: CaptureDraft, pendingDirectoryURL: URL, progress: ((Double) -> Void)? = nil,
        availableCapacity: StorageCapacityProvider? = nil
    ) throws -> CaptureRecord {
        let fm = FileManager.default
        let id = draft.id
        let temporaryURL = rootURL.appendingPathComponent("tmp", isDirectory: true).appendingPathComponent("\(id.uuidString).zip")
        try fm.createDirectory(at: temporaryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Remove a stale partial archive from a previous crash before measuring free space.
        try? fm.removeItem(at: temporaryURL)

        if let availableCapacity, let availableBytes = availableCapacity() {
            let requiredBytes = CaptureStorageBudget.requiredFreeBytes(for: draft)
            guard availableBytes >= requiredBytes else {
                throw CaptureLibraryError.insufficientStorage(requiredBytes: requiredBytes, availableBytes: availableBytes)
            }
        }

        let built: CaptureBuildResult
        let buildProgress: ((Double) -> Void)? = progress == nil ? nil : { value in
            progress?(0.02 + 0.92 * min(1, max(0, value)))
        }
        do {
            built = try CaptureBuilder.build(draft: draft, zipURL: temporaryURL, progress: buildProgress)
        } catch {
            try? fm.removeItem(at: temporaryURL)
            throw error
        }
        progress?(0.95)
        var record = built.record
        record.zipFileName = "\(id.uuidString).zip"

        let finalZipURL = capturesDirectoryURL.appendingPathComponent(record.zipFileName)
        if fm.fileExists(atPath: finalZipURL.path) {
            try fm.removeItem(at: finalZipURL)
        }
        try fm.moveItem(at: temporaryURL, to: finalZipURL)

        // Library thumbnails live outside the archive so the grid never has to unzip files.
        if let thumbnail = draft.thumbnailJPEG, !thumbnail.isEmpty {
            let thumbnailName = "\(id.uuidString).jpg"
            try thumbnail.write(to: thumbnailsDirectoryURL.appendingPathComponent(thumbnailName), options: .atomic)
            record.thumbnailFileName = thumbnailName
        } else {
            record.thumbnailFileName = nil
        }

        records.removeAll { $0.id == record.id }
        records.append(record)
        do {
            try persist()
        } catch {
            // Roll back so memory and disk stay consistent. Pending staging remains for retry.
            records.removeAll { $0.id == record.id }
            try? fm.removeItem(at: finalZipURL)
            throw error
        }
        progress?(0.98)
        // The archive and index are committed. A leftover pending entry would be cleared on next launch.
        try? fm.removeItem(at: pendingDirectoryURL)
        progress?(1)
        return record
    }

    public func add(_ record: CaptureRecord) throws {
        guard FileManager.default.fileExists(atPath: zipURL(for: record).path) else {
            throw CaptureLibraryError.missingArchive(record.zipFileName)
        }
        records.removeAll { $0.id == record.id }
        records.append(record)
        try persist()
    }

    public func update(_ record: CaptureRecord) throws {
        guard let index = records.firstIndex(where: { $0.id == record.id }) else {
            throw CaptureLibraryError.notFound(record.id)
        }
        records[index] = record
        try persist()
    }

    /// Keeps the index in sync after an optional in-archive post-capture analysis rewrite.
    @discardableResult
    public func updateZipByteSize(id: UUID, byteSize: Int64) throws -> CaptureRecord {
        guard let index = records.firstIndex(where: { $0.id == id }) else {
            throw CaptureLibraryError.notFound(id)
        }
        records[index].zipByteSize = byteSize
        try persist()
        return records[index]
    }

    @discardableResult
    public func rename(id: UUID, title: String) throws -> CaptureRecord {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 120 else { throw CaptureLibraryError.invalidTitle }
        guard let index = records.firstIndex(where: { $0.id == id }) else {
            throw CaptureLibraryError.notFound(id)
        }
        records[index].title = trimmed
        try persist()
        return records[index]
    }

    public func delete(id: UUID) throws {
        guard let index = records.firstIndex(where: { $0.id == id }) else {
            throw CaptureLibraryError.notFound(id)
        }
        let record = records[index]
        let fm = FileManager.default
        let zip = zipURL(for: record)
        if fm.fileExists(atPath: zip.path) { try fm.removeItem(at: zip) }
        if let name = record.thumbnailFileName {
            let thumb = thumbnailsDirectoryURL.appendingPathComponent(name)
            if fm.fileExists(atPath: thumb.path) { try? fm.removeItem(at: thumb) }
        }
        records.remove(at: index)
        try persist()
    }

    public func deleteAll() throws {
        let fm = FileManager.default
        for record in records {
            let zip = zipURL(for: record)
            if fm.fileExists(atPath: zip.path) { try? fm.removeItem(at: zip) }
            if let name = record.thumbnailFileName {
                let thumb = thumbnailsDirectoryURL.appendingPathComponent(name)
                if fm.fileExists(atPath: thumb.path) { try? fm.removeItem(at: thumb) }
            }
        }
        records.removeAll()
        try persist()
    }

    public func markExportedToPhotos(id: UUID, date: Date = Date()) throws {
        guard let index = records.firstIndex(where: { $0.id == id }) else {
            throw CaptureLibraryError.notFound(id)
        }
        records[index].exportedToPhotosAt = date
        try persist()
    }

    // MARK: Export all

    /// Creates one ZIP containing README.txt, export_manifest.json, catalog.csv and every capture ZIP under captures/.
    public func exportAll(toDirectory: URL? = nil, date: Date = Date(), generator: String = CaptureBuilder.generatorName, password: String? = nil) throws -> LibraryExportResult {
        try export(captureIDs: nil, toDirectory: toDirectory, date: date, generator: generator, password: password)
    }

    /// Exports only the selected captures as one ZIP with the same catalog and manifest layout as
    /// exportAll. Optional `password` protects every entry with traditional PKWARE ZipCrypto.
    public func exportSelection(_ captureIDs: Set<UUID>, toDirectory: URL? = nil, date: Date = Date(), generator: String = CaptureBuilder.generatorName, password: String? = nil) throws -> LibraryExportResult {
        try export(captureIDs: captureIDs, toDirectory: toDirectory, date: date, generator: generator, password: password)
    }

    private func export(captureIDs: Set<UUID>?, toDirectory: URL? = nil, date: Date = Date(), generator: String = CaptureBuilder.generatorName, password: String? = nil) throws -> LibraryExportResult {
        let fm = FileManager.default
        let directory = toDirectory ?? exportsDirectoryURL
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)

        let knownIDs = Set(records.map { $0.id })
        let requestedIDs = captureIDs ?? knownIDs
        let selected = records.filter { requestedIDs.contains($0.id) }
        let available = selected.filter { fm.fileExists(atPath: zipURL(for: $0).path) }
        let missingFileIDs = selected.filter { !fm.fileExists(atPath: zipURL(for: $0).path) }.map { $0.id }
        let unknownIDs = captureIDs?.subtracting(knownIDs).sorted { $0.uuidString < $1.uuidString } ?? []
        let omitted = missingFileIDs + unknownIDs
        guard !available.isEmpty else { throw CaptureLibraryError.noCaptures }

        let stamp = CaptureNaming.timestampFileComponent(date: date)
        var archiveName = "FieldCam-Export-\(stamp).zip"
        var suffix = 2
        while fm.fileExists(atPath: directory.appendingPathComponent(archiveName).path) {
            archiveName = "FieldCam-Export-\(stamp)-\(suffix).zip"
            suffix += 1
        }
        let outputURL = directory.appendingPathComponent(archiveName)
        let temporaryURL = directory.appendingPathComponent(".\(archiveName).partial")

        let exportEntries: [ExportCaptureEntry] = available.map { record in
            ExportCaptureEntry(
                id: record.id,
                title: record.title,
                createdAt: record.createdAt,
                kind: record.kind,
                source: record.source,
                durationSeconds: record.durationSeconds,
                archivePath: "captures/\(record.zipFileName)",
                zipByteSize: record.zipByteSize,
                mediaPath: record.mediaPath,
                mediaSHA256: record.mediaSHA256,
                sampleCounts: record.sampleCounts,
                hasLocation: record.hasLocation,
                hasOrientation: record.hasOrientation,
                hasSensors: record.hasSensors,
                simulationScenario: record.simulationScenario,
                simulationSeed: record.simulationSeed,
                notes: record.notes
            )
        }
        let totalZipBytes = available.reduce(Int64(0)) { $0 + $1.zipByteSize }
        let exportManifest = ExportManifest(
            schemaVersion: 1,
            generator: generator,
            exportedAt: date,
            captureCount: available.count,
            totalCaptureZipBytes: totalZipBytes,
            archiveName: archiveName,
            captures: exportEntries
        )

        do {
            let effectivePassword = (password?.isEmpty ?? true) ? nil : password
            let writer = try ZipArchiveWriter(outputURL: temporaryURL, password: effectivePassword)
            try writer.addEntry(path: "README.txt", data: exportReadme(manifest: exportManifest), modificationDate: date, compression: .automatic)
            try writer.addEntry(path: "export_manifest.json", data: try DateCoding.encodeJSON(exportManifest, prettyPrinted: true), modificationDate: date, compression: .automatic)
            try writer.addEntry(path: "catalog.csv", data: catalogCSV(exportEntries), modificationDate: date, compression: .automatic)

            for record in available {
                let zipURL = zipURL(for: record)
                try writer.addEntry(path: "captures/\(record.zipFileName)", fileURL: zipURL, modificationDate: record.createdAt, compression: .store)
            }
            let summary = try writer.finish()
            if fm.fileExists(atPath: outputURL.path) { try fm.removeItem(at: outputURL) }
            try fm.moveItem(at: temporaryURL, to: outputURL)

            for record in available {
                if let index = records.firstIndex(where: { $0.id == record.id }) {
                    records[index].lastExportedAt = date
                }
            }
            try? persist()

            return LibraryExportResult(
                url: outputURL,
                captureCount: available.count,
                archiveBytes: summary.archiveBytes,
                exportedAt: date,
                omittedCaptureIDs: omitted
            )
        } catch {
            try? fm.removeItem(at: temporaryURL)
            throw error
        }
    }

    private func exportReadme(manifest: ExportManifest) -> Data {
        var lines: [String] = []
        lines.append("FieldCam data export")
        lines.append("====================")
        lines.append("")
        lines.append("Archive:        \(manifest.archiveName)")
        lines.append("Exported (UTC): \(DateCoding.iso8601String(from: manifest.exportedAt))")
        lines.append("Generator:      \(manifest.generator)")
        lines.append("Captures:       \(manifest.captureCount) (\(manifest.totalCaptureZipBytes) bytes of capture archives)")
        lines.append("")
        lines.append("Contents")
        lines.append("--------")
        lines.append("README.txt             This file")
        lines.append("export_manifest.json   Machine-readable catalog with export metadata")
        lines.append("catalog.csv            Spreadsheet-friendly one-row-per-capture index")
        lines.append("captures/<id>.zip      One complete FieldCam capture bundle per capture")
        lines.append("")
        lines.append("Each capture archive contains its own manifest.json, README.txt, primary media")
        lines.append("(photo or video), optional thumbnail and data/ files (location, orientation, sensors).")
        lines.append("Extract a capture archive to inspect or process it. Open manifest.json for SHA-256")
        lines.append("hashes and byte sizes of every data and media member.")
        lines.append("")
        lines.append("Captures in this export")
        lines.append("-----------------------")
        for entry in manifest.captures {
            lines.append("- \(DateCoding.iso8601String(from: entry.createdAt))  \(entry.kind.rawValue.uppercased())  \(entry.title)  -> \(entry.archivePath)")
        }
        lines.append("")
        return Data(lines.joined(separator: "\n").utf8)
    }

    private func catalogCSV(_ entries: [ExportCaptureEntry]) -> Data {
        let header = "id,title,created_at_utc,kind,source,duration_s,zip_file,zip_bytes,has_location,has_orientation,has_sensors,location_samples,heading_samples,orientation_samples,sensor_samples,start_latitude,start_longitude,end_latitude,end_longitude,simulated,scenario,seed"
        var lines = [header]
        for e in entries {
            let record = records.first { $0.id == e.id }
            let noteTitle = csvEscape(e.title)
            lines.append([
                e.id.uuidString,
                noteTitle,
                DateCoding.iso8601String(from: e.createdAt),
                e.kind.rawValue,
                e.source.rawValue,
                NumberText.fixed(e.durationSeconds, decimals: 3),
                e.archivePath,
                String(e.zipByteSize),
                e.hasLocation ? "true" : "false",
                e.hasOrientation ? "true" : "false",
                e.hasSensors ? "true" : "false",
                String(e.sampleCounts.locations),
                String(e.sampleCounts.headings),
                String(e.sampleCounts.orientations),
                String(e.sampleCounts.sensors),
                NumberText.optional(record?.startLatitude, decimals: 7),
                NumberText.optional(record?.startLongitude, decimals: 7),
                NumberText.optional(record?.endLatitude, decimals: 7),
                NumberText.optional(record?.endLongitude, decimals: 7),
                e.source == .simulated ? "true" : "false",
                e.simulationScenario?.rawValue ?? "",
                e.simulationSeed.map { String($0) } ?? ""
            ].joined(separator: ","))
        }
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    private func csvEscape(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }
}


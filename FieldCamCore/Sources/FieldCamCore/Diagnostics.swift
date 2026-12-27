import Foundation

public enum DiagnosticLogLevel: String, Codable, Sendable {
    case info, warning, error
}

/// Device/app context stored with a session marker. Do not add capture contents or location data.
public struct DiagnosticSessionInfo: Codable, Equatable, Sendable {
    public var appVersion: String
    public var appBuild: String
    public var model: String
    public var systemName: String
    public var systemVersion: String
    public var sessionID: UUID
    public var startedAt: Date

    public init(appVersion: String, appBuild: String, model: String, systemName: String, systemVersion: String, sessionID: UUID = UUID(), startedAt: Date = Date()) {
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.model = model
        self.systemName = systemName
        self.systemVersion = systemVersion
        self.sessionID = sessionID
        self.startedAt = startedAt
    }
}

public struct DiagnosticCrashReport: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var detectedAt: Date
    public var title: String
    public var body: String

    public init(id: UUID = UUID(), detectedAt: Date = Date(), title: String, body: String) {
        self.id = id
        self.detectedAt = detectedAt
        self.title = title
        self.body = body
    }
}

/// A GitHub new-issue link plus the clipboard fallback needed when the full diagnostic body
/// is too large to put in a URL query.
public struct DiagnosticIssueLink: Equatable, Sendable {
    public let url: URL
    public let bodyWasTruncated: Bool
    public let clipboardText: String?

    public init(url: URL, bodyWasTruncated: Bool, clipboardText: String?) {
        self.url = url
        self.bodyWasTruncated = bodyWasTruncated
        self.clipboardText = clipboardText
    }
}

public enum DiagnosticIssueLinkBuilder {
    public static let newIssueBaseURL = "https://github.com/DSH-user-2312/fieldcam/issues/new"
    public static let maximumURLUTF8Bytes = 6_000
    private static let truncationNotice = "\n\n---\nThe report was shortened to fit in this link. The full diagnostic report is on your clipboard — paste it into this issue body to replace this shortened text.\n"

    public static func make(for report: DiagnosticCrashReport, maximumURLBytes: Int = maximumURLUTF8Bytes) -> DiagnosticIssueLink? {
        guard maximumURLBytes > 0 else { return nil }
        func encodedURL(body: String) -> URL? {
            var components = URLComponents(string: newIssueBaseURL)
            components?.queryItems = [
                URLQueryItem(name: "title", value: report.title),
                URLQueryItem(name: "body", value: body)
            ]
            return components?.url
        }
        if let url = encodedURL(body: report.body), url.absoluteString.utf8.count <= maximumURLBytes {
            return DiagnosticIssueLink(url: url, bodyWasTruncated: false, clipboardText: nil)
        }
        // Binary-search the longest prefix that still leaves a URL within the safe budget.
        var low = 0
        var high = report.body.count
        var best: URL?
        while low <= high {
            let mid = low + (high - low) / 2
            let prefix = String(report.body.prefix(mid))
            let openFences = prefix.components(separatedBy: "```").count - 1
            let body = prefix + (openFences % 2 == 1 ? "\n```" : "") + truncationNotice
            guard let url = encodedURL(body: body) else { return nil }
            if url.absoluteString.utf8.count <= maximumURLUTF8Bytes {
                best = url
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        guard let best else { return nil }
        return DiagnosticIssueLink(url: best, bodyWasTruncated: true, clipboardText: report.body)
    }
}

/// Tiny, local-only diagnostic journal. It deliberately uses one capped log and one capped pending
/// crash report, with no media, sensor samples, precise coordinates, or unbounded archives.
public final class DiagnosticJournal: @unchecked Sendable {
    public static let shared = DiagnosticJournal()

    public static let defaultMaximumLogBytes = 64 * 1024
    public static let defaultMaximumIssueBodyCharacters = 6_000
    public static let messageLimit = 400

    private let lock = NSLock()
    private var directoryURL: URL?
    private let maximumLogBytes: Int
    private let maximumIssueBodyCharacters: Int
    private var currentSession: DiagnosticSessionInfo?

    public init(
        directoryURL: URL? = nil,
        maximumLogBytes: Int = DiagnosticJournal.defaultMaximumLogBytes,
        maximumIssueBodyCharacters: Int = DiagnosticJournal.defaultMaximumIssueBodyCharacters
    ) {
        self.directoryURL = directoryURL
        self.maximumLogBytes = max(512, maximumLogBytes)
        self.maximumIssueBodyCharacters = max(512, maximumIssueBodyCharacters)
        if let directoryURL { prepareDirectoryLocked(directoryURL) }
    }

    /// Configure the app-wide journal. Safe to call again; the last directory wins.
    public func configure(directoryURL: URL) {
        lock.lock()
        defer { lock.unlock() }
        self.directoryURL = directoryURL
        prepareDirectoryLocked(directoryURL)
    }

    private func prepareDirectoryLocked(_ directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private var eventsURL: URL? { directoryURL?.appendingPathComponent("events.log") }
    private var markerURL: URL? { directoryURL?.appendingPathComponent("session-active.json") }
    private var pendingCrashURL: URL? { directoryURL?.appendingPathComponent("pending-crash.json") }

    private func sanitize(_ raw: String) -> String {
        let flattened = raw.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        return String(flattened.prefix(Self.messageLimit))
    }

    /// Append one small log record. The log never exceeds `maximumLogBytes`: oldest bytes are
    /// discarded at a line boundary when the cap is reached.
    public func record(_ category: String, _ message: String, level: DiagnosticLogLevel = .info) {
        lock.lock()
        defer { lock.unlock() }
        guard let directoryURL = self.directoryURL, let eventsURL = self.eventsURL else { return }
        let date = DateCoding.iso8601String(from: Date())
        let line = "[\(date)] [\(level.rawValue.uppercased())] [\(sanitize(category))] \(sanitize(message))\n"
        appendToLogLocked(Data(line.utf8), directoryURL: directoryURL, eventsURL: eventsURL)
    }

    private func appendToLogLocked(_ data: Data, directoryURL: URL, eventsURL: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        var combined = (try? Data(contentsOf: eventsURL)) ?? Data()
        combined.append(data)
        try? boundedLogData(combined).write(to: eventsURL, options: .atomic)
    }

    /// One cap used by every write path, including the launch header. Old bytes are dropped at a
    /// line boundary so a record is never left partially written at the front of the log.
    private func boundedLogData(_ data: Data) -> Data {
        guard data.count > maximumLogBytes else { return data }
        var suffix = data.subdata(in: (data.count - maximumLogBytes)..<data.count)
        if let newline = suffix.firstIndex(of: 0x0A), newline + 1 < suffix.count {
            suffix = suffix.subdata(in: (newline + 1)..<suffix.count)
        }
        return suffix
    }

    private func writeMarkerLocked(_ info: DiagnosticSessionInfo) {
        guard let markerURL = self.markerURL, let data = try? DateCoding.encodeJSON(info, prettyPrinted: false) else { return }
        try? data.write(to: markerURL, options: .atomic)
    }

    /// Must be called once at app launch, before any other journal operation. If the prior
    /// foreground session left its active marker behind, its bounded log becomes a crash report.
    /// Returns an existing pending report even when the new session began cleanly.
    @discardableResult
    public func beginSession(_ info: DiagnosticSessionInfo) -> DiagnosticCrashReport? {
        lock.lock()
        defer { lock.unlock() }
        guard let directoryURL = self.directoryURL, let eventsURL = self.eventsURL,
              let markerURL = self.markerURL, let pendingCrashURL = self.pendingCrashURL else { return nil }
        prepareDirectoryLocked(directoryURL)
        currentSession = info
        let fm = FileManager.default
        let priorInfo: DiagnosticSessionInfo? = (try? Data(contentsOf: markerURL)).flatMap { try? DateCoding.decodeJSON(DiagnosticSessionInfo.self, from: $0) }
        let priorLog = (try? Data(contentsOf: eventsURL)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        var report: DiagnosticCrashReport? = nil
        if let data = try? Data(contentsOf: pendingCrashURL), let existing = try? DateCoding.decodeJSON(DiagnosticCrashReport.self, from: data) {
            report = existing
        }
        if fm.fileExists(atPath: markerURL.path) {
            let previous = priorInfo ?? info
            let fresh = makeCrashReport(previous: previous, previousLog: priorLog)
            if let data = try? DateCoding.encodeJSON(fresh, prettyPrinted: false) {
                try? data.write(to: pendingCrashURL, options: .atomic)
                report = fresh
            }
        }
        let header = ["[\(DateCoding.iso8601String(from: info.startedAt))] [INFO] [session] launch \(info.appVersion) (\(info.appBuild)) \(info.model) \(info.systemName) \(info.systemVersion) session=\(info.sessionID.uuidString)", ""].joined(separator: "\n")
        try? boundedLogData(Data(header.utf8)).write(to: eventsURL, options: .atomic)
        writeMarkerLocked(info)
        return report
    }

    /// Call when the app becomes active again without a new process launch.
    public func markSessionActive() {
        lock.lock(); defer { lock.unlock() }
        guard let info = currentSession else { return }
        writeMarkerLocked(info)
    }

    /// Call when the app enters the background. Normal suspension must not look like a crash.
    public func markSessionEndedCleanly(reason: String = "background") {
        record("session", "ended cleanly: \(reason)")
        lock.lock(); defer { lock.unlock() }
        if let markerURL = self.markerURL { try? FileManager.default.removeItem(at: markerURL) }
    }

    /// The user has reviewed or dismissed the pending crash prompt.
    public func acknowledgeCrashReport() {
        lock.lock(); defer { lock.unlock() }
        if let pendingCrashURL = self.pendingCrashURL { try? FileManager.default.removeItem(at: pendingCrashURL) }
    }

    /// Clears all diagnostic files. The current session's active marker is kept.
    public func clearLogs() {
        lock.lock(); defer { lock.unlock() }
        if let eventsURL = self.eventsURL { try? FileManager.default.removeItem(at: eventsURL) }
        if let pendingCrashURL = self.pendingCrashURL { try? FileManager.default.removeItem(at: pendingCrashURL) }
    }

    private func makeCrashReport(previous info: DiagnosticSessionInfo, previousLog: String) -> DiagnosticCrashReport {
        let detected = Date()
        let title = "Bug report: FieldCam ended unexpectedly during its last session (\(info.appVersion) build \(info.appBuild))"
        let header = [
            "## What happened?",
            "",
            "FieldCam did not finish its previous foreground session normally.",
            "",
            "## App diagnostics",
            "- App: FieldCam \(info.appVersion) (\(info.appBuild))",
            "- Device: \(info.model) · \(info.systemName) \(info.systemVersion)",
            "- Previous session: \(info.sessionID.uuidString), started \(DateCoding.iso8601String(from: info.startedAt))",
            "- Detected: \(DateCoding.iso8601String(from: detected))",
            "",
            "## Recent app log",
            "```",
            ""
        ].joined(separator: "\n")
        let footer = [
            "```",
            "",
            "This report contains only app lifecycle/state and size metrics. It does not include media, precise coordinates, sensor values, credentials, or file contents.",
            ""
        ].joined(separator: "\n")
        let budget = max(0, maximumIssueBodyCharacters - header.count - footer.count)
        let excerpt = String(previousLog.suffix(budget))
        // If the configured cap is tighter than the fixed header/footer, keep the app/device
        // context at the start rather than cutting off the front of the report.
        let body = String((header + excerpt + footer).prefix(maximumIssueBodyCharacters))
        return DiagnosticCrashReport(detectedAt: detected, title: title, body: body)
    }
}

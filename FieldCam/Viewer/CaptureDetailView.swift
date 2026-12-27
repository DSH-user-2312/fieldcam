import SwiftUI
import UIKit
import AVKit
import Foundation

enum DetailTab: String, Identifiable {
    case overview
    case analysis
    case location
    case heading
    case motion
    case files

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .analysis: return "Analysis"
        case .location: return "Location"
        case .heading: return "Heading"
        case .motion: return "Motion"
        case .files: return "Files"
        }
    }

    var icon: String {
        switch self {
        case .overview: return "square.text.square"
        case .analysis: return "chart.line.uptrend.xyaxis"
        case .location: return "map.fill"
        case .heading: return "safari.fill"
        case .motion: return "waveform.path.ecg"
        case .files: return "folder.fill"
        }
    }
}

struct RawFileSelection: Identifiable {
    let id = UUID()
    let path: String
    let role: String
    let contentType: String
    let byteSize: Int
    let fileURL: URL
}

struct DetailSheet: Identifiable {
    enum Kind {
        case share([Any])
        case raw(RawFileSelection)
    }
    let id = UUID()
    let kind: Kind
}

struct ArchiveFileRow: Identifiable {
    let id = UUID()
    let path: String
    let role: String
    let contentType: String
    let byteSize: Int
    let recordCount: Int?
    let fileURL: URL
    let icon: String
    let tint: Color
    let subtitle: String
}

struct CaptureDetailView: View {
    let record: CaptureRecord

    @EnvironmentObject private var app: AppEnvironment
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = CaptureDetailModel()
    @StateObject private var playback = PlaybackClock()

    @State private var selectedTab: DetailTab = .overview
    @State private var sheet: DetailSheet?
    @State private var showRenameAlert = false
    @State private var renameDraft = ""
    @State private var showDeleteDialog = false
    @State private var showFullScreen = false
    @State private var showRenderedShare = false
    @State private var isDetailVisible = false

    private var currentRecord: CaptureRecord {
        library.records.first { $0.id == record.id } ?? record
    }

    private var availableTabs: [DetailTab] {
        var tabs: [DetailTab] = [.overview]
        if currentRecord.kind == .video || (currentRecord.hasLocation && currentRecord.hasSensors) { tabs.append(.analysis) }
        if currentRecord.hasLocation { tabs.append(.location) }
        if currentRecord.hasOrientation { tabs.append(.heading) }
        if currentRecord.hasSensors { tabs.append(.motion) }
        tabs.append(.files)
        return tabs
    }

    private var effectiveTab: DetailTab {
        availableTabs.contains(selectedTab) ? selectedTab : .overview
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                heroSection
                titleAndActions
                if currentRecord.kind == .video, let loaded = model.loaded {
                    PlaybackReadoutCard(loaded: loaded, playback: playback)
                }
                tabStrip
                tabContent
                    .alert("FieldCam", isPresented: Binding(
                        get: { model.actionMessage != nil },
                        set: { if !$0 { model.actionMessage = nil } }
                    )) {
                        Button("OK", role: .cancel) { model.actionMessage = nil }
                    } message: {
                        Text(model.actionMessage ?? "")
                    }
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 36)
        }
        .background(Theme.screenGradient.ignoresSafeArea())
        .navigationTitle("Capture")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        renameDraft = currentRecord.title
                        showRenameAlert = true
                    } label: {
                        Label("Rename", systemImage: "pencil")
                    }
                    Button {
                        shareZip()
                    } label: {
                        Label("Share ZIP archive", systemImage: "square.and.arrow.up")
                    }
                    Divider()
                    Button(role: .destructive) {
                        showDeleteDialog = true
                    } label: {
                        Label("Delete capture", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 17, weight: .semibold))
                }
            }
        }
        .task(id: record.id) {
            playback.unload()
            await model.load(zipURL: library.zipURL(for: record))
            if let loaded = model.loaded, loaded.manifest.kind == .video {
                playback.load(url: loaded.mediaURL)
            }
        }
        .onAppear {
            isDetailVisible = true
            model.attach(app: app)
        }
        .onDisappear {
            isDetailVisible = false
            playback.pause()
            if !showRenderedShare && !showFullScreen && sheet == nil { model.unload() }
        }
        .sheet(item: $sheet, onDismiss: { cleanupAfterPresentationIfHidden() }) { active in
            switch active.kind {
            case .share(let items):
                ShareSheet(items: items)
            case .raw(let selection):
                RawFileSheet(selection: selection)
            }
        }
        .sheet(isPresented: $showRenderedShare, onDismiss: { cleanupAfterPresentationIfHidden() }) {
            if let loaded = model.loaded {
                RenderedShareSheet(loaded: loaded)
            }
        }
        .alert("Rename capture", isPresented: $showRenameAlert) {
            TextField("Capture title", text: $renameDraft)
            Button("Save") { saveRename() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The title is updated in the library index and future export catalogs. The ZIP filename stays the same.")
        }
        .confirmationDialog("Delete this capture?", isPresented: $showDeleteDialog, titleVisibility: .visible) {
            Button("Delete capture", role: .destructive) { deleteCapture() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The ZIP archive and its thumbnail will be permanently removed from this device.")
        }
        .fullScreenCover(isPresented: $showFullScreen, onDismiss: { cleanupAfterPresentationIfHidden() }) {
            fullScreenMedia
        }
    }

    /// A presentation can hide the detail screen before its binding flips back. Clean up only
    /// after it is gone and no other presentation is active; busy jobs defer via unload().
    private func cleanupAfterPresentationIfHidden() {
        guard !isDetailVisible, !showRenderedShare, !showFullScreen, sheet == nil else { return }
        model.unload()
    }

    // MARK: Hero

    private var heroSection: some View {
        ZStack {
            Color.black
            if model.isLoading {
                VStack(spacing: 12) {
                    ProgressView().tint(Theme.accent).scaleEffect(1.2)
                    Text("Opening ZIP archive…")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
            } else if let error = model.loadError {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(Theme.danger)
                    Text("Couldn't open capture")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(error)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                    Button("Try again") {
                        Task { await model.reload(zipURL: library.zipURL(for: record)) }
                    }
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.accent)
                    .padding(.top, 2)
                }
                .padding(20)
            } else if let loaded = model.loaded {
                if loaded.manifest.kind == .video {
                    CaptureVideoPlayer(url: loaded.mediaURL, clock: playback)
                } else if let image = UIImage(contentsOfFile: loaded.mediaURL.path) {
                    ZoomableImageView(image: image)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "photo").font(.system(size: 28, weight: .semibold)).foregroundStyle(Theme.textTertiary)
                        Text("Photo media could not be decoded").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.textSecondary)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 430)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(alignment: .topLeading) {
            HStack(spacing: 6) {
                TagPill(text: currentRecord.kind == .video ? "VIDEO" : "PHOTO", icon: currentRecord.kind == .video ? "video.fill" : "photo.fill", tint: currentRecord.kind == .video ? Theme.danger : Theme.accent)
                if currentRecord.source == .simulated {
                    TagPill(text: "SIMULATED", icon: "sparkles", tint: Theme.accent)
                }
            }
            .padding(12)
        }
        .overlay(alignment: .topTrailing) {
            if model.loaded != nil {
                Button {
                    showFullScreen = true
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .padding(12)
                .accessibilityLabel("View media full screen")
            }
        }
        .overlay(alignment: .bottomLeading) {
            if model.loaded != nil {
                Text(currentRecord.kind == .video ? "Pinch media controls to play · tap expand for full screen" : "Pinch or double-tap the photo to zoom")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Theme.hairline, lineWidth: 1)
        )
        .environment(\.colorScheme, .dark)
    }

    private var titleAndActions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(currentRecord.title)
                .font(.system(size: 23, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                TagPill(text: AppFormat.dateTime(currentRecord.createdAt), icon: "calendar", tint: Theme.teal)
                if currentRecord.kind == .video {
                    TagPill(text: AppFormat.duration(currentRecord.durationSeconds), icon: "clock.fill", tint: Theme.accent)
                }
                TagPill(text: AppFormat.bytes(currentRecord.zipByteSize), icon: "shippingbox.fill", tint: Theme.sky)
            }

            PrimaryActionButton(
                title: model.isExporting ? "Saving to Photos…" : (currentRecord.kind == .video ? "Save Video to Photos" : "Save Photo to Photos"),
                icon: "square.and.arrow.down",
                isLoading: model.isExporting,
                disabled: model.loaded == nil
            ) {
                exportToPhotos()
            }

            HStack(spacing: 10) {
                SecondaryActionButton(title: "Share ZIP", icon: "square.and.arrow.up", tint: Theme.teal) {
                    shareZip()
                }
                SecondaryActionButton(
                    title: currentRecord.kind == .video ? "Share Video" : "Share Photo",
                    icon: currentRecord.kind == .video ? "video.fill" : "photo.fill",
                    tint: Theme.accent,
                    disabled: model.loaded == nil
                ) {
                    shareMedia()
                }
            }

            SecondaryActionButton(title: "Share with Data Overlay", icon: "wand.and.stars", tint: Theme.violet, disabled: model.loaded == nil) {
                showRenderedShare = true
            }

            if let exported = currentRecord.exportedToPhotosAt {
                Label("Saved to Photos · \(AppFormat.dateTime(exported))", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.success)
            }
        }
    }

    // MARK: Tabs

    private var tabStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(availableTabs) { tab in
                    let selected = effectiveTab == tab
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            selectedTab = tab
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 11, weight: .bold))
                            Text(tab.title)
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                        }
                        .foregroundStyle(selected ? Theme.onAccent : Theme.textSecondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background {
                            if selected {
                                Capsule().fill(Theme.accent)
                            } else {
                                Capsule().fill(Theme.surface)
                            }
                        }
                        .overlay(
                            Capsule().stroke(selected ? Color.clear : Theme.hairline, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("detail.tab.\(tab.rawValue)")
                }
            }
            .padding(.vertical, 1)
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        if let loaded = model.loaded {
            switch effectiveTab {
            case .overview:
                OverviewTabView(manifest: loaded.manifest, zipByteSize: currentRecord.zipByteSize)
            case .analysis:
                VStack(alignment: .leading, spacing: 16) {
                    AltitudeAnalysisTabView(loaded: loaded, model: model, onAnalyze: runAltitudeAnalysis)
                    if loaded.manifest.kind == .video {
                        SpatialAnalysisTabView(loaded: loaded, model: model, onAnalyze: runSpatialAnalysis)
                    }
                }
            case .location:
                LocationTabView(loaded: loaded)
            case .heading:
                HeadingTabView(loaded: loaded, playback: playback)
            case .motion:
                MotionTabView(loaded: loaded)
            case .files:
                FilesTabView(loaded: loaded) { selection in
                    sheet = DetailSheet(kind: .raw(selection))
                }
            }
        } else if model.isLoading {
            HStack(spacing: 10) {
                ProgressView().tint(Theme.accent)
                Text("Reading manifest and data files…")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
        } else if let error = model.loadError {
            VStack(alignment: .leading, spacing: 6) {
                Text("Archive unavailable")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Text(error)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
        }
    }

    // MARK: Actions

    private func runAltitudeAnalysis() {
        guard !model.isAnalyzingAltitude else { return }
        Task {
            do {
                guard let newSize = try await model.analyzeAltitude() else { return }
                try library.syncArchiveByteSize(id: record.id, byteSize: newSize)
                app.showToast("Reconstructed altitude saved", style: .success, icon: "chart.line.uptrend.xyaxis")
            } catch {
                DiagnosticJournal.shared.record("analysis", "altitude failed: \(error.localizedDescription)", level: .error)
                app.showToast(error.localizedDescription, style: .error)
            }
        }
    }

    private func runSpatialAnalysis() {
        guard !model.isAnalyzingSpatial else { return }
        Task {
            do {
                guard let newSize = try await model.analyzeSpatial() else { return }
                try library.syncArchiveByteSize(id: record.id, byteSize: newSize)
                app.showToast("Reconstructed motion saved", style: .success, icon: "figure.run")
            } catch {
                DiagnosticJournal.shared.record("analysis", "motion failed: \(error.localizedDescription)", level: .error)
                app.showToast(error.localizedDescription, style: .error)
            }
        }
    }

    private func exportToPhotos() {
        Task {
            let ok = await model.exportMediaToPhotos()
            guard ok else { return }
            library.markExportedToPhotos(id: record.id)
            let isVideo = currentRecord.kind == .video
            app.showToast(isVideo ? "Video saved to Photos" : "Photo saved to Photos", style: .success, icon: "photo.fill")
        }
    }

    private func shareZip() {
        sheet = DetailSheet(kind: .share([library.zipURL(for: record)]))
    }

    private func shareMedia() {
        guard let url = model.mediaURL() else { return }
        sheet = DetailSheet(kind: .share([url]))
    }

    private func saveRename() {
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            app.showToast("A capture title cannot be empty", style: .warning)
            return
        }
        do {
            try library.rename(id: record.id, title: trimmed)
            app.showToast("Capture renamed", style: .success, icon: "pencil")
        } catch {
            app.showToast(error.localizedDescription, style: .error)
        }
    }

    private func deleteCapture() {
        do {
            try library.delete(id: record.id)
            app.showToast("Capture deleted", style: .info, icon: "trash.fill")
            dismiss()
        } catch {
            app.showToast(error.localizedDescription, style: .error)
        }
    }

    @ViewBuilder
    private var fullScreenMedia: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let loaded = model.loaded {
                if loaded.manifest.kind == .video {
                    CaptureVideoPlayer(url: loaded.mediaURL, clock: playback)
                        .ignoresSafeArea(edges: .bottom)
                } else if let image = UIImage(contentsOfFile: loaded.mediaURL.path) {
                    ZoomableImageView(image: image)
                        .ignoresSafeArea()
                }
            }
            VStack {
                HStack {
                    Spacer()
                    Button {
                        showFullScreen = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close full-screen viewer")
                    .padding(16)
                }
                Spacer()
            }
        }
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Overview

struct OverviewTabView: View {
    let manifest: CaptureManifest
    let zipByteSize: Int64

    private var totalRecords: Int {
        manifest.files.reduce(0) { $0 + ($1.recordCount ?? 0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                StatTile(icon: "shippingbox.fill", title: "ZIP ARCHIVE", value: AppFormat.bytes(zipByteSize), tint: Theme.accent)
                StatTile(icon: manifest.kind == .video ? "video.fill" : "photo.fill", title: "MEDIA FILE", value: AppFormat.bytes(manifest.media.byteSize), tint: Theme.teal)
                StatTile(icon: "number", title: "DATA RECORDS", value: "\(totalRecords)", tint: Theme.sky)
                StatTile(icon: "clock.fill", title: "CAPTURE WINDOW", value: AppFormat.fixed(manifest.window.durationSeconds, decimals: 2), unit: "s", tint: Theme.violet)
            }

            captureDetailsCard
            togglesCard

            if let simulation = manifest.simulation {
                simulationCard(simulation)
            }

            dataSummarySection
            integrityCard
        }
    }

    private var captureDetailsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: "Capture details")
            InfoRow(label: "Created", value: AppFormat.fullDate(manifest.createdAt), icon: "calendar")
            InfoRow(label: "Media type", value: manifest.kind == .video ? "Video" : "Photo", icon: "camera.fill")
            InfoRow(label: "Source", value: manifest.source == .simulated ? "Simulated feed" : "Device hardware", icon: manifest.source == .simulated ? "sparkles" : "iphone.gen3")
            InfoRow(label: "Device", value: manifest.device.model, icon: "iphone")
            InfoRow(label: "System", value: "\(manifest.device.systemName) \(manifest.device.systemVersion)", icon: "gearshape")
            InfoRow(label: "App", value: "\(manifest.device.appName) · \(manifest.device.appId)", icon: "app.badge")
            InfoRow(label: "App version", value: "\(manifest.device.appVersion) (\(manifest.device.appBuild))", icon: "app.badge")
            if let camera = manifest.camera {
                InfoRow(label: "Camera", value: "\(camera.position.capitalized) \(camera.lens) · \(AppFormat.zoom(camera.zoomFactor)) · flash \(camera.flashMode)", icon: "camera.aperture")
            }
            if let duration = manifest.media.durationSeconds {
                InfoRow(label: "Media duration", value: AppFormat.duration(duration), icon: "clock")
            }
            if let width = manifest.media.pixelWidth, let height = manifest.media.pixelHeight {
                InfoRow(label: "Media dimensions", value: "\(width) × \(height)", icon: "aspectratio")
            }
            Divider().overlay(Theme.hairline)
            InfoRow(label: "Window start (UTC)", value: DateCoding.iso8601String(from: manifest.window.start), icon: "timer", monospaced: true)
            InfoRow(label: "Shutter (UTC)", value: DateCoding.iso8601String(from: manifest.window.shutter), icon: "camera.shutter.button", monospaced: true)
            InfoRow(label: "Window end (UTC)", value: DateCoding.iso8601String(from: manifest.window.end), icon: "timer", monospaced: true)
            if let notes = manifest.notes, !notes.isEmpty {
                Divider().overlay(Theme.hairline)
                Text(notes)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .cardStyle()
    }

    private var togglesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeading(title: "Recorder toggles", subtitle: "Only data from enabled recorders is packaged into this ZIP.")
            toggleRow(icon: "location.fill", tint: Theme.teal, title: "GPS location", isOn: manifest.options.recordLocation, detail: manifest.options.recordLocation ? "\(manifest.files.first { $0.role == "location-csv" }?.recordCount ?? 0) fixes" : "Disabled")
            toggleRow(icon: "location.north.fill", tint: Theme.sky, title: "Orientation & bearing", isOn: manifest.options.recordOrientation, detail: manifest.options.recordOrientation ? "\(manifest.summary.orientation?.headingSampleCount ?? 0) headings · \(manifest.summary.orientation?.orientationSampleCount ?? 0) attitude samples" : "Disabled")
            toggleRow(icon: "waveform.path.ecg", tint: Theme.violet, title: "Motion sensors", isOn: manifest.options.recordSensors, detail: manifest.options.recordSensors ? "\(manifest.summary.sensors?.sampleCount ?? 0) samples at \(AppFormat.fixed(manifest.options.sensorSampleRateHz, decimals: 0)) Hz" : "Disabled")
            if let estimatedVelocity = manifest.summary.estimatedVelocity {
                toggleRow(icon: "figure.walk.motion", tint: Theme.accent, title: "Estimated speed (no GPS)", isOn: true, detail: "\(estimatedVelocity.sampleCount) \(estimatedVelocity.quality.displayName.lowercased()) samples · \(estimatedVelocity.source.displayName)")
            }
            toggleRow(icon: "video.fill", tint: Theme.danger, title: "Video mode", isOn: manifest.kind == .video, detail: manifest.kind == .video ? "Recorded clip" : "Photo mode (default)")
        }
        .cardStyle()
    }

    private func toggleRow(icon: String, tint: Color, title: String, isOn: Bool, detail: String) -> some View {
        HStack(spacing: 10) {
            IconTile(systemName: icon, tint: isOn ? tint : Theme.textTertiary, size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Text(detail)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            TagPill(text: isOn ? "ON" : "OFF", tint: isOn ? tint : Theme.textTertiary)
        }
    }

    private func simulationCard(_ simulation: SimulationInfo) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.accent)
                Text("SIMULATED DATA")
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(Theme.accent)
            }
            Text("Synthetic camera scene and sensor streams generated by FieldCam's deterministic simulator. Values look realistic but are not real-world measurements.")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            InfoRow(label: "Scenario", value: "\(simulation.scenario.displayName)", icon: "figure.walk")
            InfoRow(label: "Seed", value: String(simulation.seed), icon: "number", monospaced: true)
            InfoRow(label: "Sample rate", value: "\(AppFormat.fixed(simulation.sampleRateHz, decimals: 0)) Hz", icon: "metronome")
            InfoRow(label: "Noise scale", value: AppFormat.fixed(simulation.noiseScale, decimals: 2), icon: "waveform")
            InfoRow(label: "Base coordinate", value: "\(AppFormat.coordinate(simulation.baseLatitude, isLatitude: true)), \(AppFormat.coordinate(simulation.baseLongitude, isLatitude: false))", icon: "mappin.and.ellipse")
            InfoRow(label: "Generator", value: "Simulator \(simulation.generatorVersion)", icon: "cpu")
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .fill(Theme.accent.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .stroke(Theme.accent.opacity(0.28), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var dataSummarySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeading(title: "Data summary")
            if let location = manifest.summary.location {
                SummaryCard(title: "Location", icon: "location.fill", tint: Theme.teal, rows: locationSummaryRows(location))
            }
            if let orientation = manifest.summary.orientation {
                SummaryCard(title: "Orientation & bearing", icon: "safari.fill", tint: Theme.sky, rows: [
                    ("Heading samples", "\(orientation.headingSampleCount)"),
                    ("Attitude samples", "\(orientation.orientationSampleCount)"),
                    ("Start heading", orientation.startHeadingDegrees.map { String(format: "%.1f°", $0) } ?? "—"),
                    ("End heading", orientation.endHeadingDegrees.map { String(format: "%.1f°", $0) } ?? "—"),
                    ("Heading travel", String(format: "%.1f°", orientation.headingTravelDegrees)),
                    ("Mean roll / pitch", String(format: "%+.1f° / %+.1f°", orientation.rollMeanDegrees, orientation.pitchMeanDegrees)),
                    ("Roll / pitch swing", String(format: "%.1f° / %.1f°", orientation.rollPeakToPeakDegrees, orientation.pitchPeakToPeakDegrees)),
                    ("Dominant posture", orientation.dominantPosture.displayName)
                ])
            }
            if let estimated = manifest.summary.estimatedVelocity {
                SummaryCard(title: "Estimated speed — no GPS", icon: "figure.walk.motion", tint: Theme.accent, rows: [
                    ("Source", estimated.source.displayName),
                    ("Quality", estimated.quality.displayName),
                    ("Samples", "\(estimated.sampleCount)"),
                    ("Window", String(format: "%.1f s", estimated.durationSeconds)),
                    ("Mean speed", String(format: "%.2f m/s", estimated.meanSpeedMetersPerSecond)),
                    ("Min / max speed", String(format: "%.2f / %.2f m/s", estimated.minSpeedMetersPerSecond, estimated.maxSpeedMetersPerSecond)),
                    ("GPS speed", "Stored separately in the Location files")
                ])
            }
            if let sensors = manifest.summary.sensors {
                SummaryCard(title: "Motion sensors", icon: "waveform.path.ecg", tint: Theme.violet, rows: [
                    ("Samples", "\(sensors.sampleCount)"),
                    ("Effective rate", String(format: "%.2f Hz", sensors.effectiveSampleRateHz)),
                    ("Peak acceleration", String(format: "%.3f g", sensors.accelerationMagnitudePeakG)),
                    ("RMS acceleration", String(format: "%.3f g", sensors.accelerationMagnitudeRMSG)),
                    ("Peak rotation rate", String(format: "%.3f rad/s", sensors.rotationRateMagnitudePeakRadS)),
                    ("Mean magnetic field", String(format: "%.1f µT", sensors.magneticFieldMagnitudeMeanMicrotesla)),
                    ("Pressure", sensors.pressureHectopascals.count > 0 ? String(format: "%.2f hPa (%.2f–%.2f)", sensors.pressureHectopascals.mean, sensors.pressureHectopascals.min, sensors.pressureHectopascals.max) : "No barometer data")
                ])
            }
        }
    }

    private func locationSummaryRows(_ location: LocationSummary) -> [(String, String)] {
        if manifest.kind == .photo {
            let point = location.nearestLocation(to: manifest.window.shutter)
            return [
                ("Fixes", "\(location.sampleCount)"),
                ("Location", "\(AppFormat.coordinate(point.latitude, isLatitude: true)), \(AppFormat.coordinate(point.longitude, isLatitude: false))"),
                ("Altitude", String(format: "%.1f m (±%.1f m)", point.altitude, point.verticalAccuracy)),
                ("Horizontal accuracy", String(format: "±%.1f m", point.horizontalAccuracy)),
                ("Fix time (UTC)", DateCoding.iso8601String(from: point.timestamp))
            ]
        }
        return [
            ("Fixes", "\(location.sampleCount)"),
            ("Distance travelled", String(format: "%.1f m", location.distanceMeters)),
            ("Mean speed", String(format: "%.2f m/s", location.meanSpeedMetersPerSecond)),
            ("Max speed", String(format: "%.2f m/s", location.maxSpeedMetersPerSecond)),
            ("Start", "\(AppFormat.coordinate(location.start.latitude, isLatitude: true)), \(AppFormat.coordinate(location.start.longitude, isLatitude: false))"),
            ("End", "\(AppFormat.coordinate(location.end.latitude, isLatitude: true)), \(AppFormat.coordinate(location.end.longitude, isLatitude: false))"),
            ("Start altitude", String(format: "%.1f m (±%.1f m)", location.start.altitude, location.start.verticalAccuracy))
        ]
    }

    private var integrityCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: "Integrity")
            InfoRow(label: "ZIP archive", value: AppFormat.bytes(zipByteSize), icon: "shippingbox.fill")
            InfoRow(label: "Media content type", value: manifest.media.contentType, icon: "doc.fill")
            InfoRow(label: "Manifest schema", value: "v\(manifest.schemaVersion) · \(manifest.generator)", icon: "list.bullet.rectangle")
            Text("Media SHA-256")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
                .padding(.top, 4)
            Text(manifest.media.sha256)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(Theme.teal)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Text("Every file hash is stored in manifest.json inside the ZIP. The viewer checks CRC-32 and sizes each time the archive is opened.")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle()
    }
}

struct SummaryCard: View {
    let title: String
    let icon: String
    let tint: Color
    let rows: [(String, String)]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 9) {
                IconTile(systemName: icon, tint: tint, size: 30)
                Text(title)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
            }
            .padding(.bottom, 4)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                InfoRow(label: row.0, value: row.1)
            }
        }
        .cardStyle(padding: 14)
    }
}

// MARK: - Files tab and raw file viewer

struct FilesTabView: View {
    let loaded: LoadedCapture
    let onSelect: (RawFileSelection) -> Void

    private var rows: [ArchiveFileRow] {
        let fm = FileManager.default
        func size(_ path: String) -> Int {
            let url = loaded.extractionDirectory.appendingPathComponent(path)
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            return (attrs?[.size] as? NSNumber)?.intValue ?? 0
        }
        func fileURL(_ path: String) -> URL {
            loaded.extractionDirectory.appendingPathComponent(path)
        }

        var result: [ArchiveFileRow] = [
            ArchiveFileRow(path: "README.txt", role: "readme", contentType: "text/plain", byteSize: size("README.txt"), recordCount: nil, fileURL: fileURL("README.txt"), icon: "doc.text.fill", tint: Theme.teal, subtitle: "Human-readable bundle guide and units"),
            ArchiveFileRow(path: "manifest.json", role: "manifest", contentType: "application/json", byteSize: size("manifest.json"), recordCount: nil, fileURL: fileURL("manifest.json"), icon: "list.bullet.rectangle.fill", tint: Theme.accent, subtitle: "Metadata, toggles, summaries and SHA-256 hashes")
        ]
        for file in loaded.manifest.files {
            let style = Self.style(for: file.role)
            var subtitle = style.label
            if let count = file.recordCount { subtitle += " · \(count) records" }
            subtitle += " · \(file.contentType)"
            result.append(ArchiveFileRow(
                path: file.path,
                role: file.role,
                contentType: file.contentType,
                byteSize: file.byteSize,
                recordCount: file.recordCount,
                fileURL: fileURL(file.path),
                icon: style.icon,
                tint: style.tint,
                subtitle: subtitle
            ))
        }
        return result
    }

    private static func style(for role: String) -> (icon: String, tint: Color, label: String) {
        switch role {
        case "media": return ("photo.fill", Theme.accent, "Primary media")
        case "thumbnail": return ("photo", Theme.teal, "Library thumbnail")
        case "location-json", "location-csv", "location-geojson": return ("location.fill", Theme.teal, "GPS location")
        case "orientation-json", "orientation-csv", "heading-csv": return ("location.north.fill", Theme.sky, "Orientation / heading")
        case "sensors-json", "sensors-csv", "sensors-summary": return ("waveform.path.ecg", Theme.violet, "Motion sensors")
        case "estimated-velocity-json", "estimated-velocity-csv", "estimated-velocity-summary": return ("figure.walk.motion", Theme.accent, "Estimated speed (no GPS)")
        case "reconstructed-altitude-json", "reconstructed-altitude-csv": return ("chart.line.uptrend.xyaxis", Theme.teal, "Derived altitude analysis")
        case "reconstructed-velocity-json", "reconstructed-velocity-csv": return ("figure.run", Theme.accent, "Derived motion reconstruction")
        case "spatial-analysis-summary": return ("chart.bar.doc.horizontal", Theme.accent, "Derived analysis summary")
        case "depth-index": return ("cube.transparent", Theme.teal, "LiDAR depth index")
        case "depth-frames": return ("cube.fill", Theme.sky, "LiDAR depth frames")
        case "metadata": return ("info.circle.fill", Theme.accent, "App / ZIP metadata")
        default: return ("doc.fill", Theme.textSecondary, "Data file")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: "Archive contents", subtitle: "\(rows.count) files · tap a file to preview its raw contents or share it")
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    Button {
                        onSelect(RawFileSelection(
                            path: row.path,
                            role: row.role,
                            contentType: row.contentType,
                            byteSize: row.byteSize,
                            fileURL: row.fileURL
                        ))
                    } label: {
                        HStack(spacing: 10) {
                            IconTile(systemName: row.icon, tint: row.tint, size: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.path)
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(row.subtitle)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(Theme.textTertiary)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 6)
                            Text(AppFormat.bytes(row.byteSize))
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Theme.textTertiary)
                        }
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if index < rows.count - 1 {
                        Divider().overlay(Theme.hairline)
                    }
                }
            }
            .cardStyle(padding: 14)
        }
    }
}

struct RawFileSheet: View {
    let selection: RawFileSelection
    @Environment(\.dismiss) private var dismiss
    @State private var text: String?
    @State private var didLoad = false

    private var fileExtension: String {
        (selection.path as NSString).pathExtension.lowercased()
    }

    private var isImage: Bool {
        ["jpg", "jpeg", "png"].contains(fileExtension)
    }

    private var isVideo: Bool {
        ["mp4", "mov", "m4v"].contains(fileExtension)
    }

    private var isText: Bool {
        ["txt", "json", "csv", "geojson", "md"].contains(fileExtension)
            || selection.contentType.contains("json")
            || selection.contentType.contains("text")
            || selection.contentType.contains("csv")
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                content
            }
            .navigationTitle((selection.path as NSString).lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: selection.fileURL) {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
            }
            .task(id: selection.id) {
                guard isText, !didLoad else { return }
                let url = selection.fileURL
                let loaded = await Task.detached(priority: .userInitiated) { () -> String? in
                    guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
                    defer { try? handle.close() }
                    let data = (try? handle.read(upToCount: 180_000)) ?? Data()
                    return String(decoding: data, as: UTF8.self)
                }.value
                text = loaded ?? "This file could not be decoded as UTF-8 text."
                didLoad = true
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if isImage, let image = UIImage(contentsOfFile: selection.fileURL.path) {
            ScrollView {
                VStack(spacing: 12) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
                    Text("Image file · \(AppFormat.bytes(selection.byteSize)) · \(selection.path)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.textTertiary)
                }
                .padding(16)
            }
        } else if isVideo {
            VStack(spacing: 12) {
                CaptureVideoPlayer(url: selection.fileURL)
                    .aspectRatio(9.0 / 16.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                Text("Video file · \(AppFormat.bytes(selection.byteSize)) · \(selection.path)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(16)
        } else if isText {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let text {
                        Text(text)
                            .font(.system(size: 11, weight: .regular, design: .monospaced))
                            .foregroundStyle(Theme.textPrimary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if selection.byteSize > 180_000 {
                            Text("Showing the first ~180 KB of \(AppFormat.bytes(selection.byteSize)). Use the share button to export the complete file.")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Theme.textTertiary)
                        }
                    } else {
                        HStack(spacing: 8) {
                            ProgressView().tint(Theme.accent)
                            Text("Loading file…")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
                .padding(14)
            }
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Theme.hairline, lineWidth: 1)
            )
            .padding(16)
        } else {
            VStack(spacing: 14) {
                IconTile(systemName: "doc.fill", tint: Theme.accent, size: 64)
                Text("Binary file")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Text("\(selection.path) · \(AppFormat.bytes(selection.byteSize))")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                Text("Use the share button in the top-right corner to export this file.")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Theme.textTertiary)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
        }
    }
}

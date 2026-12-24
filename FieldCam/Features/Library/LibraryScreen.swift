import SwiftUI
import UIKit

enum LibraryFilter: String, CaseIterable, Identifiable {
    case all
    case photos
    case videos
    case simulated
    case gps

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All"
        case .photos: return "Photos"
        case .videos: return "Videos"
        case .simulated: return "Simulated"
        case .gps: return "With GPS"
        }
    }

    var icon: String {
        switch self {
        case .all: return "square.grid.2x2.fill"
        case .photos: return "photo.fill"
        case .videos: return "video.fill"
        case .simulated: return "sparkles"
        case .gps: return "location.fill"
        }
    }
}

struct LibraryScreen: View {
    @EnvironmentObject private var app: AppEnvironment
    @EnvironmentObject private var library: LibraryStore

    @State private var searchText = ""
    @State private var filter: LibraryFilter = .all
    @State private var selectionMode = false
    @State private var selectedIDs = Set<UUID>()
    @State private var sharePayload: SharePayload?
    @State private var pendingDeleteIDs = Set<UUID>()
    @State private var showDeleteConfirm = false
    @State private var renameTargetID: UUID?
    @State private var renameDraft = ""
    @State private var showRenameAlert = false
    @State private var exportPromptIDs = Set<UUID>()
    @State private var showExportPasswordSheet = false
    @State private var exportingCount = 0

    private var allFilteredRecordsSelected: Bool {
        !filteredRecords.isEmpty && filteredRecords.allSatisfy { selectedIDs.contains($0.id) }
    }

    private var filteredRecords: [CaptureRecord] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return library.records.filter { record in
            let matchesFilter: Bool
            switch filter {
            case .all: matchesFilter = true
            case .photos: matchesFilter = record.kind == .photo
            case .videos: matchesFilter = record.kind == .video
            case .simulated: matchesFilter = record.source == .simulated
            case .gps: matchesFilter = record.hasLocation
            }
            guard matchesFilter else { return false }
            guard !query.isEmpty else { return true }
            return record.title.localizedCaseInsensitiveContains(query)
                || (record.notes ?? "").localizedCaseInsensitiveContains(query)
                || record.kind.rawValue.localizedCaseInsensitiveContains(query)
        }
    }

    private var simulatedCount: Int {
        library.records.filter { $0.source == .simulated }.count
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.screenGradient.ignoresSafeArea()

                if library.records.isEmpty {
                    ScrollView {
                        VStack(spacing: 16) {
                            if let warning = library.startupWarning {
                                warningBanner(warning)
                            }
                            EmptyStateView(
                                icon: "camera.fill",
                                title: "No captures yet",
                                message: "Shoot a photo or turn on Video on the Camera tab. Every capture is packaged with its GPS, orientation and motion data into a compressed ZIP archive that lives here.",
                                actionTitle: "Open Camera",
                                action: { app.openTab(.camera) }
                            )
                            featureOverviewCard
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .padding(.bottom, 28)
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            if let warning = library.startupWarning {
                                warningBanner(warning)
                            }
                            summaryHeader
                            filterStrip
                            if filteredRecords.isEmpty {
                                VStack(spacing: 8) {
                                    Image(systemName: "magnifyingglass")
                                        .font(.system(size: 22, weight: .semibold))
                                        .foregroundStyle(Theme.textTertiary)
                                    Text("No captures match this view")
                                        .font(.system(size: 14, weight: .bold, design: .rounded))
                                        .foregroundStyle(Theme.textPrimary)
                                    Text("Try another filter or clear the search.")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 28)
                                .cardStyle()
                            } else {
                                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                                    ForEach(filteredRecords) { record in
                                        recordCell(record)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, selectionMode ? 110 : 28)
                    }
                }

                if library.isExporting {
                    exportingOverlay
                }
            }
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search captures")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !library.records.isEmpty {
                        Button(selectionMode ? "Done" : "Select") {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                selectionMode.toggle()
                                selectedIDs.removeAll()
                            }
                        }
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if selectionMode {
                        Button(allFilteredRecordsSelected ? "Deselect All" : "Select All") {
                            toggleAllFilteredSelection()
                        }
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .disabled(filteredRecords.isEmpty || library.isExporting)
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if selectionMode && !library.records.isEmpty {
                    selectionBar
                }
            }
            .sheet(item: $sharePayload) { payload in
                ShareSheet(items: payload.items)
            }
            .sheet(isPresented: $showExportPasswordSheet) {
                let ids = exportPromptIDs
                ExportZIPPasswordSheet(captureCount: ids.count) { password in
                    exportPromptIDs.removeAll()
                    exportSelected(ids: ids, password: password)
                }
            }
            .alert("Rename capture", isPresented: $showRenameAlert) {
                TextField("Capture title", text: $renameDraft)
                Button("Save") { commitRename() }
                Button("Cancel", role: .cancel) { renameTargetID = nil }
            } message: {
                Text("Update the title shown in the library and future export catalogs.")
            }
            .confirmationDialog(deleteDialogTitle, isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                Button(deleteButtonTitle, role: .destructive) { confirmDelete() }
                Button("Cancel", role: .cancel) { pendingDeleteIDs.removeAll() }
            } message: {
                Text("Deleting removes the ZIP archive(s) and thumbnail(s) from this device. This cannot be undone.")
            }
        }
    }

    // MARK: Record cells

    @ViewBuilder
    private func recordCell(_ record: CaptureRecord) -> some View {
        if selectionMode {
            Button {
                toggleSelection(record.id)
            } label: {
                CaptureCardView(
                    record: record,
                    thumbnailURL: library.thumbnailURL(for: record),
                    isSelecting: true,
                    isSelected: selectedIDs.contains(record.id)
                )
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink {
                CaptureDetailView(record: record)
            } label: {
                CaptureCardView(
                    record: record,
                    thumbnailURL: library.thumbnailURL(for: record),
                    isSelecting: false,
                    isSelected: false
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("library.captureCard")
            .accessibilityLabel("Open capture \(record.title), \(record.source == .simulated ? "simulated" : "device")")
            .contextMenu {
                Button {
                    renameTargetID = record.id
                    renameDraft = record.title
                    showRenameAlert = true
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
                Button {
                    sharePayload = SharePayload(items: [library.zipURL(for: record)])
                } label: {
                    Label("Share ZIP", systemImage: "square.and.arrow.up")
                }
                Button {
                    requestExport(ids: [record.id])
                } label: {
                    Label("Export ZIP with Password…", systemImage: "lock.doc")
                }
                Button(role: .destructive) {
                    pendingDeleteIDs = [record.id]
                    showDeleteConfirm = true
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
    }

    // MARK: Header and filters

    private var summaryHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("CAPTURE ARCHIVE")
                        .font(.system(size: 10, weight: .heavy, design: .rounded))
                        .tracking(1.5)
                        .foregroundStyle(Theme.accent)
                    Text("\(library.records.count) capture\(library.records.count == 1 ? "" : "s")")
                        .font(.system(size: 25, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                    Text("\(AppFormat.bytes(library.totalZipBytes)) stored as ZIP · \(simulatedCount) simulated")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 8)
                ZStack {
                    Circle().fill(Theme.accent.opacity(0.14)).frame(width: 54, height: 54)
                    Circle().stroke(Theme.accent.opacity(0.25), lineWidth: 1).frame(width: 54, height: 54)
                    Image(systemName: "archivebox.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
            }
            if selectionMode {
                VStack(alignment: .leading, spacing: 4) {
                    Text(selectedIDs.isEmpty ? "Select captures to export" : "\(selectedIDs.count) capture\(selectedIDs.count == 1 ? "" : "s") selected")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Tap a card to select or deselect it. Use Select All / Deselect All at the top right, then Export Selected as ZIP below.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Theme.surfaceAlt.opacity(0.75), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                PrimaryActionButton(
                    title: "Export Multiple as ZIP",
                    icon: "square.and.arrow.up.on.square",
                    isLoading: library.isExporting
                ) {
                    beginMultiExportSelection()
                }
                Text("Select any number of captures to bundle into one ZIP with README.txt, export_manifest.json, catalog.csv and their capture archives. Password protection is optional.")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Theme.cardGradient)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Theme.accent.opacity(0.24), lineWidth: 1)
        )
    }

    private var filterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(LibraryFilter.allCases) { item in
                    let selected = filter == item
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) { filter = item }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: item.icon)
                                .font(.system(size: 10, weight: .bold))
                            Text(item.title)
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                        }
                        .foregroundStyle(selected ? Theme.onAccent : Theme.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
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
                }
            }
            .padding(.vertical, 1)
        }
    }

    // MARK: Bottom bars and overlays

    private var selectionBar: some View {
        VStack(spacing: 8) {
            PrimaryActionButton(
                title: selectedIDs.isEmpty ? "Export Selected as ZIP" : "Export Selected as ZIP (\(selectedIDs.count))",
                icon: "square.and.arrow.up.on.square",
                isLoading: library.isExporting,
                disabled: selectedIDs.isEmpty
            ) { requestSelectedExport() }
            .accessibilityIdentifier("library.exportSelected")

            HStack(spacing: 10) {
            Button {
                shareSelected()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.and.arrow.up")
                    Text("Share ZIPs\(selectedIDs.isEmpty ? "" : " (\(selectedIDs.count))")")
                }
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(selectedIDs.isEmpty ? Theme.textTertiary : Theme.teal)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background((selectedIDs.isEmpty ? Theme.surfaceAlt : Theme.teal.opacity(0.14)), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(selectedIDs.isEmpty)

            Button {
                guard !selectedIDs.isEmpty else { return }
                pendingDeleteIDs = selectedIDs
                showDeleteConfirm = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "trash")
                    Text("Delete\(selectedIDs.isEmpty ? "" : " (\(selectedIDs.count))")")
                }
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(selectedIDs.isEmpty ? Theme.textTertiary : Theme.danger)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background((selectedIDs.isEmpty ? Theme.surfaceAlt : Theme.danger.opacity(0.14)), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(selectedIDs.isEmpty)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.hairline).frame(height: 1)
        }
    }

    private var exportingOverlay: some View {
        ZStack {
            Color.black.opacity(0.5).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView().tint(Theme.accent).scaleEffect(1.25)
                Text("Building ZIP archive…")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Text("Packaging \(exportingCount == 0 ? library.records.count : exportingCount) capture\((exportingCount == 0 ? library.records.count : exportingCount) == 1 ? "" : "s") with catalog and manifest.")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(22)
            .frame(maxWidth: 280)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.accent.opacity(0.35), lineWidth: 1))
        }
    }

    private var featureOverviewCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: "What gets saved", subtitle: "Each capture is its own compressed ZIP archive")
            featureLine(icon: "photo.fill", tint: Theme.accent, title: "Photo or video", detail: "Photo mode is the default camera mode; toggle Video to record until you stop the clip or storage runs out.")
            featureLine(icon: "location.fill", tint: Theme.teal, title: "GPS track", detail: "WGS-84 fixes, altitude, speed, course, GeoJSON track and CSV (toggle: GPS).")
            featureLine(icon: "location.north.fill", tint: Theme.sky, title: "Orientation & bearing", detail: "Compass heading, roll, pitch, yaw and physical posture (toggle: Heading).")
            featureLine(icon: "waveform.path.ecg", tint: Theme.violet, title: "Motion sensors", detail: "Accelerometer, gravity, gyroscope, magnetometer, attitude and barometer (toggle: Sensors).")
        }
        .cardStyle()
    }

    private func featureLine(icon: String, tint: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            IconTile(systemName: icon, tint: tint, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Text(detail)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func warningBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.accent)
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.accent.opacity(0.3), lineWidth: 1))
    }

    // MARK: Actions

    private var deleteDialogTitle: String {
        pendingDeleteIDs.count > 1 ? "Delete \(pendingDeleteIDs.count) captures?" : "Delete this capture?"
    }

    private var deleteButtonTitle: String {
        pendingDeleteIDs.count > 1 ? "Delete \(pendingDeleteIDs.count) captures" : "Delete capture"
    }

    private func toggleSelection(_ id: UUID) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func shareSelected() {
        let urls = library.records.filter { selectedIDs.contains($0.id) }.map { library.zipURL(for: $0) }
        guard !urls.isEmpty else { return }
        sharePayload = SharePayload(items: urls)
    }

    private func beginMultiExportSelection() {
        guard !library.records.isEmpty, !library.isExporting else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            selectedIDs.removeAll()
            selectionMode = true
        }
    }

    private func toggleAllFilteredSelection() {
        if allFilteredRecordsSelected {
            selectedIDs.removeAll()
        } else {
            selectedIDs = Set(filteredRecords.map { $0.id })
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func requestSelectedExport() {
        requestExport(ids: selectedIDs)
    }

    private func requestExport(ids: Set<UUID>) {
        guard !ids.isEmpty, !library.isExporting else { return }
        exportPromptIDs = ids
        showExportPasswordSheet = true
    }

    private func exportSelected(ids: Set<UUID>, password: String?) {
        guard !ids.isEmpty, !library.isExporting else { return }
        exportingCount = ids.count
        Task {
            defer { exportingCount = 0 }
            do {
                let result = try await library.exportSelection(ids: ids, password: password)
                let omitted = result.omittedCaptureIDs.isEmpty ? "" : " · \(result.omittedCaptureIDs.count) missing archive(s) skipped"
                let locked = password == nil ? "" : " · password-protected"
                app.showToast("Exported \(result.captureCount) capture\(result.captureCount == 1 ? "" : "s") · \(AppFormat.bytes(Int64(result.archiveBytes)))\(omitted)\(locked)", style: .success, icon: "archivebox.fill")
                selectedIDs.removeAll()
                selectionMode = false
                sharePayload = SharePayload(items: [result.url])
            } catch {
                app.showToast(error.localizedDescription, style: .error)
            }
        }
    }

    private func commitRename() {
        guard let id = renameTargetID else { return }
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        renameTargetID = nil
        guard !trimmed.isEmpty else {
            app.showToast("A capture title cannot be empty", style: .warning)
            return
        }
        do {
            try library.rename(id: id, title: trimmed)
            app.showToast("Capture renamed", style: .success, icon: "pencil")
        } catch {
            app.showToast(error.localizedDescription, style: .error)
        }
    }

    private func confirmDelete() {
        let ids = pendingDeleteIDs
        pendingDeleteIDs.removeAll()
        guard !ids.isEmpty else { return }
        do {
            try library.delete(ids: ids)
            selectedIDs.subtract(ids)
            app.showToast(ids.count == 1 ? "Capture deleted" : "\(ids.count) captures deleted", style: .info, icon: "trash.fill")
        } catch {
            app.showToast(error.localizedDescription, style: .error)
        }
    }
}

// MARK: - Export password sheet

/// Optional ZipCrypto password prompt for a selected-capture export. The password is only used
/// for this export; FieldCam never stores it.
private struct ExportZIPPasswordSheet: View {
    let captureCount: Int
    let onExport: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirmation = ""
    @State private var validationMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Export \(captureCount) capture\(captureCount == 1 ? "" : "s") as one ZIP. Leave both password fields empty for an unprotected archive.")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    SecureField("Password (optional)", text: $password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Confirm password", text: $confirmation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if let validationMessage {
                        Text(validationMessage)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.danger)
                    }
                }
                Section {
                    Text("Password protection uses traditional ZIP encryption (ZipCrypto), which many zip tools can open. It is legacy encryption, not strong modern encryption — avoid using it for sensitive data. FieldCam does not store the password; if you lose it, the ZIP cannot be recovered.")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .navigationTitle("Export ZIP")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Export") { submit() }
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func submit() {
        if password.isEmpty {
            if !confirmation.isEmpty {
                validationMessage = "Confirm password is filled in but the password is empty."
                return
            }
            onExport(nil)
            dismiss()
            return
        }
        guard password == confirmation else {
            validationMessage = "Passwords do not match."
            return
        }
        validationMessage = nil
        let chosen = password
        onExport(chosen)
        dismiss()
    }
}

// MARK: - Capture card

struct CaptureCardView: View {
    let record: CaptureRecord
    let thumbnailURL: URL?
    var isSelecting: Bool = false
    var isSelected: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                LocalThumbnailView(url: thumbnailURL, kind: record.kind, cornerRadius: 0)
                    .frame(maxWidth: .infinity)
                    .frame(height: 142)
                    .clipped()

                LinearGradient(
                    colors: [Color.black.opacity(0.5), Color.black.opacity(0.0)],
                    startPoint: .top,
                    endPoint: .center
                )
                .allowsHitTesting(false)

                VStack {
                    HStack(alignment: .top) {
                        HStack(spacing: 4) {
                            Image(systemName: record.kind == .video ? "video.fill" : "photo.fill")
                                .font(.system(size: 9, weight: .bold))
                            Text(record.kind == .video ? AppFormat.duration(record.durationSeconds) : "PHOTO")
                                .font(.system(size: 10, weight: .heavy, design: .rounded))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.55), in: Capsule())

                        Spacer(minLength: 4)

                        if record.source == .simulated {
                            Text("SIM")
                                .font(.system(size: 9, weight: .heavy, design: .rounded))
                                .foregroundStyle(Theme.onAccent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 4)
                                .background(Theme.accent, in: Capsule())
                        }
                    }
                    Spacer()
                    HStack {
                        Spacer()
                        if isSelecting {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(isSelected ? Theme.accent : Color.white.opacity(0.9))
                                .background(Circle().fill(Color.black.opacity(0.45)).frame(width: 21, height: 21))
                                .shadow(color: .black.opacity(0.4), radius: 2)
                        }
                    }
                }
                .padding(8)
            }
            .frame(height: 142)

            VStack(alignment: .leading, spacing: 5) {
                Text(record.title)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 4) {
                    Text(AppFormat.dateTime(record.createdAt))
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Text(AppFormat.bytes(record.zipByteSize))
                        .lineLimit(1)
                }
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.textTertiary)

                HStack(spacing: 6) {
                    if record.hasLocation {
                        Image(systemName: "location.fill").foregroundStyle(Theme.teal)
                    }
                    if record.hasOrientation {
                        Image(systemName: "location.north.fill").foregroundStyle(Theme.sky)
                    }
                    if record.hasSensors {
                        Image(systemName: "waveform.path.ecg").foregroundStyle(Theme.violet)
                    }
                    Spacer(minLength: 0)
                    if record.exportedToPhotosAt != nil {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(Theme.success)
                            .accessibilityLabel("Saved to Photos")
                    }
                    Image(systemName: "shippingbox.fill")
                        .foregroundStyle(Theme.textTertiary)
                }
                .font(.system(size: 10, weight: .bold))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
        }
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.surface)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(isSelected ? Theme.accent : Theme.hairline, lineWidth: isSelected ? 2 : 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

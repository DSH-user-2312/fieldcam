import SwiftUI
import UIKit

/// Field picker and render progress for the burned-in share export.
struct RenderedShareSheet: View {
    let loaded: LoadedCapture

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var renderModel = RenderedShareModel()
    @State private var idleTimerWasDisabled: Bool?
    @State private var isSavingToPhotos = false
    @State private var didSaveToPhotos = false
    @State private var saveError: String?
    @AppStorage("FieldCam.shareOverlayFields") private var fieldsRaw = ShareOverlayField.defaultSelectionRawValue

    private var storedFields: Set<ShareOverlayField> { ShareOverlayField.fields(from: fieldsRaw) }
    private var isVideo: Bool { loaded.manifest.kind == .video }
    private var offeredFields: [ShareOverlayField] {
        ShareOverlayField.allCases.filter { field in
            if field == .audioSpectrum { return isVideo }
            if field.isPhotoOnly { return !isVideo }
            return true
        }
    }
    private var selectedFields: Set<ShareOverlayField> { storedFields.intersection(Set(offeredFields)) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    introCard
                    fieldPicker
                    renderCard
                    if let error = renderModel.errorMessage {
                        Text(error)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.danger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .cardStyle(padding: 14)
                    }
                    resultCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .padding(.bottom, 24)
            }
            .background(Theme.screenGradient.ignoresSafeArea())
            .navigationTitle("Share with Data")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .disabled(renderModel.isRendering)
                }
            }
        }
        .interactiveDismissDisabled(renderModel.isRendering)
        .onChange(of: renderModel.isRendering) { _, rendering in
            holdIdleTimer(rendering)
        }
        .onChange(of: renderModel.outputURL) { _, _ in
            didSaveToPhotos = false
            saveError = nil
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { holdIdleTimer(false) }
            else if phase == .active && renderModel.isRendering { holdIdleTimer(true) }
        }
        .onDisappear { holdIdleTimer(false) }
    }

    /// Keeps the screen on for the whole render. The picker/export loop is CPU-bound and can run
    /// for minutes on long videos; iOS otherwise auto-locks and suspends the app mid-render.
    private func holdIdleTimer(_ hold: Bool) {
        if hold {
            guard idleTimerWasDisabled == nil else { return }
            idleTimerWasDisabled = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
        } else if let previous = idleTimerWasDisabled {
            UIApplication.shared.isIdleTimerDisabled = previous
            idleTimerWasDisabled = nil
        }
    }

    private var introCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "wand.and.stars")
                    .foregroundStyle(Theme.accent)
                Text("Render a shareable copy")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
            }
            Text(isVideo
                 ? "Burn the selected readings into a copy of this video. The video is re-encoded as H.264 MP4 at its original size with the audio kept; the original capture is untouched."
                 : "Burn the selected readings into a copy of this photo. The original capture is untouched.")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle()
    }

    private var fieldPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionHeading(title: "Data to embed")
                Spacer()
                Button(selectedFields.count == offeredFields.count ? "Clear" : "Select all") {
                    var fields = storedFields
                    if selectedFields.count == offeredFields.count {
                        fields.subtract(Set(offeredFields))
                    } else {
                        fields.formUnion(offeredFields)
                    }
                    fieldsRaw = ShareOverlayField.rawValue(for: fields)
                    if !renderModel.isRendering { renderModel.reset() }
                }
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.accent)
                .buttonStyle(.plain)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(offeredFields) { field in
                    let isOn = selectedFields.contains(field)
                    Button { toggle(field) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: field.icon)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(isOn ? Theme.accent : Theme.textTertiary)
                                .frame(width: 16)
                            Text(field.title)
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(isOn ? Theme.textPrimary : Theme.textSecondary)
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(isOn ? Theme.accent : Theme.textTertiary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 11)
                        .background(isOn ? Theme.accent.opacity(0.10) : Theme.surfaceAlt.opacity(0.8), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(isOn ? Theme.accent.opacity(0.38) : Theme.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(renderModel.isRendering)
                }
            }
            Text("Readings follow the nearest recorded sample for video; a photo uses the samples nearest its shutter.")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Camera fields come from the captured photo's manifest and EXIF and are offered for photos only; missing values show as —.")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle()
    }

    private var renderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            PrimaryActionButton(
                title: renderModel.isCancelling ? "Cancelling…" : (renderModel.isRendering ? "Rendering \(Int(renderModel.progress * 100))%…" : (isVideo ? "Render & Share Video" : "Render & Share Photo")),
                icon: "sparkles",
                isLoading: renderModel.isRendering,
                disabled: selectedFields.isEmpty || loaded.mediaURL.path.isEmpty
            ) {
                renderModel.reset()
                renderModel.render(loaded: loaded, fields: selectedFields)
            }
            if renderModel.isRendering {
                ProgressView(value: renderModel.progress)
                    .tint(Theme.accent)
                Text(renderModel.isCancelling ? "Cancelling the render…" : (isVideo ? "Rendering \(Int(renderModel.progress * 100))% — long videos can take a while. The screen stays awake and this sheet cannot be dismissed until it finishes." : "Rendering the photo…"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                SecondaryActionButton(
                    title: renderModel.isCancelling ? "Cancelling…" : "Cancel Rendering",
                    icon: "xmark.circle.fill",
                    tint: Theme.danger,
                    disabled: renderModel.isCancelling
                ) {
                    renderModel.cancel()
                }
                .accessibilityIdentifier("renderedShare.cancel")
            } else if renderModel.wasCancelled {
                Text("Render cancelled. No incomplete file was kept.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            } else if selectedFields.isEmpty {
                Text("Choose at least one data field.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }

    @ViewBuilder
    private var resultCard: some View {
        if let url = renderModel.outputURL {
            VStack(alignment: .leading, spacing: 10) {
                Label("Rendered copy ready", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.success)
                Text(url.lastPathComponent)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                RenderedResultPreview(url: url, isVideo: isVideo, aspectRatio: previewAspectRatio)
                ShareLink(item: url) {
                    HStack(spacing: 8) {
                        Image(systemName: "square.and.arrow.up")
                        Text(isVideo ? "Share Rendered Video" : "Share Rendered Photo")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                    }
                    .foregroundStyle(Color(hex: 0x1A1200))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                }
                .buttonStyle(.plain)
                SecondaryActionButton(
                    title: isSavingToPhotos ? "Saving…" : (didSaveToPhotos ? "Saved to Photos" : "Save Rendered \(isVideo ? "Video" : "Photo") to Photos"),
                    icon: didSaveToPhotos ? "checkmark.circle.fill" : "square.and.arrow.down",
                    tint: didSaveToPhotos ? Theme.success : Theme.teal,
                    disabled: isSavingToPhotos
                ) {
                    saveRendered(url)
                }
                .accessibilityIdentifier("renderedShare.saveToPhotos")
                if let saveError {
                    Text(saveError)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("The rendered copy is temporary. Share or save it now; the original capture archive is unchanged.")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .cardStyle()
        }
    }

    private var previewAspectRatio: CGFloat {
        if let width = loaded.manifest.media.pixelWidth, let height = loaded.manifest.media.pixelHeight,
           width > 0, height > 0 {
            return CGFloat(width) / CGFloat(height)
        }
        return isVideo ? 9.0 / 16.0 : 3.0 / 4.0
    }

    private func saveRendered(_ url: URL) {
        guard !isSavingToPhotos else { return }
        isSavingToPhotos = true
        didSaveToPhotos = false
        saveError = nil
        Task { @MainActor in
            do {
                try await PhotoLibraryExporter.saveToPhotos(mediaURL: url, isVideo: isVideo)
                didSaveToPhotos = true
            } catch {
                saveError = error.localizedDescription
            }
            isSavingToPhotos = false
        }
    }

    private func toggle(_ field: ShareOverlayField) {
        var fields = storedFields
        if fields.contains(field) { fields.remove(field) } else { fields.insert(field) }
        fieldsRaw = ShareOverlayField.rawValue(for: fields)
        if !renderModel.isRendering { renderModel.reset() }
    }
}

/// Inline preview of the newly rendered temporary media. Video gets native playback controls;
/// photos are decoded from the rendered file so the burned-in overlay is visible.
private struct RenderedResultPreview: View {
    let url: URL
    let isVideo: Bool
    let aspectRatio: CGFloat
    @State private var photo: UIImage?

    var body: some View {
        Group {
            if isVideo {
                CaptureVideoPlayer(url: url)
                    .id(url)
                    .aspectRatio(aspectRatio, contentMode: .fit)
            } else if let photo {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity, minHeight: 140)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: 360)
        .background(Color.black, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
        .accessibilityIdentifier("renderedShare.preview")
        .task(id: url) {
            if !isVideo { photo = UIImage(contentsOfFile: url.path) }
        }
    }
}

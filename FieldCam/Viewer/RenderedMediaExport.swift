import Foundation
import AVFoundation
import CoreImage
import ImageIO
import UIKit
import UniformTypeIdentifiers

enum ShareOverlayField: String, CaseIterable, Identifiable, Sendable {
    case timestamp
    case coordinates
    case altitude
    case speed
    case heading
    case attitude
    case posture
    case acceleration
    case rotation
    case pressure
    case audioSpectrum
    case camera
    case zoom
    case aperture
    case focalLength
    case shutterSpeed
    case iso

    var id: String { rawValue }

    var title: String {
        switch self {
        case .timestamp: return "Date & time"
        case .coordinates: return "GPS coordinates"
        case .altitude: return "Altitude"
        case .speed: return "Speed"
        case .heading: return "Heading"
        case .attitude: return "Roll & pitch"
        case .posture: return "Posture"
        case .acceleration: return "Acceleration"
        case .rotation: return "Rotation rate"
        case .pressure: return "Pressure"
        case .audioSpectrum: return "Audio spectrum"
        case .camera: return "Camera & lens"
        case .zoom: return "Zoom"
        case .aperture: return "Aperture"
        case .focalLength: return "Focal length"
        case .shutterSpeed: return "Shutter speed"
        case .iso: return "ISO"
        }
    }

    var compactTitle: String {
        switch self {
        case .timestamp: return "DATE & TIME"
        case .coordinates: return "COORDINATES"
        case .altitude: return "ALTITUDE"
        case .speed: return "SPEED"
        case .heading: return "HEADING"
        case .attitude: return "ROLL / PITCH"
        case .posture: return "POSTURE"
        case .acceleration: return "ACCELERATION"
        case .rotation: return "ROTATION"
        case .pressure: return "PRESSURE"
        case .audioSpectrum: return "AUDIO SPECTRUM"
        case .camera: return "CAMERA"
        case .zoom: return "ZOOM"
        case .aperture: return "APERTURE"
        case .focalLength: return "FOCAL LENGTH"
        case .shutterSpeed: return "SHUTTER"
        case .iso: return "ISO"
        }
    }

    var icon: String {
        switch self {
        case .timestamp: return "clock"
        case .coordinates: return "location"
        case .altitude: return "arrow.up.circle"
        case .speed: return "speedometer"
        case .heading: return "safari"
        case .attitude: return "rotate.3d"
        case .posture: return "iphone"
        case .acceleration: return "bolt"
        case .rotation: return "gyroscope"
        case .pressure: return "gauge"
        case .audioSpectrum: return "waveform"
        case .camera: return "camera.fill"
        case .zoom: return "plus.magnifyingglass"
        case .aperture: return "camera.aperture"
        case .focalLength: return "ruler"
        case .shutterSpeed: return "camera.shutter.button"
        case .iso: return "circle.lefthalf.filled"
        }
    }

    /// Camera/lens and exposure readings are only available for still photos.
    var isPhotoOnly: Bool {
        switch self {
        case .camera, .zoom, .aperture, .focalLength, .shutterSpeed, .iso: return true
        default: return false
        }
    }

    static let defaultSelectionRawValue = allCases.map(\.rawValue).joined(separator: ",")

    static func fields(from raw: String) -> Set<ShareOverlayField> {
        let names = Set(raw.split(separator: ",").map(String.init))
        return Set(allCases.filter { names.contains($0.rawValue) })
    }

    static func rawValue(for fields: Set<ShareOverlayField>) -> String {
        allCases.filter { fields.contains($0) }.map(\.rawValue).joined(separator: ",")
    }
}

/// Photo-only camera metadata that is not stored in CaptureManifest. Exposure values are read
/// from the captured JPEG's EXIF, formatted for the optional on-image camera fields.
struct PhotoCameraMetadata: Equatable, Sendable {
    var aperture: Double?
    var focalLengthMM: Double?
    var focalLength35mm: Double?
    var exposureTimeSeconds: Double?
    var iso: Int?

    static let empty = PhotoCameraMetadata()

    init(properties: [String: Any] = [:]) {
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        aperture = (exif[kCGImagePropertyExifFNumber as String] as? NSNumber)?.doubleValue
        focalLengthMM = (exif[kCGImagePropertyExifFocalLength as String] as? NSNumber)?.doubleValue
        focalLength35mm = (exif[kCGImagePropertyExifFocalLenIn35mmFilm as String] as? NSNumber)?.doubleValue
        exposureTimeSeconds = (exif[kCGImagePropertyExifExposureTime as String] as? NSNumber)?.doubleValue
        iso = (exif[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber])?.first?.intValue
    }

    static func read(from url: URL) -> PhotoCameraMetadata {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else {
            return .empty
        }
        return PhotoCameraMetadata(properties: properties)
    }

    /// Prefer the photographer-facing full-frame equivalent when the camera wrote one.
    var apertureText: String? {
        guard let aperture, aperture.isFinite, aperture > 0 else { return nil }
        return String(format: "f/%.1f", aperture)
    }

    var focalLengthText: String? {
        if let focalLength35mm, focalLength35mm.isFinite, focalLength35mm > 0 {
            return String(format: "%.0f mm eq.", focalLength35mm)
        }
        if let focalLengthMM, focalLengthMM.isFinite, focalLengthMM > 0 {
            return String(format: "%.1f mm", focalLengthMM)
        }
        return nil
    }

    var shutterSpeedText: String? {
        guard let exposureTimeSeconds, exposureTimeSeconds.isFinite, exposureTimeSeconds > 0 else { return nil }
        if exposureTimeSeconds >= 1 {
            return String(format: "%.1f s", exposureTimeSeconds)
        }
        let denominator = max(1, Int((1.0 / exposureTimeSeconds).rounded()))
        return "1/\(denominator) s"
    }

    var isoText: String? {
        guard let iso, iso > 0 else { return nil }
        return String(iso)
    }
}

enum RenderedMediaExportError: LocalizedError {
    case noFields
    case missingVideoTrack
    case photoDecodeFailed
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .noFields: return "Choose at least one data field to render."
        case .missingVideoTrack: return "This movie has no readable video track to render."
        case .photoDecodeFailed: return "The photo could not be decoded for rendering."
        case .exportFailed(let message): return "Rendered export failed: \(message)"
        }
    }
}

/// Stores the per-export snapshot selection while the options sheet is open.
@MainActor
final class RenderedShareModel: ObservableObject {
    @Published private(set) var isRendering = false
    @Published private(set) var isCancelling = false
    @Published private(set) var wasCancelled = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var outputURL: URL?
    @Published var errorMessage: String?
    private var renderTask: Task<Void, Never>?

    func reset() {
        guard !isRendering else { return }
        progress = 0
        outputURL = nil
        errorMessage = nil
        wasCancelled = false
    }

    func cancel() {
        guard isRendering, !isCancelling else { return }
        isCancelling = true
        renderTask?.cancel()
    }

    func render(loaded: LoadedCapture, fields: Set<ShareOverlayField>) {
        guard !isRendering else { return }
        guard !fields.isEmpty else {
            errorMessage = RenderedMediaExportError.noFields.localizedDescription
            return
        }
        isRendering = true
        isCancelling = false
        wasCancelled = false
        progress = 0
        outputURL = nil
        errorMessage = nil
        renderTask = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let url: URL
                if loaded.manifest.kind == .video {
                    url = try RenderedMediaExporter.exportVideo(loaded: loaded, fields: fields) { value in
                        Task { @MainActor [weak self] in
                            guard let self, self.isRendering, !self.isCancelling else { return }
                            self.progress = min(1, max(0, value))
                        }
                    }
                } else {
                    url = try RenderedMediaExporter.exportPhoto(loaded: loaded, fields: fields)
                }
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.outputURL = url
                    self.progress = 1
                    self.isRendering = false
                    self.isCancelling = false
                    self.wasCancelled = false
                    self.renderTask = nil
                }
            } catch is CancellationError {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.progress = 0
                    self.outputURL = nil
                    self.errorMessage = nil
                    self.isRendering = false
                    self.isCancelling = false
                    self.wasCancelled = true
                    self.renderTask = nil
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.errorMessage = error.localizedDescription
                    self.isRendering = false
                    self.isCancelling = false
                    self.renderTask = nil
                }
            }
        }
    }
}

/// Burns the chosen telemetry into a photo or a copy of a movie. The original media is untouched.
enum RenderedMediaExporter {
    static func uniqueOutputURL(extension ext: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("FieldCam-Rendered-\(UUID().uuidString).\(ext)")
    }

    // MARK: Photo

    static func exportPhoto(loaded: LoadedCapture, fields: Set<ShareOverlayField>) throws -> URL {
        if Task.isCancelled { throw CancellationError() }
        guard !fields.isEmpty else { throw RenderedMediaExportError.noFields }
        guard let image = UIImage(contentsOfFile: loaded.mediaURL.path) else {
            throw RenderedMediaExportError.photoDecodeFailed
        }
        let size: CGSize
        if let width = loaded.manifest.media.pixelWidth, let height = loaded.manifest.media.pixelHeight {
            size = CGSize(width: width, height: height)
        } else {
            size = image.size
        }
        let renderer = ShareOverlayRenderer(
            manifest: loaded.manifest,
            fields: fields,
            photoCameraMetadata: PhotoCameraMetadata.read(from: loaded.mediaURL)
        )
        let output = renderer.render(base: image, snapshot: loaded.playbackSnapshot(at: 0), canvasSize: size)
        if Task.isCancelled { throw CancellationError() }
        let data = try renderedJPEGData(output, originalMetadataFrom: loaded.mediaURL, canvasSize: size)
        let url = uniqueOutputURL(extension: "jpg")
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw RenderedMediaExportError.exportFailed(error.localizedDescription)
        }
        return url
    }

    /// Encode the composited photo while carrying over the original capture's EXIF, GPS,
    /// TIFF and other metadata. The pixels have been redrawn into an upright UIKit context,
    /// so orientation is reset to up and stored dimensions match the rendered canvas.
    private static func renderedJPEGData(_ image: UIImage, originalMetadataFrom url: URL, canvasSize: CGSize) throws -> Data {
        guard let cgImage = image.cgImage else {
            throw RenderedMediaExportError.exportFailed("The rendered image could not be encoded.")
        }
        var metadata: [String: Any] = [:]
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] {
            metadata = properties
        }
        let pixelWidth = Int(canvasSize.width.rounded())
        let pixelHeight = Int(canvasSize.height.rounded())
        metadata[kCGImagePropertyOrientation as String] = 1
        metadata[kCGImagePropertyPixelWidth as String] = pixelWidth
        metadata[kCGImagePropertyPixelHeight as String] = pixelHeight
        if var tiff = metadata[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = 1
            metadata[kCGImagePropertyTIFFDictionary as String] = tiff
        }
        if var exif = metadata[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            exif[kCGImagePropertyExifPixelXDimension as String] = pixelWidth
            exif[kCGImagePropertyExifPixelYDimension as String] = pixelHeight
            metadata[kCGImagePropertyExifDictionary as String] = exif
        }
        metadata[kCGImageDestinationLossyCompressionQuality as String] = 0.94

        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw RenderedMediaExportError.exportFailed("The rendered image could not be encoded.")
        }
        CGImageDestinationAddImage(destination, cgImage, metadata as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw RenderedMediaExportError.exportFailed("The rendered image could not be encoded.")
        }
        return data as Data
    }

    // MARK: Video

    static func exportVideo(loaded: LoadedCapture, fields: Set<ShareOverlayField>, progress: (Double) -> Void) throws -> URL {
        guard !fields.isEmpty else { throw RenderedMediaExportError.noFields }
        let asset = AVURLAsset(url: loaded.mediaURL)
        guard let track = asset.tracks(withMediaType: .video).first else {
            throw RenderedMediaExportError.missingVideoTrack
        }
        let duration = asset.duration
        guard duration.isValid, !duration.isIndefinite, duration.seconds > 0 else {
            throw RenderedMediaExportError.exportFailed("The movie has no readable duration.")
        }

        let natural = track.naturalSize
        let bounds = CGRect(origin: .zero, size: natural).applying(track.preferredTransform)
        let renderSize = CGSize(width: max(2, ceil(abs(bounds.width))), height: max(2, ceil(abs(bounds.height))))
        let nominal = track.nominalFrameRate > 1 ? Double(track.nominalFrameRate) : 30
        let fps = max(1, Int(nominal.rounded()))
        let frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))

        let composition = AVMutableVideoComposition()
        composition.renderSize = renderSize
        composition.frameDuration = frameDuration
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(track.preferredTransform.translatedBy(x: -bounds.minX, y: -bounds.minY), at: .zero)
        instruction.layerInstructions = [layer]
        composition.instructions = [instruction]

        let reader = try AVAssetReader(asset: asset)
        let videoOutput = AVAssetReaderVideoCompositionOutput(
            videoTracks: [track],
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        videoOutput.videoComposition = composition
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else {
            throw RenderedMediaExportError.exportFailed("The movie's video cannot be read for rendering.")
        }
        reader.add(videoOutput)

        let outputURL = uniqueOutputURL(extension: "mp4")
        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        } catch {
            throw RenderedMediaExportError.exportFailed(error.localizedDescription)
        }
        let compression: [String: Any] = [
            AVVideoAverageBitRateKey: max(2_000_000, Int(renderSize.width * renderSize.height * 4.0)),
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            AVVideoExpectedSourceFrameRateKey: fps,
            AVVideoMaxKeyFrameIntervalKey: fps * 2
        ]
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(renderSize.width),
            AVVideoHeightKey: Int(renderSize.height),
            AVVideoCompressionPropertiesKey: compression
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(videoInput) else {
            throw RenderedMediaExportError.exportFailed("The movie writer cannot accept video.")
        }
        writer.add(videoInput)
        let pixelAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(renderSize.width),
            kCVPixelBufferHeightKey as String: Int(renderSize.height),
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        let pixelAdaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: pixelAttributes)

        var audioInput: AVAssetWriterInput?
        var audioReader: AVAssetReader?
        var audioOutput: AVAssetReaderTrackOutput?
        if let audioTrack = asset.tracks(withMediaType: .audio).first,
           let audioReaderCandidate = try? AVAssetReader(asset: asset) {
            let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
            if audioReaderCandidate.canAdd(output) {
                audioReaderCandidate.add(output)
                let format = audioTrack.formatDescriptions.first.map { $0 as! CMFormatDescription }
                let input = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: format)
                input.expectsMediaDataInRealTime = false
                if writer.canAdd(input) {
                    writer.add(input)
                    audioInput = input
                    audioReader = audioReaderCandidate
                    audioOutput = output
                }
            }
        }

        guard writer.startWriting() else {
            throw RenderedMediaExportError.exportFailed(writer.error?.localizedDescription ?? "Could not start the movie writer.")
        }
        writer.startSession(atSourceTime: .zero)
        guard reader.startReading() else {
            writer.cancelWriting()
            throw RenderedMediaExportError.exportFailed(reader.error?.localizedDescription ?? "Could not start reading the movie.")
        }

        let audioSpectrum = fields.contains(.audioSpectrum) ? AudioSpectrumAnalyzer.analyze(url: loaded.mediaURL) : nil
        let overlay = ShareOverlayRenderer(manifest: loaded.manifest, fields: fields, audioSpectrum: audioSpectrum)
        let durationSeconds = max(0.001, duration.seconds)
        var lastReported = -1.0
        var frameCount = 0

        // AVAssetWriter applies backpressure to one input until it can interleave the other
        // inputs' samples. Feeding every video frame first and all audio afterward can therefore
        // stall the video input at an arbitrary percentage. Read and append both inputs in the
        // same loop, only pulling from an output while its writer input is ready.
        var videoFinished = false
        var audioFinished = audioInput == nil
        var idlePolls = 0
        if let audioReader {
            guard audioReader.startReading() else {
                reader.cancelReading()
                writer.cancelWriting()
                try? FileManager.default.removeItem(at: outputURL)
                throw RenderedMediaExportError.exportFailed(audioReader.error?.localizedDescription ?? "Could not read the movie's audio.")
            }
        }

        while !videoFinished || !audioFinished {
            if Task.isCancelled {
                reader.cancelReading()
                audioReader?.cancelReading()
                writer.cancelWriting()
                try? FileManager.default.removeItem(at: outputURL)
                throw CancellationError()
            }
            if writer.status == .failed {
                reader.cancelReading()
                audioReader?.cancelReading()
                writer.cancelWriting()
                try? FileManager.default.removeItem(at: outputURL)
                throw RenderedMediaExportError.exportFailed(writer.error?.localizedDescription ?? "The movie writer failed.")
            }
            var didWork = false

            if !videoFinished && videoInput.isReadyForMoreMediaData {
                if let sample = videoOutput.copyNextSampleBuffer() {
                    let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                    let seconds = max(0, pts.seconds)
                    let snapshot = loaded.playbackSnapshot(at: seconds)
                    var appendOK = true
                    var failureMessage = "Could not copy a rendered frame into its pixel buffer."
                    autoreleasepool {
                        guard let imageBuffer = CMSampleBufferGetImageBuffer(sample) else {
                            failureMessage = "The reader returned a frame without an image buffer."
                            appendOK = false
                            return
                        }
                        guard let frame = overlay.renderVideoFrame(source: imageBuffer, snapshot: snapshot, size: renderSize) else {
                            failureMessage = "A rendered frame could not be prepared for export."
                            appendOK = false
                            return
                        }
                        guard let pool = pixelAdaptor.pixelBufferPool else { failureMessage = "The video writer did not provide a pixel buffer pool."; appendOK = false; return }
                        var buffer: CVPixelBuffer?
                        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer) == kCVReturnSuccess,
                              let buffer else { failureMessage = "A destination pixel buffer could not be allocated."; appendOK = false; return }
                        guard Self.copy(frame, into: buffer).allowsAppend else { appendOK = false; return }
                        if !pixelAdaptor.append(buffer, withPresentationTime: pts) {
                            failureMessage = writer.error?.localizedDescription ?? "The movie writer rejected a rendered frame."
                            appendOK = false
                        }
                    }
                    if !appendOK {
                        reader.cancelReading()
                        audioReader?.cancelReading()
                        writer.cancelWriting()
                        try? FileManager.default.removeItem(at: outputURL)
                        throw RenderedMediaExportError.exportFailed(failureMessage)
                    }
                    frameCount += 1
                    let ratio = min(1, seconds / durationSeconds)
                    if ratio - lastReported >= 0.01 {
                        lastReported = ratio
                        progress(ratio)
                    }
                    didWork = true
                } else {
                    videoFinished = true
                    videoInput.markAsFinished()
                    didWork = true
                }
            }

            if !audioFinished, let audioInput, let audioOutput, audioInput.isReadyForMoreMediaData {
                if let sample = audioOutput.copyNextSampleBuffer() {
                    if !audioInput.append(sample) {
                        reader.cancelReading()
                        audioReader?.cancelReading()
                        writer.cancelWriting()
                        try? FileManager.default.removeItem(at: outputURL)
                        throw RenderedMediaExportError.exportFailed(writer.error?.localizedDescription ?? "Could not copy the movie's audio.")
                    }
                    didWork = true
                } else {
                    audioFinished = true
                    audioInput.markAsFinished()
                    didWork = true
                }
            }

            if writer.status == .failed {
                reader.cancelReading()
                audioReader?.cancelReading()
                writer.cancelWriting()
                try? FileManager.default.removeItem(at: outputURL)
                throw RenderedMediaExportError.exportFailed(writer.error?.localizedDescription ?? "The movie writer failed.")
            }
            if didWork {
                idlePolls = 0
            } else {
                idlePolls += 1
                if idlePolls > 15_000 {
                    reader.cancelReading()
                    audioReader?.cancelReading()
                    writer.cancelWriting()
                    try? FileManager.default.removeItem(at: outputURL)
                    throw RenderedMediaExportError.exportFailed("The video encoder stopped accepting frames. Try a shorter clip or close other apps and retry.")
                }
                Thread.sleep(forTimeInterval: 0.002)
            }
        }
        if Task.isCancelled {
            reader.cancelReading()
            audioReader?.cancelReading()
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: outputURL)
            throw CancellationError()
        }
        if reader.status == .failed {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: outputURL)
            throw RenderedMediaExportError.exportFailed(reader.error?.localizedDescription ?? "Reading the movie failed.")
        }
        if let audioReader, audioReader.status == .failed {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: outputURL)
            throw RenderedMediaExportError.exportFailed(audioReader.error?.localizedDescription ?? "Reading the movie's audio failed.")
        }

        if Task.isCancelled {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: outputURL)
            throw CancellationError()
        }
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting { semaphore.signal() }
        semaphore.wait()
        guard writer.status == .completed else {
            let message = writer.error?.localizedDescription ?? "The movie was not completed."
            try? FileManager.default.removeItem(at: outputURL)
            throw RenderedMediaExportError.exportFailed(message)
        }
        progress(1)
        return outputURL
    }

    /// Returns false when Core Graphics cannot access or draw into the destination pixel buffer.
    /// The caller must not append the buffer in that case.
    static func copy(_ image: CGImage, into buffer: CVPixelBuffer) -> FramePixelCopyResult {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return .missingBaseAddress }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let context = CGContext(
            data: base,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else { return .contextUnavailable }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return .copied
    }
}

/// Draws a sampled data panel over a base image. All layout values are relative to the output width,
/// so the same design works for 1080×1920 movies and 3024×4032 photos.
struct ShareOverlayRenderer {
    let manifest: CaptureManifest
    let fields: [ShareOverlayField]
    private let audioSpectrum: AudioSpectrumAnalysis?
    private let photoCameraMetadata: PhotoCameraMetadata
    private let dateFormatter: DateFormatter
    private let ciContext: CIContext

    init(
        manifest: CaptureManifest,
        fields: Set<ShareOverlayField>,
        audioSpectrum: AudioSpectrumAnalysis? = nil,
        photoCameraMetadata: PhotoCameraMetadata = .empty
    ) {
        self.manifest = manifest
        let allowedFields = fields.filter { field in
            if field == .audioSpectrum { return manifest.kind == .video }
            if field.isPhotoOnly { return manifest.kind == .photo }
            return true
        }
        self.fields = ShareOverlayField.allCases.filter { allowedFields.contains($0) }
        self.audioSpectrum = audioSpectrum
        self.photoCameraMetadata = manifest.kind == .photo ? photoCameraMetadata : .empty
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: manifest.device.timeZoneIdentifier) ?? .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        self.dateFormatter = formatter
        self.ciContext = CIContext(options: [.cacheIntermediates: false])
    }

    func render(base: UIImage, snapshot: PlaybackSnapshot, canvasSize: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: canvasSize, format: format).image { _ in
            base.draw(in: CGRect(origin: .zero, size: canvasSize))
            drawOverlay(size: canvasSize, snapshot: snapshot)
        }
    }

    func renderVideoFrame(source: CVPixelBuffer, snapshot: PlaybackSnapshot, size: CGSize) -> CGImage? {
        let ciImage = CIImage(cvPixelBuffer: source)
        guard let baseCG = ciContext.createCGImage(ciImage, from: ciImage.extent) else { return nil }
        let base = UIImage(cgImage: baseCG, scale: 1, orientation: .up)
        return render(base: base, snapshot: snapshot, canvasSize: size).cgImage
    }

    private func cameraLensName(_ raw: String) -> String {
        switch raw {
        case "ultraWide": return "Ultra Wide"
        case "telephoto": return "Telephoto"
        case "wide": return "Wide"
        default: return raw.capitalized
        }
    }

    private func cameraDescription(_ camera: CameraInfo) -> String {
        let position = camera.position.lowercased() == "front" ? "Front" : "Back"
        return "\(position) · \(cameraLensName(camera.lens))"
    }

    private func value(for field: ShareOverlayField, snapshot: PlaybackSnapshot) -> String {
        switch field {
        case .timestamp:
            return dateFormatter.string(from: snapshot.captureDate)
        case .coordinates:
            guard let location = snapshot.location else { return "—" }
            return "\(AppFormat.coordinate(location.latitude, isLatitude: true)), \(AppFormat.coordinate(location.longitude, isLatitude: false))"
        case .altitude:
            guard let location = snapshot.location else { return "—" }
            return String(format: "%.2f m", location.altitude)
        case .speed:
            guard let speed = snapshot.speedMetersPerSecond else { return "—" }
            return String(format: "%.2f m/s", speed)
        case .heading:
            guard let heading = snapshot.headingDegrees else { return "—" }
            return String(format: "%.0f°", CompassDialView.normalized(heading))
        case .attitude:
            guard let orientation = snapshot.orientation else { return "—" }
            return String(format: "ROLL %+.1f° · PITCH %.1f°", orientation.rollDegrees, orientation.pitchDegrees)
        case .posture:
            guard let posture = snapshot.orientation?.posture else { return "—" }
            return posture.displayName
        case .acceleration:
            guard let sensor = snapshot.sensor else { return "—" }
            return String(format: "%.2f g", sensor.userAccelerationMagnitudeG)
        case .rotation:
            guard let sensor = snapshot.sensor else { return "—" }
            return String(format: "%.2f rad/s", sensor.rotationRateMagnitudeRadS)
        case .pressure:
            guard let pressure = snapshot.sensor?.pressureHectopascals else { return "—" }
            return String(format: "%.1f hPa", pressure)
        case .audioSpectrum:
            return ""
        case .camera:
            guard let camera = manifest.camera else { return "—" }
            return cameraDescription(camera)
        case .zoom:
            guard let camera = manifest.camera else { return "—" }
            return AppFormat.zoom(camera.zoomFactor)
        case .aperture:
            return photoCameraMetadata.apertureText ?? "—"
        case .focalLength:
            return photoCameraMetadata.focalLengthText ?? "—"
        case .shutterSpeed:
            return photoCameraMetadata.shutterSpeedText ?? "—"
        case .iso:
            return photoCameraMetadata.isoText ?? "—"
        }
    }

    private func drawOverlay(size: CGSize, snapshot: PlaybackSnapshot) {
        guard !fields.isEmpty else { return }
        let u = max(0.5, size.width / 1080.0)
        let margin = 20 * u
        let padding = 12 * u
        let width = size.width - margin * 2
        let columnGap = 16 * u
        let columnWidth = (width - columnGap) / 2
        let entries = fields.filter { $0 != .audioSpectrum }.map { (field: $0, value: value(for: $0, snapshot: snapshot)) }
        let rows = (entries.count + 1) / 2
        let rowHeight = 40 * u
        let rowGap = 8 * u
        let headerChipHeight = 22 * u
        let showsAudioSpectrum = fields.contains(.audioSpectrum) && audioSpectrum != nil
        let waveGap = 8 * u
        let waveHeight = 60 * u
        let contentHeight = padding * 2 + headerChipHeight + 8 * u + CGFloat(rows) * rowHeight + CGFloat(max(0, rows - 1)) * rowGap + (showsAudioSpectrum ? waveGap + waveHeight : 0)
        let panel = CGRect(x: margin, y: size.height - margin - contentHeight, width: width, height: contentHeight)

        // Only the small chips behind the header and each reading get a backdrop. Everything
        // between and around them stays fully transparent so the underlying video stays visible.
        func drawChip(_ rect: CGRect) {
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 10 * u)
            UIColor(white: 0.035, alpha: 0.72).setFill()
            path.fill()
            UIColor(white: 1, alpha: 0.16).setStroke()
            path.lineWidth = 1.0 * u
            path.stroke()
        }

        let accent = UIColor(red: 1.0, green: 0.69, blue: 0.125, alpha: 1)

        // The standalone FieldCam app mark lives at the top-left of the rendered media. Keep
        // it independent of the bottom data panel so it remains in the same place for photos
        // and videos regardless of how many readings are selected.
        if let logo = UIImage(named: "FieldCamLogo") {
            let logoSize = 22 * u
            let markPadding = 5 * u
            let markChip = CGRect(x: margin, y: margin, width: logoSize + markPadding * 2, height: logoSize + markPadding * 2)
            drawChip(markChip)
            let logoRect = markChip.insetBy(dx: markPadding, dy: markPadding)
            if let context = UIGraphicsGetCurrentContext() {
                context.saveGState()
                UIBezierPath(roundedRect: logoRect, cornerRadius: 5 * u).addClip()
                logo.draw(in: logoRect)
                context.restoreGState()
            }
        }

        let header = "FIELDCAM  ·  DATA OVERLAY" as NSString
        let headerAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 10 * u, weight: .heavy),
            .foregroundColor: accent,
            .kern: 1.1 * u
        ]
        let headerSize = header.size(withAttributes: headerAttributes)
        let headerChip = CGRect(
            x: panel.minX, y: panel.minY,
            width: headerSize.width + 16 * u, height: headerChipHeight
        )
        drawChip(headerChip)
        header.draw(
            at: CGPoint(x: headerChip.minX + 8 * u, y: headerChip.midY - headerSize.height / 2),
            withAttributes: headerAttributes
        )

        let labelAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 8.5 * u, weight: .heavy),
            .foregroundColor: UIColor(white: 1, alpha: 0.56),
            .kern: 0.6 * u
        ]
        let valueAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 15 * u, weight: .semibold),
            .foregroundColor: UIColor(white: 0.96, alpha: 1)
        ]
        let top = panel.minY + headerChipHeight + 8 * u
        for row in 0..<rows {
            let rowY = top + CGFloat(row) * (rowHeight + rowGap)
            for column in 0..<2 {
                let index = row * 2 + column
                guard index < entries.count else { continue }
                let entry = entries[index]
                let label = entry.field.compactTitle as NSString
                let value = entry.value as NSString
                let labelSize = label.size(withAttributes: labelAttributes)
                let valueSize = value.size(withAttributes: valueAttributes)
                let chipWidth = min(columnWidth, max(labelSize.width, valueSize.width) + 16 * u)
                // Edge-align the columns: first column to the leading margin, second to the trailing edge.
                let chipX = column == 0 ? panel.minX : panel.maxX - chipWidth
                let textX = chipX + 8 * u
                drawChip(CGRect(x: chipX, y: rowY - 4 * u, width: chipWidth, height: rowHeight - 2 * u))
                label.draw(at: CGPoint(x: textX, y: rowY), withAttributes: labelAttributes)
                value.draw(at: CGPoint(x: textX, y: rowY + 12 * u), withAttributes: valueAttributes)
            }
        }
        if showsAudioSpectrum, let audioSpectrum, let frame = audioSpectrum.frame(at: snapshot.playbackTime) {
            let waveY = top + CGFloat(rows) * rowHeight + CGFloat(max(0, rows - 1)) * rowGap + waveGap
            let waveRect = CGRect(x: panel.minX, y: waveY, width: width, height: waveHeight)
            drawChip(waveRect)
            let waveLabel = "MIC · AUDIO SPECTRUM" as NSString
            let waveLabelAttributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 7.5 * u, weight: .heavy),
                .foregroundColor: UIColor(white: 1, alpha: 0.62),
                .kern: 0.5 * u
            ]
            let waveLabelSize = waveLabel.size(withAttributes: waveLabelAttributes)
            waveLabel.draw(
                at: CGPoint(x: waveRect.minX + 8 * u, y: waveRect.midY - waveLabelSize.height / 2),
                withAttributes: waveLabelAttributes
            )
            let barsLeft = waveRect.minX + 8 * u + waveLabelSize.width + 10 * u
            let barsRight = waveRect.maxX - 8 * u
            let count = max(1, frame.levels.count)
            let barGap = 2 * u
            let barWidth = (barsRight - barsLeft - barGap * CGFloat(count - 1)) / CGFloat(count)
            let barsBottom = waveRect.maxY - 6 * u
            let barsHeight = waveHeight - 12 * u
            for (index, level) in frame.levels.enumerated() {
                let height = max(1.5 * u, barsHeight * CGFloat(max(0, min(1, level))))
                let item = CGRect(
                    x: barsLeft + CGFloat(index) * (barWidth + barGap),
                    y: barsBottom - height,
                    width: barWidth, height: height
                )
                let path = UIBezierPath(roundedRect: item, cornerRadius: min(barWidth, height) / 2)
                UIColor(red: 0.31, green: 0.82, blue: 0.77, alpha: 0.94).setFill()
                path.fill()
            }
        }
    }
}

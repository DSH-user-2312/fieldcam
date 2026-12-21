import Foundation
import UIKit
import AVFoundation
import CoreVideo

enum SimulatedVideoError: Error, LocalizedError {
    case writerSetupFailed(String)
    case encodingFailed(String)
    case emptyOutput

    var errorDescription: String? {
        switch self {
        case .writerSetupFailed(let detail): return "Could not start the simulated video encoder: \(detail)"
        case .encodingFailed(let detail): return "Simulated video encoding failed: \(detail)"
        case .emptyOutput: return "The simulated video encoder produced no data."
        }
    }
}

/// Renders FieldCam's synthetic camera scene for simulator-mode photos, previews and videos.
/// The same scene function feeds the live preview and every encoded frame, so captured media matches what was on screen.
enum SimulatedSceneRenderer {
    static let photoSize = CGSize(width: 1200, height: 1600)
    static let thumbnailSize = CGSize(width: 360, height: 480)
    static let videoSize = CGSize(width: 540, height: 960)
    static let videoFPS: Int32 = 20
    static let defaultLatitude = 10.7769
    static let defaultLongitude = 106.7009

    // MARK: Public image API

    static func image(
        size: CGSize,
        elapsed: TimeInterval,
        zoom: Double,
        position: CameraPosition,
        timestamp: Date,
        exposureBias: Double = 0,
        latitude: Double = defaultLatitude,
        longitude: Double = defaultLongitude,
        watermark: Bool = true
    ) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { rendererContext in
            drawScene(
                in: rendererContext.cgContext,
                size: size,
                elapsed: elapsed,
                zoom: zoom,
                position: position,
                timestamp: timestamp,
                exposureBias: exposureBias,
                latitude: latitude,
                longitude: longitude,
                watermark: watermark
            )
        }
    }

    static func photoJPEG(
        elapsed: TimeInterval,
        zoom: Double,
        position: CameraPosition,
        timestamp: Date,
        exposureBias: Double = 0,
        latitude: Double = defaultLatitude,
        longitude: Double = defaultLongitude
    ) -> Data? {
        image(
            size: photoSize,
            elapsed: elapsed,
            zoom: zoom,
            position: position,
            timestamp: timestamp,
            exposureBias: exposureBias,
            latitude: latitude,
            longitude: longitude
        ).jpegData(compressionQuality: 0.9)
    }

    static func thumbnailJPEG(
        elapsed: TimeInterval,
        zoom: Double,
        position: CameraPosition,
        timestamp: Date,
        latitude: Double = defaultLatitude,
        longitude: Double = defaultLongitude
    ) -> Data? {
        image(
            size: thumbnailSize,
            elapsed: elapsed,
            zoom: zoom,
            position: position,
            timestamp: timestamp,
            latitude: latitude,
            longitude: longitude
        ).jpegData(compressionQuality: 0.82)
    }

    // MARK: Video encoding

    /// Encodes an H.264 MP4 of synthetic camera frames. Call from a background task when possible.
    static func renderVideo(
        to url: URL,
        duration: TimeInterval,
        fps: Int32 = videoFPS,
        size: CGSize = videoSize,
        startDate: Date,
        startElapsed: TimeInterval,
        zoom: Double,
        position: CameraPosition,
        exposureBias: Double = 0,
        latitude: Double = defaultLatitude,
        longitude: Double = defaultLongitude,
        progress: ((Double) -> Void)? = nil
    ) async throws -> URL {
        let fm = FileManager.default
        try? fm.removeItem(at: url)
        let frameRate = max(5, Int(fps))
        let frameCount = max(1, Int((max(0.1, duration) * Double(frameRate)).rounded(.up)))
        let width = Int(size.width)
        let height = Int(size.height)

        do {
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            let compression: [String: Any] = [
                AVVideoAverageBitRateKey: 2_400_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: frameRate * 2
            ]
            let videoSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: compression
            ]
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            input.expectsMediaDataInRealTime = false
            guard writer.canAdd(input) else {
                throw SimulatedVideoError.writerSetupFailed("The video input was rejected.")
            }
            writer.add(input)

            let bufferAttributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ]
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: bufferAttributes)

            guard writer.startWriting() else {
                throw SimulatedVideoError.writerSetupFailed(writer.error?.localizedDescription ?? "AVAssetWriter refused to start.")
            }
            writer.startSession(atSourceTime: .zero)

            for frame in 0..<frameCount {
                var waitLoops = 0
                while !input.isReadyForMoreMediaData {
                    if writer.status == .failed {
                        throw SimulatedVideoError.encodingFailed(writer.error?.localizedDescription ?? "The encoder failed.")
                    }
                    try await Task.sleep(nanoseconds: 4_000_000)
                    waitLoops += 1
                    if waitLoops > 2_000 {
                        throw SimulatedVideoError.encodingFailed("Timed out waiting for the encoder.")
                    }
                }

                let t = Double(frame) / Double(frameRate)
                let frameImage = image(
                    size: size,
                    elapsed: startElapsed + t,
                    zoom: zoom,
                    position: position,
                    timestamp: startDate.addingTimeInterval(t),
                    exposureBias: exposureBias,
                    latitude: latitude,
                    longitude: longitude
                )
                guard let cgImage = frameImage.cgImage else {
                    throw SimulatedVideoError.encodingFailed("A simulated frame could not be rasterized.")
                }

                var pixelBuffer: CVPixelBuffer?
                let status = CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, bufferAttributes as CFDictionary, &pixelBuffer)
                guard status == kCVReturnSuccess, let buffer = pixelBuffer else {
                    throw SimulatedVideoError.encodingFailed("Could not allocate a pixel buffer.")
                }

                CVPixelBufferLockBaseAddress(buffer, [])
                if let base = CVPixelBufferGetBaseAddress(buffer),
                   let context = CGContext(
                    data: base,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
                   ) {
                    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
                }
                CVPixelBufferUnlockBaseAddress(buffer, [])

                let time = CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(frameRate))
                if !adaptor.append(buffer, withPresentationTime: time) {
                    throw SimulatedVideoError.encodingFailed(writer.error?.localizedDescription ?? "The encoder rejected a frame.")
                }
                progress?(Double(frame + 1) / Double(frameCount))
                if frame % 3 == 0 {
                    await Task.yield()
                }
            }

            input.markAsFinished()
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                writer.finishWriting {
                    continuation.resume()
                }
            }
            guard writer.status == .completed else {
                throw SimulatedVideoError.encodingFailed(writer.error?.localizedDescription ?? "The writer did not complete.")
            }
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            let byteSize = (attributes?[.size] as? NSNumber)?.intValue ?? 0
            guard byteSize > 0 else { throw SimulatedVideoError.emptyOutput }
            return url
        } catch {
            try? fm.removeItem(at: url)
            throw error
        }
    }

    // MARK: Scene drawing

    private static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> UIColor {
        UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: alpha
        )
    }

    private static func drawLinearGradient(_ ctx: CGContext, colors: [UIColor], locations: [CGFloat], from: CGPoint, to: CGPoint) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map { $0.cgColor } as CFArray, locations: locations) else { return }
        ctx.drawLinearGradient(gradient, start: from, end: to, options: [])
    }

    private static func drawRadialGradient(_ ctx: CGContext, colors: [UIColor], locations: [CGFloat], center: CGPoint, startRadius: CGFloat, endRadius: CGFloat, options: CGGradientDrawingOptions = [.drawsAfterEndLocation]) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map { $0.cgColor } as CFArray, locations: locations) else { return }
        ctx.drawRadialGradient(gradient, startCenter: center, startRadius: startRadius, endCenter: center, endRadius: endRadius, options: options)
    }

    private static func drawScene(
        in ctx: CGContext,
        size: CGSize,
        elapsed: TimeInterval,
        zoom: Double,
        position: CameraPosition,
        timestamp: Date,
        exposureBias: Double,
        latitude: Double,
        longitude: Double,
        watermark: Bool
    ) {
        UIGraphicsPushContext(ctx)
        defer { UIGraphicsPopContext() }

        let W = size.width
        let H = size.height
        let horizonY = H * 0.47

        // Full-bleed base layers (outside the zoom transform so the frame is always filled).
        drawLinearGradient(
            ctx,
            colors: [rgb(0x07162B), rgb(0x123B58), rgb(0x2E7B86), rgb(0xE99B5B)],
            locations: [0.0, 0.4, 0.8, 1.0],
            from: .zero,
            to: CGPoint(x: 0, y: horizonY)
        )
        drawLinearGradient(
            ctx,
            colors: [rgb(0x24483B), rgb(0x152B25), rgb(0x0A1412)],
            locations: [0.0, 0.45, 1.0],
            from: CGPoint(x: 0, y: horizonY),
            to: CGPoint(x: 0, y: H)
        )

        let zoomScale: CGFloat = zoom >= 1.0 ? CGFloat(1.0 + (zoom - 1.0) * 0.55) : CGFloat(0.62 + (zoom / 0.5) * 0.38 * 0.5) // 0.5x -> 0.81, 1x -> 1.0
        let effectiveZoom: CGFloat = zoom >= 1.0 ? zoomScale : CGFloat(max(0.62, 1.0 - (1.0 - zoom) * 0.38))

        // Scene transform: anchored at the horizon center for natural zooming, mirrored for the front camera.
        ctx.saveGState()
        ctx.translateBy(x: W / 2, y: horizonY)
        if position == .front {
            ctx.scaleBy(x: -1, y: 1)
        }
        ctx.scaleBy(x: effectiveZoom, y: effectiveZoom)
        ctx.translateBy(x: -W / 2, y: -horizonY)

        // Sun and glow.
        let sunCenter = CGPoint(
            x: W * CGFloat(0.5 + 0.24 * sin(elapsed * 0.045)),
            y: horizonY - H * CGFloat(0.125 + 0.03 * sin(elapsed * 0.035 + 0.6))
        )
        drawRadialGradient(
            ctx,
            colors: [rgb(0xFFC56B, 0.55), rgb(0xFF9B4A, 0.18), rgb(0xFF9B4A, 0.0)],
            locations: [0.0, 0.45, 1.0],
            center: sunCenter,
            startRadius: 0,
            endRadius: W * 0.36
        )
        let sunRadius = W * 0.075
        ctx.setFillColor(rgb(0xFFD996).cgColor)
        ctx.fillEllipse(in: CGRect(x: sunCenter.x - sunRadius, y: sunCenter.y - sunRadius, width: sunRadius * 2, height: sunRadius * 2))

        // Drifting clouds.
        for i in 0..<5 {
            let base: Double = [0.06, 0.58, 0.32, 0.8, 0.46][i]
            let speed: Double = 0.006 + Double(i) * 0.0016
            let raw = (base + elapsed * speed).truncatingRemainder(dividingBy: 1.35)
            let x = CGFloat(raw - 0.15) * W
            let y = H * CGFloat(0.10 + 0.042 * Double(i % 4))
            let width = W * CGFloat(0.26 + 0.03 * Double(i % 3))
            let height = H * 0.02
            rgb(0xFFFFFF, 0.11).setFill()
            UIBezierPath(ovalIn: CGRect(x: x, y: y, width: width, height: height)).fill()
            UIBezierPath(ovalIn: CGRect(x: x + width * 0.22, y: y - height * 0.65, width: width * 0.5, height: height * 1.25)).fill()
        }

        // Far ridge.
        drawRidge(ctx, W: W, baseY: horizonY + 2, amplitude: H * 0.155, phase: 0.4, color: rgb(0x1C4B5E, 0.82))
        // Near ridge.
        drawRidge(ctx, W: W, baseY: horizonY + 3, amplitude: H * 0.105, phase: 2.15, color: rgb(0x123845, 0.95))

        // Horizon haze.
        drawLinearGradient(
            ctx,
            colors: [rgb(0xFFB766, 0.0), rgb(0xFFB766, 0.28), rgb(0x0A1412, 0.0)],
            locations: [0.0, 0.5, 1.0],
            from: CGPoint(x: 0, y: horizonY - H * 0.05),
            to: CGPoint(x: 0, y: horizonY + H * 0.035)
        )

        // Perspective trail.
        let topCenter = W * 0.53
        let bottomCenter = W * 0.47
        let bottomY = H * 1.06
        let topHalf = W * 0.006
        let bottomHalf = W * 0.42

        let road = UIBezierPath()
        road.move(to: CGPoint(x: topCenter - topHalf, y: horizonY))
        road.addLine(to: CGPoint(x: topCenter + topHalf, y: horizonY))
        road.addLine(to: CGPoint(x: bottomCenter + bottomHalf, y: bottomY))
        road.addLine(to: CGPoint(x: bottomCenter - bottomHalf, y: bottomY))
        road.close()
        rgb(0x0A1417, 0.94).setFill()
        road.fill()

        let leftEdge = UIBezierPath()
        leftEdge.move(to: CGPoint(x: topCenter - topHalf, y: horizonY))
        leftEdge.addLine(to: CGPoint(x: bottomCenter - bottomHalf, y: bottomY))
        let rightEdge = UIBezierPath()
        rightEdge.move(to: CGPoint(x: topCenter + topHalf, y: horizonY))
        rightEdge.addLine(to: CGPoint(x: bottomCenter + bottomHalf, y: bottomY))
        rgb(0xF5C77A, 0.42).setStroke()
        leftEdge.lineWidth = max(1.5, W * 0.004)
        rightEdge.lineWidth = max(1.5, W * 0.004)
        leftEdge.stroke()
        rightEdge.stroke()

        // Moving lane dashes.
        let dashCount = 8
        for i in 0..<dashCount {
            let phase = (Double(i) / Double(dashCount) + elapsed * 0.16).truncatingRemainder(dividingBy: 1.0)
            let depth = CGFloat(phase * phase)
            let y = horizonY + depth * (bottomY - horizonY)
            let centerX = topCenter + (bottomCenter - topCenter) * depth
            let halfWidth = W * (0.012 + 0.05 * depth)
            let dashHalfHeight = H * (0.006 + 0.025 * depth)
            let rect = CGRect(x: centerX - halfWidth, y: y, width: halfWidth * 2, height: dashHalfHeight * 2)
            rgb(0xFFE2A8, 0.35 + 0.45 * CGFloat(phase)).setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: halfWidth * 0.6).fill()
        }

        // Lantern posts along the right side.
        for (index, depthValue) in [0.28, 0.52, 0.78].enumerated() {
            let depth = CGFloat(depthValue)
            let y = horizonY + depth * (H - horizonY)
            let centerX = topCenter + (bottomCenter - topCenter) * depth
            let halfWidth = topHalf + (bottomHalf - topHalf) * depth
            let x = centerX + halfWidth + W * (0.03 + 0.08 * depth)
            let poleHeight = H * (0.035 + 0.12 * depth)
            let poleWidth = max(1.5, W * (0.004 + 0.008 * depth))

            let pole = UIBezierPath()
            pole.move(to: CGPoint(x: x, y: y))
            pole.addLine(to: CGPoint(x: x, y: y - poleHeight))
            rgb(0x081114, 0.95).setStroke()
            pole.lineWidth = poleWidth
            pole.stroke()

            let lampRadius = W * (0.008 + 0.016 * depth)
            let lampCenter = CGPoint(x: x, y: y - poleHeight)
            rgb(0xFFC56B, 0.35).setFill()
            UIBezierPath(ovalIn: CGRect(x: lampCenter.x - lampRadius * 2.2, y: lampCenter.y - lampRadius * 2.2, width: lampRadius * 4.4, height: lampRadius * 4.4)).fill()
            rgb(0xFFE3A6, 0.95).setFill()
            UIBezierPath(ovalIn: CGRect(x: lampCenter.x - lampRadius, y: lampCenter.y - lampRadius, width: lampRadius * 2, height: lampRadius * 2)).fill()
            _ = index
        }

        // Left-side fence posts.
        for depthValue in [0.22, 0.42, 0.66, 0.9] {
            let depth = CGFloat(depthValue)
            let y = horizonY + depth * (H - horizonY)
            let centerX = topCenter + (bottomCenter - topCenter) * depth
            let halfWidth = topHalf + (bottomHalf - topHalf) * depth
            let x = centerX - halfWidth - W * (0.04 + 0.12 * depth)
            let postHeight = H * (0.025 + 0.07 * depth)
            let postWidth = max(1.5, W * (0.004 + 0.006 * depth))
            rgb(0x0A1315, 0.9).setFill()
            UIBezierPath(roundedRect: CGRect(x: x - postWidth / 2, y: y - postHeight, width: postWidth, height: postHeight), cornerRadius: postWidth * 0.4).fill()
        }

        // Foreground silhouettes.
        let leftForeground = UIBezierPath()
        leftForeground.move(to: CGPoint(x: -W * 0.05, y: H * 1.02))
        leftForeground.addLine(to: CGPoint(x: -W * 0.05, y: H * 0.86))
        leftForeground.addCurve(to: CGPoint(x: W * 0.2, y: H * 0.95), controlPoint1: CGPoint(x: W * 0.04, y: H * 0.88), controlPoint2: CGPoint(x: W * 0.1, y: H * 0.92))
        leftForeground.addCurve(to: CGPoint(x: W * 0.3, y: H * 1.05), controlPoint1: CGPoint(x: W * 0.26, y: H * 0.97), controlPoint2: CGPoint(x: W * 0.28, y: H * 1.0))
        leftForeground.close()
        rgb(0x07100E, 0.94).setFill()
        leftForeground.fill()

        let rightForeground = UIBezierPath()
        rightForeground.move(to: CGPoint(x: W * 1.05, y: H * 1.02))
        rightForeground.addLine(to: CGPoint(x: W * 1.05, y: H * 0.84))
        rightForeground.addCurve(to: CGPoint(x: W * 0.8, y: H * 0.94), controlPoint1: CGPoint(x: W * 0.97, y: H * 0.87), controlPoint2: CGPoint(x: W * 0.9, y: H * 0.91))
        rightForeground.addCurve(to: CGPoint(x: W * 0.68, y: H * 1.05), controlPoint1: CGPoint(x: W * 0.73, y: H * 0.97), controlPoint2: CGPoint(x: W * 0.7, y: H * 1.0))
        rightForeground.close()
        rgb(0x07100E, 0.94).setFill()
        rightForeground.fill()

        // Small tracked object drifting across the sky (gives the scene a moving focal point).
        let droneCenter = CGPoint(
            x: W * CGFloat(0.5 + 0.25 * sin(elapsed * 0.42 + 0.4)),
            y: H * CGFloat(0.30 + 0.045 * sin(elapsed * 0.84 + 1.1))
        )
        let droneRadius = W * 0.022
        let droneRing = UIBezierPath(ovalIn: CGRect(x: droneCenter.x - droneRadius, y: droneCenter.y - droneRadius, width: droneRadius * 2, height: droneRadius * 2))
        rgb(0x7CF3E4, 0.95).setStroke()
        droneRing.lineWidth = max(1.5, W * 0.004)
        droneRing.stroke()
        rgb(0xFFE3A6, 0.95).setFill()
        let coreRadius = droneRadius * 0.34
        UIBezierPath(ovalIn: CGRect(x: droneCenter.x - coreRadius, y: droneCenter.y - coreRadius, width: coreRadius * 2, height: coreRadius * 2)).fill()
        rgb(0x7CF3E4, 0.75).setStroke()
        for angle in stride(from: 0.0, to: Double.pi * 2, by: Double.pi / 2) {
            let tick = UIBezierPath()
            tick.move(to: CGPoint(x: droneCenter.x + cos(angle) * droneRadius * 1.25, y: droneCenter.y + sin(angle) * droneRadius * 1.25))
            tick.addLine(to: CGPoint(x: droneCenter.x + cos(angle) * droneRadius * 1.85, y: droneCenter.y + sin(angle) * droneRadius * 1.85))
            tick.lineWidth = max(1.2, W * 0.003)
            tick.stroke()
        }

        ctx.restoreGState()

        // Vignette.
        drawRadialGradient(
            ctx,
            colors: [rgb(0x000000, 0.0), rgb(0x000000, 0.0), rgb(0x000000, 0.42)],
            locations: [0.0, 0.58, 1.0],
            center: CGPoint(x: W / 2, y: H * 0.48),
            startRadius: 0,
            endRadius: max(W, H) * 0.72
        )

        // Exposure simulation overlay.
        if exposureBias > 0.01 {
            rgb(0xFFFFFF, CGFloat(min(0.24, exposureBias * 0.075))).setFill()
            UIBezierPath(rect: CGRect(origin: .zero, size: size)).fill()
        } else if exposureBias < -0.01 {
            rgb(0x000000, CGFloat(min(0.42, -exposureBias * 0.13))).setFill()
            UIBezierPath(rect: CGRect(origin: .zero, size: size)).fill()
        }

        if watermark {
            drawWatermark(
                size: size,
                position: position,
                timestamp: timestamp,
                zoom: zoom,
                latitude: latitude,
                longitude: longitude
            )
        }
    }

    private static func drawRidge(_ ctx: CGContext, W: CGFloat, baseY: CGFloat, amplitude: CGFloat, phase: Double, color: UIColor) {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: -W * 0.25, y: baseY))
        var x: CGFloat = -0.25
        while x <= 1.25 {
            let peak = 0.34 + 0.34 * sin(Double(x) * 5.8 + phase) + 0.22 * sin(Double(x) * 12.7 + phase * 1.9) + 0.12 * sin(Double(x) * 23.0 + phase * 0.7)
            let clamped = max(0.04, min(0.95, peak))
            path.addLine(to: CGPoint(x: x * W, y: baseY - amplitude * CGFloat(clamped)))
            x += 0.028
        }
        path.addLine(to: CGPoint(x: 1.25 * W, y: baseY + amplitude * 0.6))
        path.addLine(to: CGPoint(x: -0.25 * W, y: baseY + amplitude * 0.6))
        path.close()
        color.setFill()
        path.fill()
    }

    private static func drawWatermark(size: CGSize, position: CameraPosition, timestamp: Date, zoom: Double, latitude: Double, longitude: Double) {
        let W = size.width
        let H = size.height
        let scale = W / 720.0
        let margin = 28.0 * scale

        // Viewfinder corner brackets.
        let bracketInsetX = 22.0 * scale
        let bracketInsetY = 70.0 * scale
        let bracketLength = 30.0 * scale
        let bracket = UIBezierPath()
        let corners: [(CGPoint, CGFloat, CGFloat)] = [
            (CGPoint(x: bracketInsetX, y: bracketInsetY), 1, 1),
            (CGPoint(x: W - bracketInsetX, y: bracketInsetY), -1, 1),
            (CGPoint(x: bracketInsetX, y: H - bracketInsetY), 1, -1),
            (CGPoint(x: W - bracketInsetX, y: H - bracketInsetY), -1, -1)
        ]
        for (point, dx, dy) in corners {
            bracket.move(to: CGPoint(x: point.x + dx * bracketLength, y: point.y))
            bracket.addLine(to: point)
            bracket.addLine(to: CGPoint(x: point.x, y: point.y + dy * bracketLength))
        }
        rgb(0xFFFFFF, 0.55).setStroke()
        bracket.lineWidth = max(1.2, 2.0 * scale)
        bracket.lineCapStyle = .round
        bracket.lineJoinStyle = .round
        bracket.stroke()

        // Top-left badge.
        let badgeFont = UIFont.systemFont(ofSize: max(9, 11.0 * scale), weight: .heavy)
        let badgeHeight = max(20, 24.0 * scale)
        let badgeY = 24.0 * scale
        let badgeText = "SIMULATED CAMERA"
        let badgeAttributes: [NSAttributedString.Key: Any] = [
            .font: badgeFont,
            .foregroundColor: UIColor.white,
            .kern: 1.1 * scale
        ]
        let badgeTextSize = (badgeText as NSString).size(withAttributes: badgeAttributes)
        let dotDiameter = 7.0 * scale
        let badgeWidth = badgeTextSize.width + dotDiameter + 30.0 * scale
        let badgeRect = CGRect(x: margin, y: badgeY, width: badgeWidth, height: badgeHeight)
        rgb(0x080D12, 0.66).setFill()
        UIBezierPath(roundedRect: badgeRect, cornerRadius: badgeHeight / 2).fill()
        rgb(0xFFB020).setFill()
        UIBezierPath(ovalIn: CGRect(x: badgeRect.minX + 11.0 * scale, y: badgeRect.midY - dotDiameter / 2, width: dotDiameter, height: dotDiameter)).fill()
        (badgeText as NSString).draw(at: CGPoint(x: badgeRect.minX + 11.0 * scale + dotDiameter + 7.0 * scale, y: badgeRect.midY - badgeTextSize.height / 2), withAttributes: badgeAttributes)

        // Top-right camera badge.
        let cameraText = position == .front ? "FRONT" : "REAR"
        let cameraAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: max(9, 10.5 * scale), weight: .bold),
            .foregroundColor: rgb(0xFFD996)
        ]
        let cameraSize = (cameraText as NSString).size(withAttributes: cameraAttributes)
        let cameraWidth = cameraSize.width + 22.0 * scale
        let cameraRect = CGRect(x: W - margin - cameraWidth, y: badgeY, width: cameraWidth, height: badgeHeight)
        rgb(0x080D12, 0.66).setFill()
        UIBezierPath(roundedRect: cameraRect, cornerRadius: badgeHeight / 2).fill()
        (cameraText as NSString).draw(at: CGPoint(x: cameraRect.midX - cameraSize.width / 2, y: cameraRect.midY - cameraSize.height / 2), withAttributes: cameraAttributes)

        // Bottom metadata strip.
        let metaFont = UIFont.monospacedSystemFont(ofSize: max(9, 11.0 * scale), weight: .medium)
        let metaAttributes: [NSAttributedString.Key: Any] = [
            .font: metaFont,
            .foregroundColor: UIColor.white.withAlphaComponent(0.94)
        ]
        let timeText = DateCoding.iso8601String(from: timestamp)
        let coordText = String(format: "%.5fN  %.5fE", abs(latitude), abs(longitude))
        let metaLine1 = timeText
        let metaLine2 = "GPS  " + coordText
        let lineHeight = max(13, 15.0 * scale)
        let stripHeight = lineHeight * 2 + 18.0 * scale
        let stripRect = CGRect(x: margin, y: H - margin - stripHeight, width: W - margin * 2, height: stripHeight)
        rgb(0x05090D, 0.58).setFill()
        UIBezierPath(roundedRect: stripRect, cornerRadius: 12.0 * scale).fill()
        (metaLine1 as NSString).draw(at: CGPoint(x: stripRect.minX + 12.0 * scale, y: stripRect.minY + 8.0 * scale), withAttributes: metaAttributes)
        (metaLine2 as NSString).draw(at: CGPoint(x: stripRect.minX + 12.0 * scale, y: stripRect.minY + 8.0 * scale + lineHeight), withAttributes: metaAttributes)

        let zoomText = String(format: "%.1f×", zoom)
        let zoomAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: max(10, 12.0 * scale), weight: .heavy),
            .foregroundColor: rgb(0xFFB020)
        ]
        let zoomSize = (zoomText as NSString).size(withAttributes: zoomAttributes)
        (zoomText as NSString).draw(at: CGPoint(x: stripRect.maxX - 12.0 * scale - zoomSize.width, y: stripRect.midY - zoomSize.height / 2), withAttributes: zoomAttributes)

        // Center label.
        let centerText = "SYNTHETIC VIEW"
        let centerAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: max(8, 9.5 * scale), weight: .heavy),
            .foregroundColor: UIColor.white.withAlphaComponent(0.26),
            .kern: 3.0 * scale
        ]
        let centerSize = (centerText as NSString).size(withAttributes: centerAttributes)
        (centerText as NSString).draw(at: CGPoint(x: W / 2 - centerSize.width / 2, y: H * 0.385), withAttributes: centerAttributes)
    }
}

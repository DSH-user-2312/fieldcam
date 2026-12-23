import SwiftUI
import AVFoundation
import UIKit

/// Hosts an AVCaptureVideoPreviewLayer and reports taps as both view-layer coordinates and normalized device coordinates.
struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession
    var onTap: (CGPoint, CGPoint) -> Void

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.backgroundColor = .black
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        view.updateRotationForCurrentInterface()
        view.onTap = onTap
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        if uiView.previewLayer.session !== session {
            uiView.previewLayer.session = session
        }
        uiView.updateRotationForCurrentInterface()
        uiView.onTap = onTap
    }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass {
            AVCaptureVideoPreviewLayer.self
        }

        var previewLayer: AVCaptureVideoPreviewLayer {
            layer as! AVCaptureVideoPreviewLayer
        }

        var onTap: ((CGPoint, CGPoint) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            updateRotationForCurrentInterface()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            updateRotationForCurrentInterface()
        }

        func updateRotationForCurrentInterface() {
            guard let connection = previewLayer.connection else { return }
            // RootView rotates the complete portrait canvas for landscape. The preview layer is
            // inside that transform, so its own connection keeps the portrait (90°) rotation.
            let angle: CGFloat = 90
            if connection.isVideoRotationAngleSupported(angle), connection.videoRotationAngle != angle {
                connection.videoRotationAngle = angle
            }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesEnded(touches, with: event)
            guard let touch = touches.first else { return }
            let layerPoint = touch.location(in: self)
            let devicePoint = previewLayer.captureDevicePointConverted(fromLayerPoint: layerPoint)
            onTap?(layerPoint, devicePoint)
        }
    }
}

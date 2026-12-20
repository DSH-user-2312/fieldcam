import SwiftUI
import UIKit

/// SwiftUI preview driven by the virtual camera controller's deterministic scene renderer.
struct VirtualCameraPreview: View {
    @ObservedObject var controller: CameraController
    let onTap: (CGPoint, CGPoint) -> Void

    var body: some View {
        GeometryReader { geometry in
            TimelineView(.periodic(from: .now, by: 0.125)) { timeline in
                Image(uiImage: controller.previewImage(at: timeline.date))
                    .resizable()
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
            }
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture()
                    .onEnded { value in
                        let width = max(geometry.size.width, 1)
                        let height = max(geometry.size.height, 1)
                        let devicePoint = CGPoint(x: value.location.x / width, y: value.location.y / height)
                        onTap(value.location, devicePoint)
                    }
            )
        }
    }
}

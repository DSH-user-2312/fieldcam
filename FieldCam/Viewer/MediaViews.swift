import SwiftUI
import AVKit
import UIKit

struct CaptureVideoPlayer: View {
    let url: URL
    /// When supplied, the detail screen's PlaybackClock owns the player so the telemetry
    /// readouts can follow the same playhead in the hero and full-screen viewers.
    var clock: PlaybackClock? = nil
    @State private var localPlayer: AVPlayer?

    var body: some View {
        VideoPlayer(player: clock?.player ?? localPlayer)
            .background(Color.black)
            .onAppear {
                if clock == nil, localPlayer == nil { localPlayer = AVPlayer(url: url) }
            }
            .onDisappear {
                // The shared player is paused by CaptureDetailView when the screen leaves.
                if clock == nil { localPlayer?.pause() }
            }
    }
}

struct ZoomableImageView: View {
    let image: UIImage
    var minimumScale: CGFloat = 1
    var maximumScale: CGFloat = 5

    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: geo.size.width, height: geo.size.height)
                .scaleEffect(scale)
                .offset(offset)
                .gesture(
                    MagnificationGesture()
                        .onChanged { value in
                            scale = min(max(lastScale * value, minimumScale), maximumScale)
                        }
                        .onEnded { _ in
                            lastScale = scale
                            if scale <= minimumScale + 0.01 { reset() }
                        }
                )
                .simultaneousGesture(
                    DragGesture()
                        .onChanged { value in
                            guard scale > 1.0 else { return }
                            offset = CGSize(
                                width: lastOffset.width + value.translation.width,
                                height: lastOffset.height + value.translation.height
                            )
                        }
                        .onEnded { _ in lastOffset = offset }
                )
                .onTapGesture(count: 2) {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                        if scale > 1.01 {
                            reset()
                        } else {
                            scale = 2
                            lastScale = 2
                            offset = .zero
                            lastOffset = .zero
                        }
                    }
                }
        }
        .clipped()
    }

    private func reset() {
        scale = 1
        lastScale = 1
        offset = .zero
        lastOffset = .zero
    }
}

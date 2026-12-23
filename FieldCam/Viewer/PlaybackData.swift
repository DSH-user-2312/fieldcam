import Foundation
import Combine
import AVFoundation

/// Shared helpers for looking up the telemetry that belongs to a video playhead.
enum SampleLookup {
    /// Nearest sample by timestamp. The arrays are sorted by timestamp when written.
    static func nearest<T>(_ samples: [T], to date: Date, timestamp: KeyPath<T, Date>) -> T? {
        guard !samples.isEmpty else { return nil }
        var low = 0
        var high = samples.count
        while low < high {
            let mid = (low + high) / 2
            if samples[mid][keyPath: timestamp] < date { low = mid + 1 } else { high = mid }
        }
        if low == 0 { return samples[0] }
        if low == samples.count { return samples[samples.count - 1] }
        let before = samples[low - 1]
        let after = samples[low]
        let beforeDelta = abs(before[keyPath: timestamp].timeIntervalSince(date))
        let afterDelta = abs(after[keyPath: timestamp].timeIntervalSince(date))
        return beforeDelta <= afterDelta ? before : after
    }
}

/// The telemetry visible at one video frame. Playback time zero maps to `window.shutter`.
struct PlaybackSnapshot: Equatable, Sendable {
    let playbackTime: TimeInterval
    let captureDate: Date
    let location: LocationSample?
    let heading: HeadingSample?
    let orientation: OrientationSample?
    let sensor: SensorSample?

    var headingDegrees: Double? {
        if let heading { return heading.trueHeading ?? heading.magneticHeading }
        if let orientation {
            return orientation.trueHeadingDegrees ?? orientation.magneticHeadingDegrees ?? orientation.yawDegrees
        }
        return nil
    }

    var speedMetersPerSecond: Double? {
        guard let location, location.speed >= 0 else { return nil }
        return location.speed
    }

    var hasAnyReading: Bool {
        location != nil || heading != nil || orientation != nil || sensor != nil
    }
}

extension LocationSummary {
    /// Closest of the two summary endpoints to a specific instant (used for still photos).
    func nearestLocation(to date: Date) -> LocationSample {
        let startDelta = abs(start.timestamp.timeIntervalSince(date))
        let endDelta = abs(end.timestamp.timeIntervalSince(date))
        return startDelta <= endDelta ? start : end
    }
}

extension LoadedCapture {
    /// A photo is one place and one instant: pick the GPS fix closest to its shutter.
    var photoLocationPoint: LocationSample? {
        guard manifest.kind == .photo else { return nil }
        if let sample = SampleLookup.nearest(locationSamples, to: manifest.window.shutter, timestamp: \.timestamp) {
            return sample
        }
        return manifest.summary.location?.nearestLocation(to: manifest.window.shutter)
    }

    func playbackSnapshot(at time: TimeInterval) -> PlaybackSnapshot {
        let clamped = time.isFinite ? max(0, time) : 0
        let date = manifest.window.shutter.addingTimeInterval(clamped)
        return PlaybackSnapshot(
            playbackTime: clamped,
            captureDate: date,
            location: SampleLookup.nearest(locationSamples, to: date, timestamp: \.timestamp),
            heading: SampleLookup.nearest(headingSamples, to: date, timestamp: \.timestamp),
            orientation: SampleLookup.nearest(orientationSamples, to: date, timestamp: \.timestamp),
            sensor: SampleLookup.nearest(sensorSamples, to: date, timestamp: \.timestamp)
        )
    }
}

/// Owns the AVPlayer used by the detail hero and full-screen viewer, and publishes a
/// playback clock at the video's frame cadence so the data UI follows what is on screen.
@MainActor
final class PlaybackClock: ObservableObject {
    let player = AVPlayer()

    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var nominalFrameRate: Double = 30
    @Published private(set) var isPlaying = false
    @Published private(set) var audioSpectrum: AudioSpectrumAnalysis?

    private var loadedURL: URL?
    private var audioTask: Task<Void, Never>?
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?

    init() {
        statusObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let playing = player.timeControlStatus == .playing
            guard let self else { return }
            Task { @MainActor [weak self] in
                if let self, self.isPlaying != playing { self.isPlaying = playing }
            }
        }
    }

    func load(url: URL) {
        if loadedURL == url { return }
        loadedURL = url
        player.pause()
        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        player.replaceCurrentItem(with: item)
        currentTime = 0
        isPlaying = false
        nominalFrameRate = 30
        audioSpectrum = nil
        audioTask?.cancel()
        audioTask = Task.detached(priority: .utility) { [weak self] in
            let analysis = AudioSpectrumAnalyzer.analyze(url: url)
            await MainActor.run {
                guard let self, self.loadedURL == url else { return }
                self.audioSpectrum = analysis
            }
        }
        installTimeObserver(framesPerSecond: 30)
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.isPlaying = false }
        }
        Task { [weak self] in
            let tracks = try? await asset.loadTracks(withMediaType: .video)
            if let rate = try? await tracks?.first?.load(.nominalFrameRate), rate.isFinite, rate > 1 {
                let fps = Double(rate)
                await MainActor.run {
                    guard let self, self.loadedURL == url else { return }
                    self.nominalFrameRate = fps
                    self.installTimeObserver(framesPerSecond: fps)
                }
            }
        }
    }

    func unload() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        loadedURL = nil
        audioTask?.cancel()
        audioTask = nil
        audioSpectrum = nil
        currentTime = 0
        isPlaying = false
    }

    func pause() {
        player.pause()
    }

    private func installTimeObserver(framesPerSecond: Double) {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        let fps = max(1, min(framesPerSecond, 120))
        let interval = CMTime(seconds: 1.0 / fps, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            let seconds = time.seconds
            Task { @MainActor [weak self] in
                guard let self else { return }
                if seconds.isFinite {
                    let clamped = max(0, seconds)
                    if abs(self.currentTime - clamped) > 0.0005 { self.currentTime = clamped }
                }
                let playing = self.player.timeControlStatus == .playing
                if self.isPlaying != playing { self.isPlaying = playing }
            }
        }
    }
}

import Foundation
import AVFoundation
import Accelerate

/// One short-time spectrum frame: 16 frequency bands (log-spaced, normalised per frame).
struct AudioSpectrumFrame: Equatable, Sendable {
    let time: TimeInterval
    let levels: [Float]
}

struct AudioSpectrumAnalysis: Equatable, Sendable {
    let frames: [AudioSpectrumFrame]
    let bandCount: Int

    /// Nearest spectrum frame to a playback timestamp (binary search).
    func frame(at time: TimeInterval) -> AudioSpectrumFrame? {
        guard !frames.isEmpty else { return nil }
        var low = 0
        var high = frames.count
        while low < high {
            let mid = (low + high) / 2
            if frames[mid].time < time { low = mid + 1 } else { high = mid }
        }
        if low == 0 { return frames[0] }
        if low == frames.count { return frames[frames.count - 1] }
        let before = frames[low - 1]
        let after = frames[low]
        return abs(before.time - time) <= abs(after.time - time) ? before : after
    }
}

/// On-demand FFT analysis of a recorded movie's audio track. The results are derived data
/// (not stored in the capture ZIP) and feed the playback audio card and the rendered overlay.
enum AudioSpectrumAnalyzer {
    static let bandCount = 16
    static let targetFPS: Double = 30
    /// A deliberately modest rate: enough resolution for a visual spectrum without large buffers.
    static let analysisSampleRate: Double = 11025
    static let fftSize = 1024
    static let minFrequency: Double = 60
    static let maxFrequency: Double = 5000

    /// Synchronous; call from a background task. Returns nil when the movie has no audio.
    static func analyze(url: URL) -> AudioSpectrumAnalysis? {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .audio).first else { return nil }
        let reader: AVAssetReader
        do { reader = try AVAssetReader(asset: asset) } catch { return nil }
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: analysisSampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }

        var samples: [Float] = []
        samples.reserveCapacity(Int(max(0, asset.duration.seconds) * analysisSampleRate))
        let maxSamples = Int(analysisSampleRate * 60 * 15)
        while let sampleBuffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
            let byteCount = CMBlockBufferGetDataLength(block)
            let count = byteCount / MemoryLayout<Float>.size
            guard count > 0 else { continue }
            var chunk = [Float](repeating: 0, count: count)
            let status = chunk.withUnsafeMutableBytes { bytes -> OSStatus in
                guard let destination = bytes.baseAddress else { return -1 }
                return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: byteCount, destination: destination)
            }
            guard status == noErr else { continue }
            samples.append(contentsOf: chunk)
            if samples.count > maxSamples { break }
        }
        if reader.status == .failed { return nil }
        reader.cancelReading()
        guard samples.count >= fftSize else { return nil }

        guard let fftSetup = vDSP_create_fftsetup(vDSP_Length(log2(Double(fftSize))), FFTRadix(kFFTRadix2)) else { return nil }
        defer { vDSP_destroy_fftsetup(fftSetup) }
        var window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))

        let binCount = fftSize / 2
        let binWidth = analysisSampleRate / Double(fftSize)
        var edges = [Int](repeating: 0, count: bandCount + 1)
        for index in 0...bandCount {
            let frequency = minFrequency * pow(maxFrequency / minFrequency, Double(index) / Double(bandCount))
            edges[index] = min(binCount - 1, max(1, Int(frequency / binWidth)))
        }
        let hop = max(1, Int(analysisSampleRate / targetFPS))
        var frames: [AudioSpectrumFrame] = []
        frames.reserveCapacity(samples.count / hop + 1)
        var offset = 0
        while offset < samples.count {
            let available = min(fftSize, samples.count - offset)
            var windowed = [Float](repeating: 0, count: fftSize)
            vDSP_vmul(Array(samples[offset..<(offset + available)]), 1, window, 1, &windowed, 1, vDSP_Length(available))
            var real = [Float](repeating: 0, count: binCount)
            var imaginary = [Float](repeating: 0, count: binCount)
            var magnitudes = [Float](repeating: 0, count: binCount)
            real.withUnsafeMutableBufferPointer { realBuffer in
                imaginary.withUnsafeMutableBufferPointer { imaginaryBuffer in
                    magnitudes.withUnsafeMutableBufferPointer { magnitudeBuffer in
                        var split = DSPSplitComplex(realp: realBuffer.baseAddress!, imagp: imaginaryBuffer.baseAddress!)
                        windowed.withUnsafeBufferPointer { buffer in
                            buffer.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: binCount) { complex in
                                vDSP_ctoz(complex, 2, &split, 1, vDSP_Length(binCount))
                            }
                        }
                        vDSP_fft_zrip(fftSetup, &split, 1, vDSP_Length(log2(Double(fftSize))), FFTDirection(FFT_FORWARD))
                        vDSP_zvabs(&split, 1, magnitudeBuffer.baseAddress!, 1, vDSP_Length(binCount))
                    }
                }
            }
            var raw = [Float](repeating: 0, count: bandCount)
            for band in 0..<bandCount {
                let lower = min(edges[band], binCount - 1)
                let upper = max(lower + 1, min(edges[band + 1], binCount))
                var energy: Float = 0
                for bin in lower..<upper { energy += magnitudes[bin] * magnitudes[bin] }
                raw[band] = sqrt(energy / Float(max(1, upper - lower)))
            }
            let peak = raw.max() ?? 0
            let levels: [Float] = peak > 0.0001 ? raw.map { min(1, max(0, $0 / peak)) } : raw
            frames.append(AudioSpectrumFrame(time: Double(offset) / analysisSampleRate, levels: levels))
            offset += hop
        }
        guard !frames.isEmpty else { return nil }
        return AudioSpectrumAnalysis(frames: frames, bandCount: bandCount)
    }
}

import AVFoundation
import AudioCore

public enum BackingFileError: Error, Sendable {
    case unreadable
    case renderFailed
}

/// Backing track from an audio file (MP3, M4A/AAC, WAV, AIFF...). Decoded with `AVAudioFile`; speed changes
/// use `AVAudioUnitTimePitch` (pitch kept) in a private offline engine, never the live one.
/// All work runs on a background task: call it from anywhere.
public struct FileBackingRenderer: BackingRenderer {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// Length of the audio file in seconds, nil if it cannot be read.
    public static func duration(of url: URL) -> Double? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let rate = file.processingFormat.sampleRate
        return rate > 0 ? Double(file.length) / rate : nil
    }

    /// Where the music starts in the first `limit` seconds (a first guess for the alignment).
    public static func firstSound(in url: URL, limit: Double = 60) async -> Double? {
        let renderer = FileBackingRenderer(url: url)
        let mono = try? await Task.detached(priority: .userInitiated) { try renderer.readMono(from: 0, duration: limit) }.value
        guard let mono else { return nil }
        return BackingPreparer.firstSound(in: mono.samples, sampleRate: mono.sampleRate)
    }

    public func render(from: Double, duration: Double, rate: Double, sampleRate: Double) async throws -> [Float] {
        let renderer = self
        return try await Task.detached(priority: .userInitiated) {
            try renderer.renderNow(from: from, duration: duration, rate: rate, sampleRate: sampleRate)
        }.value
    }

    // MARK: - Implementation (synchronous, background)

    func renderNow(from: Double, duration: Double, rate: Double, sampleRate: Double) throws -> [Float] {
        guard rate > 0, duration > 0, sampleRate > 0, from.isFinite else { return [] }
        let total = Int((duration / rate * sampleRate).rounded())
        // Before the file starts: silence (the count-in of a phrase at the very beginning of the song).
        let silenceAudio = max(0, -from)
        let silenceFrames = min(total, Int((silenceAudio / rate * sampleRate).rounded()))
        var out = [Float](repeating: 0, count: silenceFrames)
        let readable = duration - silenceAudio
        if readable > 0 {
            let mono = try readMono(from: max(0, from), duration: readable)
            let wanted = total - silenceFrames
            if !mono.samples.isEmpty {
                out += try stretch(mono.samples, sourceRate: mono.sampleRate, rate: rate, outputRate: sampleRate, frames: wanted)
            }
        }
        if out.count < total { out += [Float](repeating: 0, count: total - out.count) }
        return Array(out.prefix(total))
    }

    /// Mono samples of `from ..< from + duration` (clipped to the file), at the file's sample rate.
    func readMono(from: Double, duration: Double) throws -> (samples: [Float], sampleRate: Double) {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch { throw BackingFileError.unreadable }
        let format = file.processingFormat
        let rate = format.sampleRate
        guard rate > 0 else { throw BackingFileError.unreadable }
        let start = min(file.length, AVAudioFramePosition((max(0, from) * rate).rounded()))
        let end = min(file.length, AVAudioFramePosition(((from + duration) * rate).rounded(.up)))
        guard end > start else { return ([], rate) }
        let count = AVAudioFrameCount(end - start)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { throw BackingFileError.unreadable }
        file.framePosition = start
        do { try file.read(into: buffer, frameCount: count) } catch { throw BackingFileError.unreadable }
        let frames = Int(buffer.frameLength)
        let channels = Int(format.channelCount)
        guard let data = buffer.floatChannelData, channels > 0 else { throw BackingFileError.unreadable }
        var mono = [Float](repeating: 0, count: frames)
        for c in 0..<channels {
            let p = data[c]
            for i in 0..<frames { mono[i] += p[i] }
        }
        if channels > 1 {
            let scale = 1 / Float(channels)
            for i in 0..<frames { mono[i] *= scale }
        }
        return (mono, rate)
    }

    /// Plays `samples` `rate` times faster (pitch kept) and converts to `outputRate`; exactly `frames` frames.
    func stretch(_ samples: [Float], sourceRate: Double, rate: Double, outputRate: Double, frames: Int) throws -> [Float] {
        guard frames > 0 else { return [] }
        if abs(rate - 1) < 1e-9 && sourceRate == outputRate {
            return Array(samples.prefix(frames)) + [Float](repeating: 0, count: max(0, frames - samples.count))
        }
        guard let sourceFormat = AVAudioFormat(standardFormatWithSampleRate: sourceRate, channels: 1),
              let outputFormat = AVAudioFormat(standardFormatWithSampleRate: outputRate, channels: 1),
              let input = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: AVAudioFrameCount(samples.count))
        else { throw BackingFileError.renderFailed }
        input.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            input.floatChannelData![0].update(from: src.baseAddress!, count: samples.count)
        }

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let timePitch = AVAudioUnitTimePitch()
        timePitch.rate = Float(rate)
        engine.attach(player)
        engine.attach(timePitch)
        engine.connect(player, to: timePitch, format: sourceFormat)
        engine.connect(timePitch, to: engine.mainMixerNode, format: sourceFormat)
        do {
            try engine.enableManualRenderingMode(.offline, format: outputFormat, maximumFrameCount: 4096)
            try engine.start()
        } catch {
            throw BackingFileError.renderFailed
        }
        defer { engine.stop() }
        player.scheduleBuffer(input, at: nil)
        player.play()

        // The time-pitch unit delays its output: drop that much so the backing stays aligned with the tab.
        let latency = timePitch.auAudioUnit.latency
        let skip = latency > 0 && latency < 1 ? Int((latency * outputRate).rounded()) : 0
        guard let block = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat,
                                           frameCapacity: engine.manualRenderingMaximumFrameCount)
        else { throw BackingFileError.renderFailed }
        var out: [Float] = []
        out.reserveCapacity(frames + skip)
        var attempts = 0
        while out.count < frames + skip {
            let wanted = AVAudioFrameCount(min(Int(block.frameCapacity), frames + skip - out.count))
            let status: AVAudioEngineManualRenderingStatus
            do { status = try engine.renderOffline(wanted, to: block) } catch { throw BackingFileError.renderFailed }
            switch status {
            case .success:
                let n = Int(block.frameLength)
                out.append(contentsOf: UnsafeBufferPointer(start: block.floatChannelData![0], count: n))
                attempts = 0
            case .insufficientDataFromInputNode, .cannotDoInCurrentContext:
                attempts += 1
                if attempts > 100 { throw BackingFileError.renderFailed }
            case .error:
                throw BackingFileError.renderFailed
            @unknown default:
                throw BackingFileError.renderFailed
            }
        }
        return Array(out[skip..<(frames + skip)])
    }
}

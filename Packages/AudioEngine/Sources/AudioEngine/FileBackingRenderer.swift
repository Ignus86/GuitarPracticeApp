import AVFoundation
import AudioCore

public enum BackingFileError: Error, Sendable {
    case unreadable
    case renderFailed
}

/// Backing track from an audio file (MP3, M4A/AAC, WAV, AIFF...). Decoded with `AVAudioFile`; speed changes
/// use `AVAudioUnitTimePitch` (pitch kept) in a private offline engine, never the live one.
/// All work runs on a background task: call it from anywhere. Memory: the decoded range is read in chunks
/// straight into one mono array, and the output is written into one preallocated array.
public struct FileBackingRenderer: BackingRenderer {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// Length of the audio file in seconds, nil if it cannot be read.
    public static func duration(of url: URL) -> Double? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let rate = file.processingFormat.sampleRate
        return rate > 0 && file.length > 0 ? Double(file.length) / rate : nil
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
        var out: [Float] = []
        out.reserveCapacity(total)
        // Before the file starts: silence (the count-in of a phrase at the very beginning of the song).
        let silenceAudio = max(0, -from)
        let silenceFrames = min(total, Int((silenceAudio / rate * sampleRate).rounded()))
        out.append(contentsOf: repeatElement(0, count: silenceFrames))
        let readable = duration - silenceAudio
        if readable > 0 && out.count < total {
            let mono = try readMono(from: max(0, from), duration: readable)
            if !mono.samples.isEmpty {
                try stretch(mono.samples, sourceRate: mono.sampleRate, rate: rate, outputRate: sampleRate,
                            frames: total - out.count, into: &out)
            }
        }
        if out.count < total { out.append(contentsOf: repeatElement(0, count: total - out.count)) }
        if out.count > total { out.removeLast(out.count - total) }
        return out
    }

    /// Mono samples of `from ..< from + duration` (clipped to the file), at the file's sample rate, read in chunks.
    func readMono(from: Double, duration: Double) throws -> (samples: [Float], sampleRate: Double) {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch { throw BackingFileError.unreadable }
        let format = file.processingFormat
        let rate = format.sampleRate
        let channels = Int(format.channelCount)
        guard rate > 0, channels > 0 else { throw BackingFileError.unreadable }
        let start = min(file.length, AVAudioFramePosition((max(0, from) * rate).rounded()))
        let end = min(file.length, AVAudioFramePosition(((from + duration) * rate).rounded(.up)))
        guard end > start else { return ([], rate) }
        let chunk: AVAudioFrameCount = 16_384
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { throw BackingFileError.unreadable }
        var mono: [Float] = []
        mono.reserveCapacity(Int(end - start))
        file.framePosition = start
        let scale = 1 / Float(channels)
        while file.framePosition < end {
            let wanted = AVAudioFrameCount(min(AVAudioFramePosition(chunk), end - file.framePosition))
            do { try file.read(into: buffer, frameCount: wanted) } catch { throw BackingFileError.unreadable }
            let frames = Int(buffer.frameLength)
            guard frames > 0, let data = buffer.floatChannelData else { break }
            for i in 0..<frames {
                var sum: Float = 0
                for c in 0..<channels { sum += data[c][i] }
                mono.append(sum * scale)
            }
        }
        return (mono, rate)
    }

    /// Plays `samples` `rate` times faster (pitch kept), converts to `outputRate` and appends `frames` frames
    /// (fewer if the audio ends) to `out`.
    func stretch(_ samples: [Float], sourceRate: Double, rate: Double, outputRate: Double, frames: Int,
                 into out: inout [Float]) throws {
        guard frames > 0 else { return }
        if abs(rate - 1) < 1e-9 && sourceRate == outputRate {
            out.append(contentsOf: samples.prefix(frames))
            return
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
        } catch {
            throw BackingFileError.renderFailed
        }
        // The mixer→output link was made with the hardware format before offline mode: make it explicit.
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: outputFormat)
        do { try engine.start() } catch { throw BackingFileError.renderFailed }
        defer { engine.stop() }
        player.scheduleBuffer(input, at: nil)
        player.play()

        guard let block = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat,
                                           frameCapacity: engine.manualRenderingMaximumFrameCount)
        else { throw BackingFileError.renderFailed }
        // The time-pitch unit delays its output: render that much first and drop it, so the backing stays
        // aligned with the tab.
        let latency = timePitch.auAudioUnit.latency
        var skip = latency > 0 && latency < 1 ? Int((latency * outputRate).rounded()) : 0
        var produced = 0
        var stalls = 0
        while produced < frames {
            let wanted = AVAudioFrameCount(min(Int(block.frameCapacity), skip > 0 ? skip : frames - produced))
            let status: AVAudioEngineManualRenderingStatus
            do { status = try engine.renderOffline(wanted, to: block) } catch { throw BackingFileError.renderFailed }
            switch status {
            case .success:
                let n = Int(block.frameLength)
                if skip > 0 {
                    skip -= min(skip, n)
                } else {
                    out.append(contentsOf: UnsafeBufferPointer(start: block.floatChannelData![0], count: n))
                    produced += n
                }
                stalls = 0
            case .insufficientDataFromInputNode, .cannotDoInCurrentContext:
                stalls += 1
                if stalls > 100 { throw BackingFileError.renderFailed }
            case .error:
                throw BackingFileError.renderFailed
            @unknown default:
                throw BackingFileError.renderFailed
            }
        }
    }
}

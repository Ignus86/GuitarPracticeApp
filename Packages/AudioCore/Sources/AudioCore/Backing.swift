import Foundation
import PracticeCore

/// Reads a backing track (decoding and time-stretching happen here, off the real-time thread).
/// iOS: `FileBackingRenderer` in AudioEngine (AVAudioFile + AVAudioUnitTimePitch, pitch kept).
/// Tests and pure code: `SampleBackingRenderer` (linear resampling, pitch follows speed).
public protocol BackingRenderer: Sendable {
    /// Mono audio at `sampleRate` for the audio range `from ..< from + duration` (seconds into the file),
    /// played at `rate` audio seconds per output second. Output length: `duration / rate` seconds.
    /// Parts before the start or after the end of the file are silence.
    func render(from: Double, duration: Double, rate: Double, sampleRate: Double) async throws -> [Float]
}

/// Backing audio ready for a take: the count-in lead (played once) and one pass (repeated when looping).
/// Stored once; every take schedules the same samples without copying them.
public struct PreparedBacking: Sendable {
    public let lead: AudioSamples
    public let pass: AudioSamples

    public init(lead: [Float], pass: [Float]) {
        self.lead = AudioSamples(lead)
        self.pass = AudioSamples(pass)
    }
}

public enum BackingError: Error, Sendable, Equatable {
    /// Lead + pass longer than `BackingPreparer.maxSeconds` (memory).
    case tooLong
}

public enum BackingPreparer {
    /// Fade at the end of a pass so a loop does not click.
    static let fadeSeconds = 0.01
    /// Short fade-in at the start of a pass (the loop point), barely audible on the first beat.
    static let fadeInSeconds = 0.003
    /// Longest backing prepared for one take (lead + pass at the practised speed): ~92 MB of mono floats at
    /// 48 kHz. Longer phrases play without the backing.
    public static let maxSeconds = 480.0

    /// Renders the lead and every piece of the pass, at exact frame counts.
    public static func prepare(_ segment: BackingSegment, renderer: any BackingRenderer,
                               sampleRate: Double) async throws -> PreparedBacking {
        guard segment.leadDuration + segment.passDuration <= maxSeconds else { throw BackingError.tooLong }
        let leadFrames = max(0, Int((segment.leadDuration * sampleRate).rounded()))
        let lead = try await render(from: segment.audioStart, frames: leadFrames, segment: segment, renderer: renderer,
                                    sampleRate: sampleRate)
        var pass: [Float] = []
        pass.reserveCapacity(Int((segment.passDuration * sampleRate).rounded()) + segment.pieces.count)
        var elapsed = 0.0
        for piece in segment.pieces {
            try Task.checkCancellation()
            // Frame count from the running total, so rounding never accumulates across pieces.
            elapsed += piece.outputDuration
            let frames = max(0, Int((elapsed * sampleRate).rounded()) - pass.count)
            pass += try await render(from: piece.audioStart, frames: frames, segment: segment, renderer: renderer,
                                     sampleRate: sampleRate)
        }
        let fadeOut = min(pass.count, Int(fadeSeconds * sampleRate))
        for i in 0..<fadeOut { pass[pass.count - 1 - i] *= Float(i) / Float(max(fadeOut, 1)) }
        let fadeIn = min(pass.count, Int(fadeInSeconds * sampleRate))
        for i in 0..<fadeIn { pass[i] *= Float(i) / Float(max(fadeIn, 1)) }
        return PreparedBacking(lead: lead, pass: pass)
    }

    private static func render(from: Double, frames: Int, segment: BackingSegment, renderer: any BackingRenderer,
                               sampleRate: Double) async throws -> [Float] {
        guard frames > 0 else { return [] }
        var audio = try await renderer.render(from: from, duration: Double(frames) / sampleRate * segment.stretch,
                                              rate: segment.stretch, sampleRate: sampleRate)
        if audio.count > frames { audio.removeLast(audio.count - frames) }
        if audio.count < frames { audio += [Float](repeating: 0, count: frames - audio.count) }
        return audio
    }

    /// Where the music starts in a recording (first 10 ms window above 10% of the loudest one), for a first
    /// guess of the alignment. Nil for silence.
    public static func firstSound(in samples: [Float], sampleRate: Double) -> Double? {
        let window = max(1, Int(0.01 * sampleRate))
        var levels: [Float] = []
        levels.reserveCapacity(samples.count / window + 1)
        var i = 0
        while i < samples.count {
            let end = min(i + window, samples.count)
            var sum: Float = 0
            for j in i..<end { sum += samples[j] * samples[j] }
            levels.append((sum / Float(end - i)).squareRoot())
            i = end
        }
        guard let peak = levels.max(), peak > 1e-4 else { return nil }
        guard let first = levels.firstIndex(where: { $0 >= peak * 0.1 }) else { return nil }
        return Double(first * window) / sampleRate
    }
}

/// Backing renderer on decoded samples with linear resampling (the pitch changes with the speed).
/// For tests, previews and the fake audio device.
public struct SampleBackingRenderer: BackingRenderer {
    public let samples: [Float]
    public let sampleRate: Double

    public init(samples: [Float], sampleRate: Double) {
        self.samples = samples
        self.sampleRate = sampleRate
    }

    public func render(from: Double, duration: Double, rate: Double, sampleRate outRate: Double) async throws -> [Float] {
        guard rate > 0, duration > 0, outRate > 0 else { return [] }
        let frames = Int((duration / rate * outRate).rounded())
        var out = [Float](repeating: 0, count: frames)
        let step = rate * sampleRate / outRate
        let first = from * sampleRate
        for i in 0..<frames {
            let position = first + Double(i) * step
            guard position >= 0 else { continue }
            let index = Int(position)
            guard index < samples.count else { break }
            let next = index + 1 < samples.count ? samples[index + 1] : 0
            let t = Float(position - Double(index))
            out[i] = samples[index] * (1 - t) + next * t
        }
        return out
    }
}

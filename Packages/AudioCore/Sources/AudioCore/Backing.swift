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
public struct PreparedBacking: Sendable {
    public var lead: [Float]
    public var pass: [Float]

    public init(lead: [Float], pass: [Float]) {
        self.lead = lead
        self.pass = pass
    }
}

public enum BackingPreparer {
    /// Fade at the end of a pass so a loop does not click.
    static let fadeSeconds = 0.01

    /// Renders the segment of a take and splits it into lead and pass at exact frame counts.
    public static func prepare(_ segment: BackingSegment, renderer: any BackingRenderer,
                               sampleRate: Double) async throws -> PreparedBacking {
        let leadFrames = max(0, Int((segment.leadDuration * sampleRate).rounded()))
        let passFrames = max(0, Int((segment.passDuration * sampleRate).rounded()))
        var audio = try await renderer.render(from: segment.audioStart, duration: segment.audioDuration,
                                              rate: segment.stretch, sampleRate: sampleRate)
        let total = leadFrames + passFrames
        if audio.count < total { audio += [Float](repeating: 0, count: total - audio.count) }
        var pass = Array(audio[leadFrames..<total])
        let fade = min(pass.count, Int(fadeSeconds * sampleRate))
        for i in 0..<fade { pass[pass.count - 1 - i] *= Float(i) / Float(max(fade, 1)) }
        return PreparedBacking(lead: Array(audio[0..<leadFrames]), pass: pass)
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

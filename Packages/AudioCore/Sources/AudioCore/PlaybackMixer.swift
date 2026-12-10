import CAtomics

/// Immutable audio to play at a given stream time, optionally repeating (metronome and guide per loop pass).
public final class ScheduledAudio: @unchecked Sendable {
    /// Stream time of the first sample.
    public let start: Double
    /// Seconds between repetitions (0 = play once).
    public let period: Double
    /// Number of plays (0 = unlimited while repeating).
    public let repeats: Int
    let samples: UnsafeMutableBufferPointer<Float>

    public init(start: Double, samples source: [Float], period: Double = 0, repeats: Int = 1) {
        self.start = start
        self.period = max(period, 0)
        self.repeats = max(repeats, 0)
        samples = .allocate(capacity: max(source.count, 1))
        _ = samples.initialize(from: source)
        if source.isEmpty { samples[0] = 0 }
    }

    deinit { samples.deallocate() }

    var count: Int { samples.count }
}

/// Real-time mixer of the scheduled tracks (metronome, guide) into the output.
///
/// Tracks are published from a control thread with an atomic pointer swap; the render callback reads each
/// pointer once per block. Replaced tracks are kept alive for a grace period before release, so the
/// render thread never touches freed memory and never takes a lock.
public final class PlaybackMixer: @unchecked Sendable {
    public enum Track: Int, CaseIterable, Sendable {
        case countIn, metronome, guide
    }

    private let slots: UnsafeMutablePointer<catomic_ptr>
    private let gains: UnsafeMutablePointer<catomic_int64>   // Float bit patterns
    private var retired: [(audio: ScheduledAudio, at: Double)] = []   // control thread only
    public let sampleRate: Double

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate
        let n = Track.allCases.count
        slots = .allocate(capacity: n)
        gains = .allocate(capacity: n)
        for i in 0..<n {
            catomic_ptr_init(slots + i, nil)
            catomic_int64_init(gains + i, Int64(Float(1).bitPattern))
        }
    }

    deinit {
        for i in 0..<Track.allCases.count {
            if let p = catomic_ptr_exchange(slots + i, nil) { Unmanaged<ScheduledAudio>.fromOpaque(p).release() }
        }
        slots.deallocate()
        gains.deallocate()
    }

    // MARK: - Control thread

    /// Publishes (or clears, with nil) a track. `now` is the current stream time, for the release grace period.
    public func set(_ audio: ScheduledAudio?, for track: Track, now: Double) {
        let new = audio.map { Unmanaged.passRetained($0).toOpaque() }
        if let old = catomic_ptr_exchange(slots + track.rawValue, new) {
            retired.append((Unmanaged<ScheduledAudio>.fromOpaque(old).takeRetainedValue(), now))
        }
        retired.removeAll { now - $0.at > 1 }
    }

    /// Volume of a track, 0...2 (linear). Real-time safe to change at any time.
    public func setGain(_ gain: Float, for track: Track) {
        let g = gain.isFinite ? min(max(gain, 0), 2) : 1
        catomic_int64_store_release(gains + track.rawValue, Int64(g.bitPattern))
    }

    public func gain(for track: Track) -> Float {
        Float(bitPattern: UInt32(truncatingIfNeeded: catomic_int64_load_acquire(gains + track.rawValue)))
    }

    // MARK: - Real-time thread

    /// Adds the scheduled tracks into `output` (`frames` samples whose first one plays at stream time `time`).
    /// Real-time safe: no allocation, no locks.
    public func render(into output: UnsafeMutablePointer<Float>, frames: Int, time: Double) {
        for track in 0..<Track.allCases.count {
            guard let raw = catomic_ptr_load_acquire(slots + track) else { continue }
            let audio = Unmanaged<ScheduledAudio>.fromOpaque(raw).takeUnretainedValue()
            let gain = Float(bitPattern: UInt32(truncatingIfNeeded: catomic_int64_load_acquire(gains + track)))
            guard gain > 0 else { continue }
            mix(audio, gain: gain, into: output, frames: frames, time: time)
        }
    }

    private func mix(_ audio: ScheduledAudio, gain: Float, into output: UnsafeMutablePointer<Float>, frames: Int, time: Double) {
        let blockStart = Int64(((time - audio.start) * sampleRate).rounded())
        let length = Int64(audio.count)
        let periodFrames = audio.period > 0 ? Int64((audio.period * sampleRate).rounded()) : 0
        var n = 0
        while n < frames {
            let position = blockStart + Int64(n)
            var offset = position
            if periodFrames > 0 && position >= 0 {
                let repetition = position / periodFrames
                if audio.repeats > 0 && repetition >= Int64(audio.repeats) { return }
                offset = position % periodFrames
            }
            if offset < 0 {
                n += Int(min(-offset, Int64(frames - n)))           // not started yet: skip ahead
                continue
            }
            if offset >= length {
                if periodFrames == 0 { return }                     // finished
                n += Int(min(periodFrames - offset, Int64(frames - n)))
                continue
            }
            let run = Int(min(length - offset, Int64(frames - n)))
            let src = audio.samples.baseAddress! + Int(offset)
            for i in 0..<run { output[n + i] += gain * src[i] }
            n += run
        }
    }
}

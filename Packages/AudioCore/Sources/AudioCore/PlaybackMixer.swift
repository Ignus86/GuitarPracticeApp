import CAtomics
import Foundation

/// Immutable samples, shareable by several `ScheduledAudio` (a long backing track is copied once, then
/// scheduled at every take without copying again).
public final class AudioSamples: @unchecked Sendable {
    let buffer: UnsafeMutableBufferPointer<Float>

    public init(_ source: [Float]) {
        buffer = .allocate(capacity: max(source.count, 1))
        _ = buffer.initialize(from: source)
        if source.isEmpty { buffer[0] = 0 }
        count = source.count
    }

    deinit { buffer.deallocate() }

    public let count: Int
    public subscript(index: Int) -> Float { buffer[index] }
}

/// Immutable audio to play at a given stream time, optionally repeating (metronome and guide per loop pass).
public final class ScheduledAudio: @unchecked Sendable {
    /// Stream time of the first sample.
    public let start: Double
    /// Seconds between repetitions (0 = play once).
    public let period: Double
    /// Number of plays (0 = unlimited while repeating).
    public let repeats: Int
    /// Kept alive while scheduled; the render callback only uses `samples` (no retain/release).
    private let storage: AudioSamples
    let samples: UnsafeMutableBufferPointer<Float>

    public convenience init(start: Double, samples source: [Float], period: Double = 0, repeats: Int = 1) {
        self.init(start: start, storage: AudioSamples(source), period: period, repeats: repeats)
    }

    public init(start: Double, storage: AudioSamples, period: Double = 0, repeats: Int = 1) {
        self.start = start
        self.period = max(period, 0)
        self.repeats = max(repeats, 0)
        self.storage = storage
        samples = storage.buffer
    }

    var count: Int { samples.count }
}

/// Real-time mixer of the scheduled tracks (count-in, metronome, guide, backing track) into the output.
///
/// Tracks are published with an atomic pointer swap; the render callback reads each pointer once per block
/// and uses the object without retaining it. A replaced track is released only after the render callback
/// has completed two more blocks (an epoch counter), so it can never be freed while being read.
/// `set` may be called from any thread (it takes a lock, never used by the render callback).
public final class PlaybackMixer: @unchecked Sendable {
    public enum Track: Int, CaseIterable, Sendable {
        case countIn, metronome, guide
        /// Backing track during the count-in (once per take) and during the phrase (repeated each pass).
        case backingLead, backing
    }

    /// Fixed number of slots (not `Track.allCases.count`, which may allocate in unoptimized builds).
    private static let trackCount = 5

    private let slots: UnsafeMutablePointer<catomic_ptr>
    private let gains: UnsafeMutablePointer<catomic_int64>   // Float bit patterns
    private let renderEpoch: UnsafeMutablePointer<catomic_int64>
    private let retiredLock = NSLock()
    private var retired: [(audio: ScheduledAudio, epoch: Int64)] = []
    public let sampleRate: Double

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate
        slots = .allocate(capacity: Self.trackCount)
        gains = .allocate(capacity: Self.trackCount)
        renderEpoch = .allocate(capacity: 1)
        catomic_int64_init(renderEpoch, 0)
        for i in 0..<Self.trackCount {
            catomic_ptr_init(slots + i, nil)
            catomic_int64_init(gains + i, Int64(Float(1).bitPattern))
        }
    }

    deinit {
        for i in 0..<Self.trackCount {
            if let p = catomic_ptr_exchange(slots + i, nil) { Unmanaged<ScheduledAudio>.fromOpaque(p).release() }
        }
        slots.deallocate()
        gains.deallocate()
        renderEpoch.deallocate()
    }

    // MARK: - Control (any thread except the real-time one)

    /// Publishes (or clears, with nil) a track.
    public func set(_ audio: ScheduledAudio?, for track: Track) {
        let new = audio.map { Unmanaged.passRetained($0).toOpaque() }
        let old = catomic_ptr_exchange(slots + track.rawValue, new)
        let epoch = catomic_int64_load_acquire(renderEpoch)
        retiredLock.lock()
        defer { retiredLock.unlock() }
        if let old { retired.append((Unmanaged<ScheduledAudio>.fromOpaque(old).takeRetainedValue(), epoch)) }
        // Any render that could still see the old pointer started before the swap; two completed
        // blocks later it has certainly finished.
        retired.removeAll { epoch - $0.epoch >= 2 }
    }

    /// Releases tracks retired long enough ago (call occasionally, e.g. on each UI tick).
    public func collectRetired() {
        let epoch = catomic_int64_load_acquire(renderEpoch)
        retiredLock.lock()
        retired.removeAll { epoch - $0.epoch >= 2 }
        retiredLock.unlock()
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
    /// Real-time safe: no allocation, no locks, no retain/release of the tracks.
    public func render(into output: UnsafeMutablePointer<Float>, frames: Int, time: Double) {
        var track = 0
        while track < Self.trackCount {
            if let raw = catomic_ptr_load_acquire(slots + track) {
                let gain = Float(bitPattern: UInt32(truncatingIfNeeded: catomic_int64_load_acquire(gains + track)))
                if gain > 0 {
                    Unmanaged<ScheduledAudio>.fromOpaque(raw)._withUnsafeGuaranteedRef { audio in
                        Self.mix(audio, gain: gain, into: output, frames: frames, time: time, sampleRate: sampleRate)
                    }
                }
            }
            track += 1
        }
        catomic_int64_fetch_add(renderEpoch, 1)
    }

    private static func mix(_ audio: ScheduledAudio, gain: Float, into output: UnsafeMutablePointer<Float>, frames: Int,
                            time: Double, sampleRate: Double) {
        let blockStart = Int64(((time - audio.start) * sampleRate).rounded())
        let length = Int64(audio.count)
        let periodFrames = audio.period > 0 ? Int64((audio.period * sampleRate).rounded()) : 0
        guard let base = audio.samples.baseAddress else { return }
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
            let src = base + Int(offset)
            var i = 0
            while i < run {
                output[n + i] += gain * src[i]
                i += 1
            }
            n += run
        }
    }
}

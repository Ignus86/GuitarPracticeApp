import CAtomics

/// Lock-free single-producer/single-consumer ring of mono samples with capture timestamps.
///
/// - Producer: the real-time audio thread (`write`): no allocation, no locks. It never waits: if the
///   consumer falls behind, the oldest data is overwritten.
/// - Consumer: the analysis thread (`read`): gets contiguous samples with the stream time of the first one,
///   and the number of frames lost to overruns.
///
/// Overwrite detection follows the seqlock pattern: the producer bumps `pendingIndex` (relaxed) and issues a
/// release fence *before* touching the samples, then publishes `writeIndex` with a release store; the
/// consumer copies, issues an acquire fence, then reads `pendingIndex` to find which part of its copy may
/// have been overwritten meanwhile and drops it. (Samples themselves are plain memory: a torn read is
/// possible but always detected and discarded.)
public final class TimedSampleRing: @unchecked Sendable {
    public let capacity: Int
    public let sampleRate: Double
    private let mask: Int
    private let samples: UnsafeMutablePointer<Float>
    private let stampCapacity = 1024
    private let stampFrames: UnsafeMutablePointer<Int64>
    private let stampTimes: UnsafeMutablePointer<Double>
    private let writeIndex: UnsafeMutablePointer<catomic_int64>      // frames published
    private let pendingIndex: UnsafeMutablePointer<catomic_int64>    // frames being written (≥ writeIndex)
    private let stampWriteIndex: UnsafeMutablePointer<catomic_int64>
    // Consumer state.
    private var readIndex: Int64 = 0
    private var stampReadIndex: Int64 = 0
    private var stamps: [(frame: Int64, time: Double)] = []

    /// - Parameter capacity: frames kept (rounded up to a power of two). 2 s at 48 kHz is plenty.
    public init(capacity: Int, sampleRate: Double) {
        var c = 1
        while c < max(capacity, 64) { c <<= 1 }
        self.capacity = c
        self.sampleRate = sampleRate
        mask = c - 1
        samples = .allocate(capacity: c)
        samples.initialize(repeating: 0, count: c)
        stampFrames = .allocate(capacity: stampCapacity)
        stampFrames.initialize(repeating: 0, count: stampCapacity)
        stampTimes = .allocate(capacity: stampCapacity)
        stampTimes.initialize(repeating: 0, count: stampCapacity)
        writeIndex = .allocate(capacity: 1)
        catomic_int64_init(writeIndex, 0)
        pendingIndex = .allocate(capacity: 1)
        catomic_int64_init(pendingIndex, 0)
        stampWriteIndex = .allocate(capacity: 1)
        catomic_int64_init(stampWriteIndex, 0)
        stamps.reserveCapacity(64)
    }

    deinit {
        samples.deallocate()
        stampFrames.deallocate()
        stampTimes.deallocate()
        writeIndex.deallocate()
        pendingIndex.deallocate()
        stampWriteIndex.deallocate()
    }

    // MARK: - Producer (real-time thread)

    /// Appends `count` samples captured starting at stream time `time`. Real-time safe.
    public func write(_ source: UnsafePointer<Float>, count: Int, time: Double) {
        guard count > 0 else { return }
        let start = catomic_int64_load_relaxed(writeIndex)

        let s = catomic_int64_load_relaxed(stampWriteIndex)
        let slot = Int(s % Int64(stampCapacity))
        stampFrames[slot] = start
        stampTimes[slot] = time
        catomic_int64_store_release(stampWriteIndex, s + 1)

        // Announce the overwrite, then fence: the sample stores below cannot become visible before it.
        catomic_int64_fetch_add_relaxed(pendingIndex, Int64(count))
        catomic_fence_release()
        var copied = 0
        while copied < count {
            let position = Int((start + Int64(copied)) & Int64(mask))
            let chunk = min(count - copied, capacity - position)
            (samples + position).update(from: source + copied, count: chunk)
            copied += chunk
        }
        catomic_int64_store_release(writeIndex, start + Int64(count))
    }

    // MARK: - Consumer (analysis thread)

    public struct Chunk: Sendable {
        public var samples: [Float]
        /// Stream time of `samples[0]` (nil only before the first timestamp is known).
        public var time: Double?
        /// Frames overwritten before they could be read (input dropout for the analysis).
        public var dropped: Int
    }

    /// Reads up to `maxFrames` available samples. A chunk never spans a clock jump (e.g. an engine restart):
    /// it stops at the jump and the next read continues from there. Allocates: never call from the real-time thread.
    public func read(maxFrames: Int = .max) -> Chunk {
        let written = catomic_int64_load_acquire(writeIndex)
        consumeStamps()
        var dropped = 0
        if written - readIndex > Int64(capacity) {
            dropped = Int(written - Int64(capacity) - readIndex)
            readIndex = written - Int64(capacity)
        }
        var available = Int(min(written - readIndex, Int64(max(0, maxFrames))))
        // Stop before the first stamp inside the chunk that does not follow the extrapolated clock.
        if let jump = firstClockJump(after: readIndex, before: readIndex + Int64(available)) {
            available = Int(jump - readIndex)
        }
        guard available > 0 else { return Chunk(samples: [], time: time(ofFrame: readIndex), dropped: dropped) }

        var out = [Float](repeating: 0, count: available)
        out.withUnsafeMutableBufferPointer { dst in
            var copied = 0
            while copied < available {
                let position = Int((readIndex + Int64(copied)) & Int64(mask))
                let chunk = min(available - copied, capacity - position)
                (dst.baseAddress! + copied).update(from: samples + position, count: chunk)
                copied += chunk
            }
        }
        catomic_fence_acquire()
        let pending = catomic_int64_load_relaxed(pendingIndex)
        let firstValid = pending - Int64(capacity)
        var start = readIndex
        if firstValid > readIndex {
            let torn = Int(min(Int64(available), firstValid - readIndex))
            out.removeFirst(torn)
            dropped += torn
            start += Int64(torn)
        }
        let time = time(ofFrame: start)
        readIndex += Int64(available)
        return Chunk(samples: out, time: time, dropped: dropped)
    }

    /// Frames available to read now.
    public var availableFrames: Int { Int(min(catomic_int64_load_acquire(writeIndex) - readIndex, Int64(capacity))) }

    private func consumeStamps() {
        let s = catomic_int64_load_acquire(stampWriteIndex)
        if s - stampReadIndex > Int64(stampCapacity) { stampReadIndex = s - Int64(stampCapacity) }
        while stampReadIndex < s {
            let slot = Int(stampReadIndex % Int64(stampCapacity))
            stamps.append((stampFrames[slot], stampTimes[slot]))
            stampReadIndex += 1
        }
        // Keep only what can still describe unread frames (plus one anchor before them).
        if let keep = stamps.lastIndex(where: { $0.frame <= readIndex }), keep > 0 {
            stamps.removeFirst(keep)
        }
        if stamps.count > 512 { stamps.removeFirst(stamps.count - 512) }
    }

    /// Time of a frame from the latest stamp at or before it.
    private func time(ofFrame frame: Int64) -> Double? {
        guard let anchor = stamps.last(where: { $0.frame <= frame }) ?? stamps.first else { return nil }
        return anchor.time + Double(frame - anchor.frame) / sampleRate
    }

    /// First stamped frame in (from, to) whose time differs from the extrapolation by more than one frame.
    private func firstClockJump(after from: Int64, before to: Int64) -> Int64? {
        guard let base = stamps.last(where: { $0.frame <= from }) else { return nil }
        let tolerance = 1.5 / sampleRate
        for stamp in stamps where stamp.frame > from && stamp.frame < to {
            let expected = base.time + Double(stamp.frame - base.frame) / sampleRate
            if abs(stamp.time - expected) > tolerance { return stamp.frame }
        }
        return nil
    }
}

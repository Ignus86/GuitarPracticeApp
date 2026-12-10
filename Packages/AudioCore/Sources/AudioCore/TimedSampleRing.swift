import CAtomics

/// Lock-free single-producer/single-consumer ring of mono samples with capture timestamps.
///
/// - Producer: the real-time audio thread (`write`): no allocation, no locks, no Swift runtime calls
///   that could block. It never waits: if the consumer falls behind, the oldest data is overwritten.
/// - Consumer: the analysis thread (`read`): gets contiguous samples with the stream time of the first one,
///   and the number of frames lost to overruns (the consumer re-synchronizes on the most recent data).
public final class TimedSampleRing: @unchecked Sendable {
    public let capacity: Int
    public let sampleRate: Double
    private let mask: Int
    private let samples: UnsafeMutablePointer<Float>
    private let stampCapacity = 1024
    private let stampFrames: UnsafeMutablePointer<Int64>
    private let stampTimes: UnsafeMutablePointer<Double>
    private let writeIndex: UnsafeMutablePointer<catomic_int64>      // frames written so far
    private let pendingIndex: UnsafeMutablePointer<catomic_int64>    // frames being written (≥ writeIndex)
    private let stampWriteIndex: UnsafeMutablePointer<catomic_int64>
    private var readIndex: Int64 = 0                                   // consumer only
    private var stampReadIndex: Int64 = 0
    private var anchor: (frame: Int64, time: Double)?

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
        let start = catomic_int64_load_acquire(writeIndex)
        // Timestamp first (consumer only trusts stamps for frames it can see).
        let s = catomic_int64_load_acquire(stampWriteIndex)
        let slot = Int(s % Int64(stampCapacity))
        stampFrames[slot] = start
        stampTimes[slot] = time
        catomic_int64_store_release(stampWriteIndex, s + 1)

        // Announce the frames about to be overwritten before touching the samples (an acquire-release
        // read-modify-write: the copy below cannot move before it), so a reader copying old data at the
        // same time can tell its copy may be torn.
        catomic_int64_fetch_add(pendingIndex, Int64(count))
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

    /// Reads up to `maxFrames` available samples. Allocates: never call from the real-time thread.
    public func read(maxFrames: Int = .max) -> Chunk {
        let written = catomic_int64_load_acquire(writeIndex)
        var dropped = 0
        if written - readIndex > Int64(capacity) {
            dropped = Int(written - Int64(capacity) - readIndex)
            readIndex = written - Int64(capacity)
        }
        let available = Int(min(written - readIndex, Int64(max(0, maxFrames))))
        consumeStamps(upTo: written)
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
        // If the producer lapped us while copying (including a write still in progress, announced in
        // `pendingIndex`), the beginning of the copy may be torn: drop it. The fence keeps the copy's
        // reads before this check.
        catomic_fence()
        let after = catomic_int64_load_acquire(pendingIndex)
        let firstValid = after - Int64(capacity)
        var start = readIndex
        if firstValid > readIndex {
            let torn = Int(min(Int64(available), firstValid - readIndex))
            out.removeFirst(torn)
            dropped += torn
            start += Int64(torn)
        }
        readIndex += Int64(available)
        return Chunk(samples: out, time: time(ofFrame: start), dropped: dropped)
    }

    /// Frames available to read now.
    public var availableFrames: Int { Int(min(catomic_int64_load_acquire(writeIndex) - readIndex, Int64(capacity))) }

    private func consumeStamps(upTo written: Int64) {
        let s = catomic_int64_load_acquire(stampWriteIndex)
        if s - stampReadIndex > Int64(stampCapacity) { stampReadIndex = s - Int64(stampCapacity) }
        while stampReadIndex < s {
            let slot = Int(stampReadIndex % Int64(stampCapacity))
            let frame = stampFrames[slot]
            if frame <= written { anchor = (frame, stampTimes[slot]) }
            stampReadIndex += 1
        }
    }

    private func time(ofFrame frame: Int64) -> Double? {
        anchor.map { $0.time + Double(frame - $0.frame) / sampleRate }
    }
}

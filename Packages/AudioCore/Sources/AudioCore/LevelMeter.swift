import CAtomics
import Foundation

/// Input level for the meter and the "too low / clipping" warnings, measured on the real-time thread.
public final class LevelMeter: @unchecked Sendable {
    public struct Reading: Sendable, Hashable {
        /// Peak since the last reading, linear 0...1+.
        public var peak: Float
        /// RMS of the last block, dBFS.
        public var rmsDB: Float

        public var peakDB: Float { peak > 0 ? 20 * log10(peak) : -120 }
    }

    public enum Warning: Sendable, Hashable {
        case tooLow, clipping
    }

    /// Thresholds (part of the configuration): a peak at or above `clipLevel` clips; a smoothed level below
    /// `lowDB` while playing is too low.
    public let clipLevel: Float
    public let lowDB: Float
    private let peakBits = AtomicCounter(0)
    private let rmsBits = AtomicCounter(Int64(Float(-120).bitPattern))

    public init(clipLevel: Float = 0.98, lowDB: Float = -45) {
        self.clipLevel = clipLevel
        self.lowDB = lowDB
    }

    /// Real-time safe: measures a block of input.
    public func measure(_ samples: UnsafePointer<Float>, count: Int) {
        guard count > 0 else { return }
        var peak: Float = 0
        var sum: Float = 0
        var i = 0
        while i < count {
            let v = samples[i]
            let a = abs(v)
            if a > peak { peak = a }
            sum += v * v
            i += 1
        }
        let rms = (sum / Float(count)).squareRoot()
        let db = rms > 0 ? 20 * log10(rms) : -120
        let previous = Float(bitPattern: UInt32(truncatingIfNeeded: peakBits.value))
        if peak > previous { peakBits.store(Int64(peak.bitPattern)) }
        rmsBits.store(Int64(db.bitPattern))
    }

    /// Reads (and atomically resets) the peak; returns the latest block RMS.
    public func read() -> Reading {
        let peak = Float(bitPattern: UInt32(truncatingIfNeeded: peakBits.exchange(0)))
        let rms = Float(bitPattern: UInt32(truncatingIfNeeded: rmsBits.value))
        return Reading(peak: peak, rmsDB: rms)
    }

    /// Warning for a reading taken while the player is supposed to be playing. `smoothedDB` (e.g. the
    /// maximum RMS over the last half second) avoids a flickering "too low" between notes.
    public func warning(for reading: Reading, smoothedDB: Float? = nil) -> Warning? {
        if reading.peak >= clipLevel { return .clipping }
        if (smoothedDB ?? reading.rmsDB) < lowDB { return .tooLow }
        return nil
    }
}

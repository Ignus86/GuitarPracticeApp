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

    private let peakBits: UnsafeMutablePointer<catomic_int64>
    private let rmsBits: UnsafeMutablePointer<catomic_int64>
    /// Thresholds (from the configuration): peak at or above `clipLevel` clips; RMS below `lowDB` while playing is too low.
    public var clipLevel: Float = 0.98
    public var lowDB: Float = -45

    public init() {
        peakBits = .allocate(capacity: 1)
        rmsBits = .allocate(capacity: 1)
        catomic_int64_init(peakBits, 0)
        catomic_int64_init(rmsBits, Int64(Float(-120).bitPattern))
    }

    deinit {
        peakBits.deallocate()
        rmsBits.deallocate()
    }

    /// Real-time safe: measures a block of input.
    public func measure(_ samples: UnsafePointer<Float>, count: Int) {
        guard count > 0 else { return }
        var peak: Float = 0
        var sum: Float = 0
        for i in 0..<count {
            let v = samples[i]
            let a = abs(v)
            if a > peak { peak = a }
            sum += v * v
        }
        let rms = (sum / Float(count)).squareRoot()
        let db = rms > 0 ? 20 * log10(rms) : -120
        let previous = Float(bitPattern: UInt32(truncatingIfNeeded: catomic_int64_load_acquire(peakBits)))
        if peak > previous { catomic_int64_store_release(peakBits, Int64(peak.bitPattern)) }
        catomic_int64_store_release(rmsBits, Int64(db.bitPattern))
    }

    /// Reads (and resets) the peak; returns the latest RMS. Call from the UI/analysis side.
    public func read() -> Reading {
        let peak = Float(bitPattern: UInt32(truncatingIfNeeded: catomic_int64_load_acquire(peakBits)))
        catomic_int64_store_release(peakBits, 0)
        let rms = Float(bitPattern: UInt32(truncatingIfNeeded: catomic_int64_load_acquire(rmsBits)))
        return Reading(peak: peak, rmsDB: rms)
    }

    /// Warning for a reading taken while the player is supposed to be playing.
    public func warning(for reading: Reading) -> Warning? {
        if reading.peak >= clipLevel { return .clipping }
        if reading.rmsDB < lowDB { return .tooLow }
        return nil
    }
}

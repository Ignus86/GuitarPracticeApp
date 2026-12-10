/// One-off latency calibration: the player plays a few notes on the metronome clicks; the offset between
/// clicks and detected onsets (same stream clock, uncompensated) is the round trip to subtract.
public enum LatencyCalibrator {
    public struct Estimate: Sendable, Hashable {
        /// Round-trip latency, seconds.
        public var latency: Double
        /// Notes used after rejecting outliers.
        public var notesUsed: Int
        /// Median absolute deviation of the offsets, seconds (how steady the player and the system were).
        public var spread: Double
    }

    /// - Parameters:
    ///   - clicks: stream times of the clicks the player heard.
    ///   - onsets: stream times of the detected attacks.
    ///   - maxLatency: offsets outside 0...maxLatency (plus a little early tolerance) are ignored.
    ///   - minNotes: fewer usable notes than this give no estimate.
    public static func estimate(clicks: [Double], onsets: [Double], maxLatency: Double = 0.3, minNotes: Int = 4) -> Estimate? {
        let sortedClicks = clicks.filter(\.isFinite).sorted()
        guard !sortedClicks.isEmpty else { return nil }
        var offsets: [Double] = []
        for onset in onsets where onset.isFinite {
            // The click this onset answers: the latest click not after it (allowing 30 ms of anticipation).
            guard let click = sortedClicks.last(where: { $0 <= onset + 0.03 }) else { continue }
            let offset = onset - click
            if offset >= -0.03 && offset <= maxLatency { offsets.append(offset) }
        }
        guard offsets.count >= minNotes else { return nil }
        let med = median(offsets)
        let mad = median(offsets.map { abs($0 - med) })
        let kept = offsets.filter { abs($0 - med) <= 3 * mad + 0.005 }
        guard kept.count >= minNotes else { return nil }
        let latency = median(kept)
        return Estimate(latency: max(0, latency), notesUsed: kept.count, spread: median(kept.map { abs($0 - latency) }))
    }

    private static func median(_ values: [Double]) -> Double {
        let s = values.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}

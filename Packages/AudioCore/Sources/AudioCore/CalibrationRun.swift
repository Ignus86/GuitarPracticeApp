import PitchDSP
import PracticeCore
import Scoring

/// The one-off latency calibration: plays `clickCount` clicks, the player plucks a string on each one, the
/// attacks found in the clean input are compared with the click times (`LatencyCalibrator`).
/// Driven from the analysis thread like a practice session: `start`, then `process` every chunk, then `finish`.
public final class CalibrationRun {
    public let clickTimes: [Double]
    private let transcriber: NoteTranscriber
    private var origin: Double?
    private var onsets: [Double] = []

    /// - Parameters:
    ///   - start: stream time of the first click (use `earliestScheduleTime`).
    ///   - interval: seconds between clicks (0.75 s = 80 bpm, comfortable to play on).
    public init(sampleRate: Double, start: Double, clickCount: Int = 8, interval: Double = 0.75, pitch: PitchDSPConfig = PitchDSPConfig()) {
        clickTimes = (0..<max(clickCount, 1)).map { start + Double($0) * interval }
        transcriber = NoteTranscriber(sampleRate: sampleRate, config: pitch)
    }

    /// The click track to publish on the mixer's count-in slot.
    public func clickTrack(sampleRate: Double) -> ScheduledAudio {
        let clicks = clickTimes.map { ScheduledClick(time: $0, isDownbeat: true, isCountIn: true) }
        let length = (clickTimes.last ?? 0) - (clickTimes.first ?? 0) + 0.5
        return ScheduledAudio(start: clickTimes.first ?? 0,
                              samples: PlaybackPlanner(sampleRate: sampleRate).render(clicks: clicks, from: clickTimes.first ?? 0, length: length))
    }

    /// Feeds a chunk read from the input ring.
    public func process(_ chunk: TimedSampleRing.Chunk) {
        guard let time = chunk.time, !chunk.samples.isEmpty else { return }
        if origin == nil { origin = time }
        guard let origin else { return }
        let found = transcriber.process(chunk.samples)
        onsets += found.notes.filter { $0.kind == .attack }.map { origin + $0.time }
    }

    /// True once the input has passed the last click by enough to have seen its answer.
    public func isComplete(analysedUntil time: Double) -> Bool {
        time > (clickTimes.last ?? 0) + 0.5
    }

    /// The measured residual latency, or nil if too few clean notes were played.
    public func finish() -> LatencyCalibrator.Estimate? {
        if let origin { onsets += transcriber.flush().filter { $0.kind == .attack }.map { origin + $0.time } }
        return LatencyCalibrator.estimate(clicks: clickTimes, onsets: onsets)
    }
}

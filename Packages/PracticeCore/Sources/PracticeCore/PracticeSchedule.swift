import TabSynth
import Timeline

public struct ScheduledClick: Sendable, Hashable {
    /// Stream time.
    public var time: Double
    public var isDownbeat: Bool
    public var isCountIn: Bool

    public init(time: Double, isDownbeat: Bool, isCountIn: Bool) {
        self.time = time
        self.isDownbeat = isDownbeat
        self.isCountIn = isCountIn
    }
}

/// Immutable plan of what the AudioEngine must play for a take (or for "Ascolta"), in stream time.
/// Sendable: the AudioEngine queries it from its own thread without touching the session.
public struct PracticeSchedule: Sendable {
    public let takeStart: Double
    public let countInDuration: Double
    public let passDuration: Double
    /// Stream time of the first pass of this take.
    public let firstPassStart: Double
    /// Number of passes, or nil when looping until stopped.
    public let passCount: Int?
    public let metronome: Bool
    public let guide: Bool
    private let countInClicks: [ScheduledClick]
    private let phraseClicks: [Click]
    /// Guide notes relative to a pass start.
    private let guideNotes: [PerformedNote]

    init(takeStart: Double, timeline: Timeline, countInBars: Int, passCount: Int?, metronome: Bool, guide: Bool,
         synth: TabSynthConfig) {
        self.takeStart = takeStart
        passDuration = timeline.duration
        let first = timeline.bars.first
        let beats = (first?.timeSignature.numerator ?? 4) * countInBars
        countInDuration = (first?.duration ?? 0) * Double(countInBars)
        firstPassStart = takeStart + countInDuration
        self.passCount = passCount
        self.metronome = metronome
        self.guide = guide
        let beat = beats > 0 ? countInDuration / Double(beats) : 0
        let perBar = first?.timeSignature.numerator ?? 4
        countInClicks = (0..<beats).map { ScheduledClick(time: takeStart + Double($0) * beat, isDownbeat: $0 % perBar == 0, isCountIn: true) }
        phraseClicks = timeline.clicks
        guideNotes = guide ? Performance.notes(for: timeline, config: synth) : []
    }

    /// "Ascolta": the phrase played once by the guide, no count-in, no scoring; clicks only with `metronome`
    /// (useful to check the alignment of a backing track).
    public static func listen(timeline: Timeline, at start: Double, metronome: Bool = false,
                              synth: TabSynthConfig = TabSynthConfig()) -> PracticeSchedule {
        PracticeSchedule(takeStart: start, timeline: timeline, countInBars: 0, passCount: 1, metronome: metronome, guide: true, synth: synth)
    }

    public var end: Double? { passCount.map { firstPassStart + Double($0) * passDuration } }

    /// Stream time at which 0-based pass `index` of this take starts.
    public func passStart(_ index: Int) -> Double { firstPassStart + Double(index) * passDuration }

    private func passes(overlapping from: Double, _ to: Double) -> ClosedRange<Int>? {
        guard passDuration > 0, to > firstPassStart else { return nil }
        let first = max(0, Int(((from - firstPassStart) / passDuration).rounded(.down)))
        var last = Int(((to - firstPassStart) / passDuration).rounded(.down))
        if let count = passCount { last = min(last, count - 1) }
        return first <= last ? first...last : nil
    }

    /// Count-in clicks and (with the metronome on) phrase clicks with `from ≤ time < to`.
    public func clicks(from: Double, to: Double) -> [ScheduledClick] {
        var result = countInClicks.filter { $0.time >= from && $0.time < to }
        if metronome, let range = passes(overlapping: from, to) {
            for pass in range {
                let base = passStart(pass)
                for c in phraseClicks where base + c.time >= from && base + c.time < to {
                    result.append(ScheduledClick(time: base + c.time, isDownbeat: c.isDownbeat, isCountIn: false))
                }
            }
        }
        return result.sorted { $0.time < $1.time }
    }

    /// Guide notes (stream time) starting in `from ≤ time < to`; empty when the guide is off.
    public func guide(from: Double, to: Double) -> [PerformedNote] {
        guard guide, let range = passes(overlapping: from - passDuration, to) else { return [] }
        var result: [PerformedNote] = []
        for pass in range {
            let base = passStart(pass)
            for n in guideNotes where base + n.time >= from && base + n.time < to {
                var shifted = n
                shifted.time += base
                result.append(shifted)
            }
        }
        return result
    }
}

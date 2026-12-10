/// Compares expected notes with what was played and produces per-note results and a summary.
///
/// Matching is computed with dynamic programming (order-preserving, each event used at most once), because
/// in fast passages the windows of neighbouring notes overlap. The phrase is split into independent segments
/// wherever notes and events are more than two windows apart (exact: nothing can match across such a gap),
/// so long songs stay fast. Priorities: most hits, then "wrong" over "missed + extra" when an attack is in the
/// window, then the smallest timing offsets; ties go to the earlier note.
///
/// Live use: pass `judgedUntil = now − detector reporting delay − margin` (PitchDSP reports a picked note
/// ~90 ms after its attack), and feed results through `ScoreResult.stabilized(previous:)` so an outcome
/// already shown never changes.
public struct Scorer: Sendable {
    public let config: ScoringConfig

    public init(config: ScoringConfig = ScoringConfig()) {
        self.config = config.validated()
    }

    public func score(expected: [ScoringNote], played: [PlayedEvent], pitchTrack: [PitchSample] = [],
                      difficulty: Difficulty, judgedUntil: Double? = nil) -> ScoreResult {
        let window = config.window(for: difficulty)
        let until = judgedUntil.flatMap { $0.isFinite ? $0 : nil }
        let notes = expected.filter { $0.isScored && $0.time.isFinite && $0.duration.isFinite }
            .sorted { ($0.time, $0.id) < ($1.time, $1.id) }
        let skipped = expected.filter { !$0.isScored && $0.time.isFinite }
        let events = played.compactMap(Self.sanitized).sorted { $0.time < $1.time }
        let track = PitchTrack(pitchTrack.filter { $0.time.isFinite && $0.midi.isFinite && (0...140).contains($0.midi) })
        let context = Context(events: events, track: track, window: window)

        let matches = alignInSegments(notes: notes, context: context)

        var results: [NoteResult] = []
        var used = Set<Int>()
        var lastClaimed = -Double.infinity     // time of the previous note's event or evidence
        for (i, note) in notes.enumerated() {
            var result = NoteResult(noteID: note.id, outcome: .missed, offsetMs: nil, playedMidi: nil, barIndex: note.barIndex)
            if let j = matches[i] {
                used.insert(j)
                let event = events[j]
                let offset = event.time - note.time
                let pitch = eventPitch(j, context)
                result.offsetMs = offset * 1000
                result.playedMidi = pitch
                result.outcome = pitchMatches(note, eventIndex: j, context) ? timingOutcome(offset, window: window) : .wrong
                if result.outcome == .wrong, let until {
                    // Live: a better event may still arrive in the window, or the bend may still reach its target.
                    let stillOpen = note.time + window > until
                        || (note.isBend && note.time + note.duration + config.bendGrace > until)
                    if stillOpen { result.outcome = .pending }
                }
                lastClaimed = max(lastClaimed, event.time)
            } else if note.isLegato, let start = legatoEvidence(note, after: lastClaimed, context) {
                // Legato note whose pitch change was not reported as an event, but is in the pitch track.
                let offset = start - note.time
                result.offsetMs = offset * 1000
                result.playedMidi = Double(note.onsetPitch)
                result.outcome = timingOutcome(offset, window: window)
                lastClaimed = start
            } else if let until, note.time + window > until {
                result.outcome = .pending
            }
            results.append(result)
        }

        // Extra notes: unmatched attacks and pitch changes (glides never), except right around notes that are
        // shown but not scored (chords, dead notes...), which are played without penalty.
        let extras = events.indices.filter { j in
            let e = events[j]
            guard !used.contains(j), e.kind != .glide else { return false }
            if let until, e.time + window > until { return false }
            // A pitch change *to* the note that should be sounding is a late detection of it, not an extra note.
            if e.kind == .pitchChange, let midi = e.midi,
               notes.contains(where: { e.time >= $0.time && e.time <= $0.time + $0.duration && Int(midi.rounded()) == $0.onsetPitch }) {
                return false
            }
            return !skipped.contains { e.time >= $0.time - window && e.time <= $0.time + max(min($0.duration, config.absorbSeconds), window) }
        }.map { events[$0] }

        return ScoreResult(notes: results, extraEvents: extras, summary: ScoreSummary(results, extras: extras.count))
    }

    /// Drops events with a non-finite time; an invalid pitch becomes "unpitched".
    private static func sanitized(_ event: PlayedEvent) -> PlayedEvent? {
        guard event.time.isFinite else { return nil }
        var e = event
        if let midi = e.midi, !(midi.isFinite && (0...140).contains(midi)) { e.midi = nil }
        return e
    }

    // MARK: - Alignment

    private struct Context {
        let events: [PlayedEvent]
        let track: PitchTrack
        let window: Double
    }

    /// Splits notes and events into independent groups separated by gaps larger than two windows, and aligns each.
    private func alignInSegments(notes: [ScoringNote], context: Context) -> [Int?] {
        var matches = [Int?](repeating: nil, count: notes.count)
        let events = context.events
        var ni = 0, ej = 0
        while ni < notes.count {
            // Grow a segment while the next note or event is within 2 windows of the segment's end.
            let segmentNotesStart = ni
            while ej < events.count && events[ej].time < notes[ni].time - context.window { ej += 1 }
            let segmentEventsStart = ej
            var end = notes[ni].time + context.window
            ni += 1
            while true {
                if ni < notes.count && notes[ni].time - context.window <= end {
                    end = max(end, notes[ni].time + context.window); ni += 1
                } else if ej < events.count && events[ej].time <= end {
                    end = max(end, events[ej].time); ej += 1
                } else { break }
            }
            let local = align(notes: Array(notes[segmentNotesStart..<ni]), eventRange: segmentEventsStart..<ej, context: context)
            for (k, m) in local.enumerated() { matches[segmentNotesStart + k] = m }
        }
        return matches
    }

    /// Order-preserving maximum-value alignment of `notes` with `events[eventRange]`.
    private func align(notes: [ScoringNote], eventRange: Range<Int>, context: Context) -> [Int?] {
        let n = notes.count, m = eventRange.count
        guard n > 0, m > 0 else { return Array(repeating: nil, count: n) }
        let width = m + 1
        var value = [Double](repeating: 0, count: (n + 1) * width)
        // 0 = skip note (missed), 1 = skip event (extra), 2 = match.
        var move = [UInt8](repeating: 0, count: (n + 1) * width)
        for j in 1...m { move[j] = 1 }

        for i in 1...n {
            let note = notes[i - 1]
            for j in 1...m {
                let skipNote = value[(i - 1) * width + j]
                let skipEvent = value[i * width + j - 1]
                var best = skipNote, choice: UInt8 = 0
                if skipEvent > best { best = skipEvent; choice = 1 }
                if let gain = matchValue(note, eventIndex: eventRange.lowerBound + j - 1, context) {
                    let candidate = value[(i - 1) * width + j - 1] + gain
                    if candidate > best { best = candidate; choice = 2 }
                }
                value[i * width + j] = best
                move[i * width + j] = choice
            }
        }

        var matches = [Int?](repeating: nil, count: n)
        var i = n, j = m
        while i > 0 && j > 0 {
            switch move[i * width + j] {
            case 2: matches[i - 1] = eventRange.lowerBound + j - 1; i -= 1; j -= 1
            case 1: j -= 1
            default: i -= 1
            }
        }
        return matches
    }

    /// Value of matching a note with an event, or nil if they cannot be matched.
    private func matchValue(_ note: ScoringNote, eventIndex j: Int, _ context: Context) -> Double? {
        let event = context.events[j]
        let offset = abs(event.time - note.time)
        guard offset <= context.window else { return nil }
        let correct = pitchMatches(note, eventIndex: j, context)
        if event.kind == .glide {
            // A glide only proves a legato note's pitch; it is never a wrong note.
            guard note.isLegato, correct else { return nil }
        }
        let timing = offset / context.window          // 0...1, smaller is better
        return correct ? 1000 - timing : 10 - timing
    }

    // MARK: - Pitch

    /// Pitch of an event; for an attack reported without pitch, the median of the pitch track just after it,
    /// stopping at the next event (so a fast next note is not mixed in).
    private func eventPitch(_ j: Int, _ context: Context) -> Double? {
        let event = context.events[j]
        if let midi = event.midi { return midi }
        var to = event.time + config.unpitchedPitchEnd
        if j + 1 < context.events.count { to = min(to, context.events[j + 1].time) }
        let values = context.track.samples(from: event.time + config.unpitchedPitchStart, to: to).map(\.midi).sorted()
        guard values.count >= config.unpitchedSamples else { return nil }
        return values[values.count / 2]
    }

    private func pitchMatches(_ note: ScoringNote, eventIndex j: Int, _ context: Context) -> Bool {
        guard let midi = eventPitch(j, context) else { return false }
        let played = Int(midi.rounded())
        guard note.isBend else {
            if played == note.onsetPitch { return true }
            // Octave error of the detector: accepted only if the pitch track confirms the exact note right after.
            guard abs(played - note.onsetPitch) == 12 else { return false }
            let start = context.events[j].time
            let end = min(note.time + note.duration, start + config.octaveCheckSeconds)
            let confirming = context.track.samples(from: start, to: end).filter { Int($0.midi.rounded()) == note.onsetPitch }
            return confirming.count >= config.legatoSamples
        }
        // Bend: the onset is anywhere between start and target, and the target must be reached during the note.
        // (A pitch-only scorer cannot tell a bend from the target fret played straight: see DECISIONS.)
        let low = min(note.onsetPitch, note.targetPitch), high = max(note.onsetPitch, note.targetPitch)
        guard (low...high).contains(played) else { return false }
        return reachesTarget(note, from: context.events[j].time, context)
    }

    private func reachesTarget(_ note: ScoringNote, from start: Double, _ context: Context) -> Bool {
        let end = max(start, note.time + note.duration + config.bendGrace)
        let viaGlide = context.events.contains {
            $0.kind == .glide && $0.time >= start && $0.time <= end && $0.midi.map { Int($0.rounded()) } == note.targetPitch
        }
        if viaGlide { return true }
        let hits = context.track.samples(from: start, to: end).filter { Int($0.midi.rounded()) == note.targetPitch }
        return hits.count >= config.bendTargetSamples
    }

    /// Start of a steady run of the legato note's pitch inside its window, entered from a different pitch,
    /// after the previous note's event or evidence (samples ringing from an earlier note never count).
    private func legatoEvidence(_ note: ScoringNote, after previous: Double, _ context: Context) -> Double? {
        let from = max(note.time - context.window, previous + 1e-9)   // strictly after: evidence is never shared
        let samples = Array(context.track.samples(from: from, to: note.time + context.window))
        var runStart: Int?
        var runLength = 0
        for (k, sample) in samples.enumerated() {
            if Int(sample.midi.rounded()) == note.onsetPitch {
                if runStart == nil {
                    // The pitch must be *entered*: the previous sample (anywhere in the track) is another semitone.
                    let before = context.track.sample(before: sample.time)
                    guard before.map({ Int($0.midi.rounded()) != note.onsetPitch }) ?? true else { continue }
                    runStart = k
                }
                runLength += 1
                if runLength >= config.legatoSamples, let start = runStart { return samples[start].time }
            } else {
                runStart = nil
                runLength = 0
            }
        }
        return nil
    }

    private func timingOutcome(_ offset: Double, window: Double) -> NoteOutcome {
        if abs(offset) <= config.perfectFraction * window { return .perfect }
        return offset < 0 ? .early : .late
    }
}

/// Sorted pitch samples with binary-search range queries.
struct PitchTrack {
    private let samples: [PitchSample]

    init(_ samples: [PitchSample]) {
        self.samples = samples.sorted { $0.time < $1.time }
    }

    private func lowerBound(_ time: Double) -> Int {
        var lo = 0, hi = samples.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if samples[mid].time < time { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    func samples(from: Double, to: Double) -> ArraySlice<PitchSample> {
        guard to >= from else { return [] }
        let a = lowerBound(from)
        var b = lowerBound(to)
        while b < samples.count && samples[b].time <= to { b += 1 }
        return samples[a..<max(a, b)]
    }

    func sample(before time: Double) -> PitchSample? {
        let i = lowerBound(time)
        return i > 0 ? samples[i - 1] : nil
    }
}

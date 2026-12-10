/// Compares expected notes with what was played and produces per-note results and a summary.
///
/// Matching is computed on the whole phrase at once with dynamic programming (order-preserving,
/// each event used at most once), because in fast passages the windows of neighbouring notes overlap.
/// Priorities: most hits, then "wrong" over "missed + extra" when an attack is in the window, then the
/// smallest timing offsets.
public struct Scorer: Sendable {
    public let config: ScoringConfig

    public init(config: ScoringConfig = ScoringConfig()) {
        self.config = config
    }

    /// - Parameters:
    ///   - judgedUntil: for live scoring, the current phrase time: notes whose window has not closed are `.pending`,
    ///     and events whose window has not closed are not yet counted as extra. Nil = final result.
    public func score(expected: [ScoringNote], played: [PlayedEvent], pitchTrack: [PitchSample] = [],
                      difficulty: Difficulty, judgedUntil: Double? = nil) -> ScoreResult {
        let window = config.window(for: difficulty)
        let notes = expected.filter { $0.isScored && $0.time.isFinite }.sorted { ($0.time, $0.id) < ($1.time, $1.id) }
        let skipped = expected.filter { !$0.isScored && $0.time.isFinite }
        let events = played.filter { $0.time.isFinite }.sorted { $0.time < $1.time }
        let track = pitchTrack.filter { $0.time.isFinite && $0.midi.isFinite }.sorted { $0.time < $1.time }

        let matches = align(notes: notes, events: events, track: track, window: window)

        var results: [NoteResult] = []
        var used = Set<Int>()
        for (i, note) in notes.enumerated() {
            var result = NoteResult(noteID: note.id, outcome: .missed, offsetMs: nil, playedMidi: nil, barIndex: note.barIndex)
            if let j = matches[i] {
                used.insert(j)
                let event = events[j]
                let offset = event.time - note.time
                result.offsetMs = offset * 1000
                result.playedMidi = event.midi
                result.outcome = pitchMatches(note, event, track: track, events: events)
                    ? timingOutcome(offset, window: window) : .wrong
                if result.outcome == .wrong, let until = judgedUntil {
                    // Live: a better event may still arrive in the window, or the bend may still reach its target.
                    let stillOpen = note.time + window > until
                        || (note.isBend && note.time + note.duration + config.bendGrace > until)
                    if stillOpen { result.outcome = .pending }
                }
            } else if note.isLegato, let firstTime = legatoEvidence(note, track: track, window: window) {
                // Legato note whose pitch change was not reported as an event, but is in the pitch track.
                let offset = firstTime - note.time
                result.offsetMs = offset * 1000
                result.playedMidi = Double(note.onsetPitch)
                result.outcome = timingOutcome(offset, window: window)
            } else if let until = judgedUntil, note.time + window > until {
                result.outcome = .pending
            }
            results.append(result)
        }

        // Extra notes: unmatched attacks and pitch changes (glides never), except near notes that are shown
        // but not scored (chords, dead notes...), which are played without penalty.
        let extras = events.indices.filter { j in
            let e = events[j]
            guard !used.contains(j), e.kind != .glide else { return false }
            if let until = judgedUntil, e.time + window > until { return false }
            // A ringing chord or dead strum produces unstable pitches for as long as it sounds.
            return !skipped.contains { e.time >= $0.time - window && e.time <= $0.time + max($0.duration, window) }
        }.map { events[$0] }

        return ScoreResult(notes: results, extraEvents: extras, summary: summarize(results, extras: extras.count))
    }

    // MARK: - Alignment

    /// Order-preserving maximum-value alignment. Returns, for each note, the index of its event.
    private func align(notes: [ScoringNote], events: [PlayedEvent], track: [PitchSample], window: Double) -> [Int?] {
        let n = notes.count, m = events.count
        guard n > 0, m > 0 else { return Array(repeating: nil, count: n) }
        let width = m + 1
        var value = [Double](repeating: 0, count: (n + 1) * width)
        // 0 = skip note (missed), 1 = skip event (extra), 2 = match.
        var move = [UInt8](repeating: 0, count: (n + 1) * width)
        for j in 1...m { move[j] = 1 }

        // Events are sorted: only those within ±window of a note can match it.
        var lower = 0
        for i in 1...n {
            let note = notes[i - 1]
            while lower < m && events[lower].time < note.time - window { lower += 1 }
            for j in 1...m {
                let skipNote = value[(i - 1) * width + j]
                let skipEvent = value[i * width + j - 1]
                var best = skipNote, choice: UInt8 = 0
                if skipEvent > best { best = skipEvent; choice = 1 }
                if j - 1 >= lower, let gain = matchValue(note, events[j - 1], track: track, events: events, window: window) {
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
            case 2: matches[i - 1] = j - 1; i -= 1; j -= 1
            case 1: j -= 1
            default: i -= 1
            }
        }
        return matches
    }

    /// Value of matching a note with an event, or nil if they cannot be matched.
    private func matchValue(_ note: ScoringNote, _ event: PlayedEvent, track: [PitchSample], events: [PlayedEvent], window: Double) -> Double? {
        let offset = abs(event.time - note.time)
        guard offset <= window else { return nil }
        let correct = pitchMatches(note, event, track: track, events: events)
        if event.kind == .glide {
            // A glide only proves a legato note's pitch; it is never a wrong note.
            guard note.isLegato, correct else { return nil }
        }
        let timing = offset / window          // 0...1, smaller is better
        return correct ? 1000 - timing : 10 - timing
    }

    // MARK: - Pitch

    /// Pitch of an event; for an attack reported without pitch, the median of the pitch track just after it.
    private func eventPitch(_ event: PlayedEvent, track: [PitchSample]) -> Double? {
        if let midi = event.midi { return midi }
        let from = event.time + config.unpitchedPitchStart, to = event.time + config.unpitchedPitchEnd
        let values = track.filter { $0.time >= from && $0.time <= to }.map(\.midi).sorted()
        guard values.count >= max(config.legatoSamples, 1) else { return nil }
        return values[values.count / 2]
    }

    private func pitchMatches(_ note: ScoringNote, _ event: PlayedEvent, track: [PitchSample], events: [PlayedEvent]) -> Bool {
        guard let midi = eventPitch(event, track: track) else { return false }
        let played = Int(midi.rounded())
        guard note.isBend else { return played == note.onsetPitch }
        // Bend: the onset is anywhere between start and target, and the target must be reached during the note.
        let low = min(note.onsetPitch, note.targetPitch), high = max(note.onsetPitch, note.targetPitch)
        guard (low...high).contains(played) else { return false }
        return reachesTarget(note, from: event.time, track: track, events: events)
    }

    private func reachesTarget(_ note: ScoringNote, from start: Double, track: [PitchSample], events: [PlayedEvent]) -> Bool {
        let end = max(start, note.time + note.duration + config.bendGrace)
        if events.contains(where: { $0.kind == .glide && $0.time >= start && $0.time <= end && $0.midi.map { Int($0.rounded()) } == note.targetPitch }) {
            return true
        }
        let samples = track.filter { $0.time >= start && $0.time <= end && Int($0.midi.rounded()) == note.targetPitch }
        return samples.count >= max(config.bendTargetSamples, 1)
    }

    /// First time the legato note's pitch appears steadily in the pitch track inside its window.
    private func legatoEvidence(_ note: ScoringNote, track: [PitchSample], window: Double) -> Double? {
        let samples = track.filter {
            $0.time >= note.time - window && $0.time <= note.time + window && Int($0.midi.rounded()) == note.onsetPitch
        }
        guard samples.count >= max(config.legatoSamples, 1) else { return nil }
        return samples.first?.time
    }

    private func timingOutcome(_ offset: Double, window: Double) -> NoteOutcome {
        if abs(offset) <= config.safePerfectFraction * window { return .perfect }
        return offset < 0 ? .early : .late
    }

    // MARK: - Summary

    private func summarize(_ results: [NoteResult], extras: Int) -> ScoreSummary {
        var counts: [NoteOutcome: Int] = [:]
        for r in results { counts[r.outcome, default: 0] += 1 }
        let judged = results.filter { $0.outcome != .pending }
        let hits = judged.filter { $0.outcome.isHit }
        let offsets = hits.compactMap(\.offsetMs)

        var errorsByBar: [Int: Int] = [:]
        for r in judged where r.outcome == .wrong || r.outcome == .missed { errorsByBar[r.barIndex, default: 0] += 1 }
        let bars = errorsByBar.map { (barIndex: $0.key, errors: $0.value) }
            .sorted { ($0.errors, -$0.barIndex) > ($1.errors, -$1.barIndex) }

        return ScoreSummary(
            percentage: judged.isEmpty ? 0 : 100 * Double(hits.count) / Double(judged.count),
            counts: counts,
            extraNotes: extras,
            meanOffsetMs: offsets.isEmpty ? nil : offsets.reduce(0, +) / Double(offsets.count),
            meanAbsoluteOffsetMs: offsets.isEmpty ? nil : offsets.map(abs).reduce(0, +) / Double(offsets.count),
            barsWithMostErrors: bars
        )
    }
}

/// A note the player is expected to play. Scoring knows nothing about tablature or audio:
/// PracticeCore converts Timeline notes into this.
public struct ScoringNote: Sendable, Hashable, Codable {
    public var id: Int
    /// Seconds from the phrase start.
    public var time: Double
    public var duration: Double
    /// MIDI pitch heard at the onset (a pre-bend starts bent).
    public var onsetPitch: Int
    /// MIDI pitch that must be reached within the note (bends), otherwise equal to `onsetPitch`.
    public var targetPitch: Int
    /// Hammer-on, pull-off or legato slide: may be matched by a pitch change or a glide.
    public var isLegato: Bool
    /// Shown but not scored (chords, dead, ghost, harmonics, tie continuations): events near it are not extra.
    public var isScored: Bool
    /// Written bar, for the "bars with most errors" summary.
    public var barIndex: Int

    public init(id: Int, time: Double, duration: Double, onsetPitch: Int, targetPitch: Int? = nil,
                isLegato: Bool = false, isScored: Bool = true, barIndex: Int = 0) {
        self.id = id
        self.time = time
        self.duration = duration
        self.onsetPitch = onsetPitch
        self.targetPitch = targetPitch ?? onsetPitch
        self.isLegato = isLegato
        self.isScored = isScored
        self.barIndex = barIndex
    }

    var isBend: Bool { targetPitch != onsetPitch }
}

/// Something the player did, as found in the audio (already latency-compensated, phrase time base).
public struct PlayedEvent: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Hashable, Codable {
        /// Picked attack.
        case attack
        /// New note without attack (hammer-on, pull-off, fast legato slide).
        case pitchChange
        /// Continuous pitch movement (bend, slide): evidence of a pitch, never an extra note.
        case glide
    }

    public var time: Double
    /// Fractional MIDI pitch; nil for an unpitched attack.
    public var midi: Double?
    public var kind: Kind

    public init(time: Double, midi: Double?, kind: Kind = .attack) {
        self.time = time
        self.midi = midi
        self.kind = kind
    }
}

/// One pitch measurement (for bend targets and legato notes without a detected event).
public struct PitchSample: Sendable, Hashable, Codable {
    public var time: Double
    public var midi: Double

    public init(time: Double, midi: Double) {
        self.time = time
        self.midi = midi
    }
}

public enum Difficulty: String, Sendable, Hashable, Codable, CaseIterable {
    case easy, normal, hard
}

public enum NoteOutcome: String, Sendable, Hashable, Codable, CodingKeyRepresentable {
    /// Right note, in the central part of the window.
    case perfect
    /// Right note, early / late but inside the window.
    case early, late
    /// An attack in the window with a different pitch (or bend target not reached).
    case wrong
    /// Nothing in the window.
    case missed
    /// Not judged yet (live scoring: its window has not closed).
    case pending

    public var isHit: Bool { self == .perfect || self == .early || self == .late }
}

public struct NoteResult: Sendable, Hashable, Codable {
    public var noteID: Int
    public var outcome: NoteOutcome
    /// Played minus expected time, milliseconds (nil if missed/pending).
    public var offsetMs: Double?
    /// Pitch actually played (nil if missed or unpitched).
    public var playedMidi: Double?
    public var barIndex: Int

    public init(noteID: Int, outcome: NoteOutcome, offsetMs: Double? = nil, playedMidi: Double? = nil, barIndex: Int = 0) {
        self.noteID = noteID
        self.outcome = outcome
        self.offsetMs = offsetMs
        self.playedMidi = playedMidi
        self.barIndex = barIndex
    }
}

public struct BarErrors: Sendable, Hashable, Codable {
    public var barIndex: Int
    /// Wrong plus missed notes in the bar.
    public var errors: Int

    public init(barIndex: Int, errors: Int) {
        self.barIndex = barIndex
        self.errors = errors
    }
}

public struct ScoreSummary: Sendable, Hashable, Codable {
    /// Hits / judged notes, 0...100 (pending notes are not counted yet).
    public var percentage: Double
    public var counts: [NoteOutcome: Int]
    /// Events matching no expected note. Shown, but they do not lower the percentage.
    public var extraNotes: Int
    /// Mean signed offset of hits (negative = rushing), milliseconds.
    public var meanOffsetMs: Double?
    /// Mean absolute offset of hits, milliseconds.
    public var meanAbsoluteOffsetMs: Double?
    /// Written bars sorted by number of wrong or missed notes (most first), only bars with errors.
    public var barsWithMostErrors: [BarErrors]

    public init(percentage: Double, counts: [NoteOutcome: Int], extraNotes: Int, meanOffsetMs: Double?,
                meanAbsoluteOffsetMs: Double?, barsWithMostErrors: [BarErrors]) {
        self.percentage = percentage
        self.counts = counts
        self.extraNotes = extraNotes
        self.meanOffsetMs = meanOffsetMs
        self.meanAbsoluteOffsetMs = meanAbsoluteOffsetMs
        self.barsWithMostErrors = barsWithMostErrors
    }

    /// Summary of per-note results.
    public init(_ results: [NoteResult], extras: Int) {
        var counts: [NoteOutcome: Int] = [:]
        for r in results { counts[r.outcome, default: 0] += 1 }
        let judged = results.filter { $0.outcome != .pending }
        let hits = judged.filter { $0.outcome.isHit }
        let offsets = hits.compactMap(\.offsetMs)

        var errorsByBar: [Int: Int] = [:]
        for r in judged where r.outcome == .wrong || r.outcome == .missed { errorsByBar[r.barIndex, default: 0] += 1 }
        let bars = errorsByBar.map { BarErrors(barIndex: $0.key, errors: $0.value) }
            .sorted { ($0.errors, -$0.barIndex) > ($1.errors, -$1.barIndex) }

        self.init(
            percentage: judged.isEmpty ? 0 : 100 * Double(hits.count) / Double(judged.count),
            counts: counts,
            extraNotes: extras,
            meanOffsetMs: offsets.isEmpty ? nil : offsets.reduce(0, +) / Double(offsets.count),
            meanAbsoluteOffsetMs: offsets.isEmpty ? nil : offsets.map(abs).reduce(0, +) / Double(offsets.count),
            barsWithMostErrors: bars
        )
    }
}

public struct ScoreResult: Sendable, Hashable, Codable {
    /// One result per scored expected note, in time order.
    public var notes: [NoteResult]
    /// Unmatched events (extra notes), in time order.
    public var extraEvents: [PlayedEvent]
    public var summary: ScoreSummary

    public init(notes: [NoteResult], extraEvents: [PlayedEvent], summary: ScoreSummary) {
        self.notes = notes
        self.extraEvents = extraEvents
        self.summary = summary
    }

    /// Live scoring: every note already given a final outcome in `previous` keeps it, so a colour shown to the
    /// player never changes. Notes still pending take the new outcome.
    public func stabilized(previous: ScoreResult?) -> ScoreResult {
        guard let previous else { return self }
        let final = Dictionary(previous.notes.filter { $0.outcome != .pending }.map { ($0.noteID, $0) }, uniquingKeysWith: { a, _ in a })
        let merged = notes.map { final[$0.noteID] ?? $0 }
        return ScoreResult(notes: merged, extraEvents: extraEvents, summary: ScoreSummary(merged, extras: extraEvents.count))
    }
}

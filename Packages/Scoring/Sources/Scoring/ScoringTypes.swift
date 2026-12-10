/// A note the player is expected to play. Scoring knows nothing about tablature or audio:
/// PracticeCore converts Timeline notes into this.
public struct ScoringNote: Sendable, Hashable {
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
public struct PlayedEvent: Sendable, Hashable {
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
public struct PitchSample: Sendable, Hashable {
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

public enum NoteOutcome: String, Sendable, Hashable, Codable {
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

public struct NoteResult: Sendable, Hashable {
    public var noteID: Int
    public var outcome: NoteOutcome
    /// Played minus expected time, milliseconds (nil if missed/pending).
    public var offsetMs: Double?
    /// Pitch actually played (nil if missed or unpitched).
    public var playedMidi: Double?
    public var barIndex: Int
}

public struct ScoreSummary: Sendable, Hashable {
    /// Hits / scored notes, 0...100.
    public var percentage: Double
    public var counts: [NoteOutcome: Int]
    /// Events matching no expected note. Shown, but they do not lower the percentage.
    public var extraNotes: Int
    /// Mean signed offset of hits (negative = rushing), milliseconds.
    public var meanOffsetMs: Double?
    /// Mean absolute offset of hits, milliseconds.
    public var meanAbsoluteOffsetMs: Double?
    /// Written bars sorted by number of wrong or missed notes (most first), only bars with errors.
    public var barsWithMostErrors: [(barIndex: Int, errors: Int)]

    public static func == (a: ScoreSummary, b: ScoreSummary) -> Bool {
        a.percentage == b.percentage && a.counts == b.counts && a.extraNotes == b.extraNotes
            && a.meanOffsetMs == b.meanOffsetMs && a.meanAbsoluteOffsetMs == b.meanAbsoluteOffsetMs
            && a.barsWithMostErrors.map(\.barIndex) == b.barsWithMostErrors.map(\.barIndex)
            && a.barsWithMostErrors.map(\.errors) == b.barsWithMostErrors.map(\.errors)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(percentage)
        hasher.combine(extraNotes)
    }
}

public struct ScoreResult: Sendable, Hashable {
    /// One result per scored expected note, in time order.
    public var notes: [NoteResult]
    /// Unmatched events (extra notes), in time order.
    public var extraEvents: [PlayedEvent]
    public var summary: ScoreSummary
}

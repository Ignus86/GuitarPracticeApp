import TabModel

/// The phrase to practise, flattened into absolute time (seconds from the phrase start, at the chosen speed).
public struct Timeline: Sendable, Hashable {
    /// Expected notes in time order (ties already merged into their first note).
    public var notes: [ExpectedNote]
    /// Played bars in playback order (repeats and alternate endings expanded).
    public var bars: [BarTiming]
    /// Metronome clicks, one per beat of the time signature.
    public var clicks: [Click]
    /// Total length in seconds.
    public var duration: Double
    /// Speed factor applied (1 = original tempo).
    public var speed: Double

    public init(notes: [ExpectedNote], bars: [BarTiming], clicks: [Click], duration: Double, speed: Double) {
        self.notes = notes
        self.bars = bars
        self.clicks = clicks
        self.duration = duration
        self.speed = speed
    }

    /// Notes that count for the score.
    public var scoredNotes: [ExpectedNote] { notes.filter(\.isScored) }
}

/// How the note is expected to start.
public enum AttackKind: String, Sendable, Hashable, Codable {
    /// Picked: a clear onset is expected.
    case picked
    /// Hammer-on, pull-off or legato slide: weak onset, a clear pitch change counts as the new note.
    case legato
}

/// Why a note is shown but not scored in Alpha 1.
public enum SkipReason: String, Sendable, Hashable, Codable {
    case chord, deadNote, ghostNote, harmonic
}

public struct ExpectedNote: Sendable, Hashable, Identifiable {
    /// Position in `Timeline.notes`.
    public var id: Int
    /// Start time in seconds from the phrase start.
    public var time: Double
    /// Sounding length in seconds (extended by ties).
    public var duration: Double
    /// Sounding MIDI pitch of the fretted note (tuning + capo + fret).
    public var pitch: Int
    /// Pitch that must be reached within the note: the bent pitch for bends, otherwise `pitch`.
    public var targetPitch: Int
    public var string: Int
    public var fret: Int
    /// Written bar index (0-based) in the song.
    public var barIndex: Int
    /// Index into `Timeline.bars` (distinguishes the passes of a repeat).
    public var playedBarIndex: Int
    /// Offset from the bar start, in whole notes, as written.
    public var position: Fraction
    public var attack: AttackKind
    public var skipReason: SkipReason?

    public var isScored: Bool { skipReason == nil }
    public var endTime: Double { time + duration }
}

public struct BarTiming: Sendable, Hashable {
    /// Written bar index (0-based).
    public var barIndex: Int
    public var startTime: Double
    public var duration: Double
    public var timeSignature: TimeSignature
    /// Tempo at the bar start, already multiplied by the speed factor (quarter notes per minute).
    public var tempo: Double
}

public struct Click: Sendable, Hashable {
    public var time: Double
    /// First beat of a bar (accented click).
    public var isDownbeat: Bool
    /// Index into `Timeline.bars`.
    public var playedBarIndex: Int
}

public enum TimelineError: Error, Equatable, Sendable {
    case invalidTrack
    case invalidBarRange
    case invalidSpeed
    /// Repeat structure would expand without end (corrupt file).
    case repeatsTooLong
}

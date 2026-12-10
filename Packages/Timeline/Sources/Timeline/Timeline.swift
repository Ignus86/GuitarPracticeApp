import TabModel

/// The phrase to practise, flattened into absolute time (seconds from the phrase start, at the chosen speed).
public struct Timeline: Sendable, Hashable {
    /// All notes in time order, including tie continuations and notes that are not scored.
    public let notes: [ExpectedNote]
    /// Notes that count for the score (computed once).
    public let scoredNotes: [ExpectedNote]
    /// Played bars in playback order (repeats and alternate endings expanded).
    public let bars: [BarTiming]
    /// Metronome clicks, one per beat of the time signature. A count-in uses `bars[0]` (time signature and tempo).
    public let clicks: [Click]
    /// Total length in seconds.
    public let duration: Double
    /// Speed factor applied (1 = original tempo).
    public let speed: Double

    public init(notes: [ExpectedNote], bars: [BarTiming], clicks: [Click], duration: Double, speed: Double) {
        self.notes = notes
        self.scoredNotes = notes.filter(\.isScored)
        self.bars = bars
        self.clicks = clicks
        self.duration = duration
        self.speed = speed
    }

    /// Absolute time of a written position inside a played bar (for cursors, rests, beat lines).
    public func time(playedBar: Int, position: Fraction) -> Double? {
        guard bars.indices.contains(playedBar) else { return nil }
        return bars[playedBar].startTime + bars[playedBar].seconds(at: position)
    }
}

/// Tunable thresholds of this module (part of the app's single configuration file).
public struct TimelineConfig: Sendable, Hashable, Codable {
    /// Bends smaller than this (in cents) keep the fretted pitch as target: a quarter-tone bend
    /// is expression, not a different note.
    public var minBendCentsForTarget: Int

    public init(minBendCentsForTarget: Int = 75) {
        self.minBendCentsForTarget = minBendCentsForTarget
    }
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
    /// Sounding length in seconds; for a tie origin it includes all its continuations.
    public var duration: Double
    /// MIDI pitch of the fretted note (tuning + capo + fret).
    public var pitch: Int
    /// Pitch heard at the onset: differs from `pitch` only for pre-bends.
    public var onsetPitch: Int
    /// Pitch that must be reached within the note: the bent pitch for bends, otherwise `pitch`.
    public var targetPitch: Int
    public var string: Int
    public var fret: Int
    /// All techniques from the tablature (bend curve, slides, vibrato, palm mute...), for synth and UI.
    public var techniques: Techniques
    /// Written bar index (0-based) in the song.
    public var barIndex: Int
    /// Index into `Timeline.bars` (distinguishes the passes of a repeat).
    public var playedBarIndex: Int
    /// Source location in the track: voice, beat and note index inside the written bar.
    public var voice: Int
    public var beatIndex: Int
    public var noteIndex: Int
    /// Offset from the bar start, in whole notes, as written.
    public var position: Fraction
    public var attack: AttackKind
    public var skipReason: SkipReason?
    /// Continues a tied note: drawn and coloured, never attacked nor scored on its own.
    public var isTieContinuation: Bool
    /// For a tie continuation, the id of the note it continues.
    public var tiedFrom: Int?

    public var isScored: Bool { skipReason == nil && !isTieContinuation }
    public var endTime: Double { time + duration }
}

/// One tempo segment inside a bar: from `offset` (whole notes) to the next segment, at `bpm`.
public struct TempoSegment: Sendable, Hashable {
    public var offset: Fraction
    /// Written tempo (quarter notes per minute), before the speed factor.
    public var bpm: Double
}

public struct BarTiming: Sendable, Hashable {
    /// Written bar index (0-based).
    public var barIndex: Int
    public var startTime: Double
    public var duration: Double
    public var timeSignature: TimeSignature
    /// Tempo at the bar start, already multiplied by the speed factor (quarter notes per minute).
    public var tempo: Double
    /// Tempo segments inside the bar (first one at offset 0).
    public var tempoSegments: [TempoSegment]
    public var tripletFeel: TripletFeel
    public var speed: Double

    public var length: Fraction { timeSignature.barLength }

    /// Seconds from the bar start to a written position. Straight-written positions follow the
    /// triplet feel; `isTuplet` positions (inside real tuplets) are never swung.
    public func seconds(at position: Fraction, isTuplet: Bool = false) -> Double {
        let x = isTuplet ? position : Swing.warp(position, feel: tripletFeel)
        var total = 0.0
        for (i, segment) in tempoSegments.enumerated() where segment.offset < x {
            let segmentEnd = i + 1 < tempoSegments.count ? tempoSegments[i + 1].offset : x
            let end = min(x, segmentEnd)
            // One whole note = 4 quarter notes = 240 / bpm seconds.
            total += (end - segment.offset).doubleValue * 240 / (segment.bpm * speed)
        }
        return total
    }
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
    /// The chosen bars produce nothing to play.
    case emptyPhrase
}

enum Swing {
    /// Triplet feel: within each pair of eighths (or sixteenths) the first lasts 2/3 of the pair.
    /// Piecewise-linear and monotonic; pair boundaries (beats) never move.
    static func warp(_ x: Fraction, feel: TripletFeel) -> Fraction {
        let pair: Fraction
        switch feel {
        case .none: return x
        case .eighth: pair = Fraction(1, 4)
        case .sixteenth: pair = Fraction(1, 8)
        }
        let index = Int((x.doubleValue / pair.doubleValue).rounded(.down))
        let pairStart = pair * Fraction(index)
        let r = x - pairStart
        let half = pair * Fraction(1, 2)
        let warped = r <= half
            ? r * Fraction(4, 3)
            : pair * Fraction(2, 3) + (r - half) * Fraction(2, 3)
        return pairStart + warped
    }
}

extension TimelineConfig {
    /// Values from an editable file, clamped to safe ranges.
    public func validated() -> TimelineConfig {
        TimelineConfig(minBendCentsForTarget: min(max(minBendCentsForTarget, 0), 1200))
    }
}

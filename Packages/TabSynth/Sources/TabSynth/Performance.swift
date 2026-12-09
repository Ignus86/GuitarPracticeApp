import TabModel
import Timeline

/// One note as actually played (by the synth or a simulated player).
public struct PerformedNote: Sendable, Hashable {
    /// Onset time in seconds.
    public var time: Double
    /// Length in seconds before the string is damped (ignored when `letRing`).
    public var duration: Double
    /// MIDI pitch at the onset; fractional values detune (60.2 = C4 + 20 cents).
    public var pitch: Double
    /// Pitch curve in cents relative to `pitch`, over the note duration (bends).
    public var bend: Bend?
    public var vibrato: Vibrato?
    /// Glide to this pitch during the last part of the note (slides).
    public var slideTo: Double?
    /// Weak excitation (hammer-on, pull-off, legato slide).
    public var isLegato: Bool
    public var isPalmMuted: Bool
    /// Percussive muted noise instead of a pitch.
    public var isDead: Bool
    /// Keep sounding after `duration` instead of being damped (overlapping notes).
    public var letRing: Bool
    /// String number: a new note on the same string stops the previous one unless it lets ring.
    public var string: Int
    /// Peak amplitude, 0...1.
    public var velocity: Double

    public init(time: Double, duration: Double, pitch: Double, bend: Bend? = nil, vibrato: Vibrato? = nil,
                slideTo: Double? = nil, isLegato: Bool = false, isPalmMuted: Bool = false, isDead: Bool = false,
                letRing: Bool = false, string: Int = 1, velocity: Double = 0.8) {
        self.time = time
        self.duration = duration
        self.pitch = pitch
        self.bend = bend
        self.vibrato = vibrato
        self.slideTo = slideTo
        self.isLegato = isLegato
        self.isPalmMuted = isPalmMuted
        self.isDead = isDead
        self.letRing = letRing
        self.string = string
        self.velocity = velocity
    }
}

/// Controlled mistakes for tests: the synth plays the phrase "badly" in known ways.
public struct ErrorInjection: Sendable {
    public enum NoteError: Sendable, Hashable {
        /// Played early (negative) or late (positive), in milliseconds.
        case timing(ms: Double)
        /// Played this many semitones away from the written note.
        case wrongPitch(semitones: Int)
        /// Not played at all.
        case skipped
    }

    /// Mistakes by `ExpectedNote.id`.
    public var noteErrors: [Int: NoteError]
    /// Notes played that are not in the tablature.
    public var extraNotes: [PerformedNote]
    /// Whole-guitar detuning in cents (e.g. ±20).
    public var detuneCents: Double
    /// Every note keeps ringing under the next one (two notes overlapping).
    public var overlapNotes: Bool
    /// Background white noise level (linear amplitude, e.g. 0.01 ≈ -40 dBFS).
    public var noiseLevel: Double

    public init(noteErrors: [Int: NoteError] = [:], extraNotes: [PerformedNote] = [], detuneCents: Double = 0,
                overlapNotes: Bool = false, noiseLevel: Double = 0) {
        self.noteErrors = noteErrors
        self.extraNotes = extraNotes
        self.detuneCents = detuneCents
        self.overlapNotes = overlapNotes
        self.noiseLevel = noiseLevel
    }

    public static let none = ErrorInjection()
}

public enum Performance {
    /// The notes a guitarist plays for this timeline, optionally with injected mistakes.
    /// Tie continuations are part of their origin note; skipped notes (chords, dead, ghost, harmonics) are still played.
    public static func notes(for timeline: Timeline, errors: ErrorInjection = .none) -> [PerformedNote] {
        let played = timeline.notes.filter { !$0.isTieContinuation }
        var result: [PerformedNote] = []
        for (index, note) in played.enumerated() {
            let error = errors.noteErrors[note.id]
            if error == .skipped { continue }

            var performed = PerformedNote(
                time: note.time, duration: note.duration,
                pitch: Double(note.pitch) + errors.detuneCents / 100,
                bend: note.techniques.bend, vibrato: note.techniques.vibrato,
                isLegato: note.attack == .legato, isPalmMuted: note.techniques.isPalmMuted,
                isDead: note.techniques.isDeadNote,
                letRing: errors.overlapNotes || note.techniques.isLetRing,
                string: note.string,
                velocity: note.techniques.isGhost ? 0.35 : 0.8
            )
            if note.techniques.harmonic != nil { performed.pitch += 12 }

            // Slides glide towards the next note on the same string.
            let slides = note.techniques.slides
            if slides.contains(.legato) || slides.contains(.shift),
               let next = played[(index + 1)...].first(where: { $0.string == note.string }) {
                performed.slideTo = Double(next.pitch) + errors.detuneCents / 100
            }

            switch error {
            case .timing(let ms):
                performed.time = max(0, performed.time + ms / 1000)
            case .wrongPitch(let semitones):
                performed.pitch += Double(semitones)
                performed.slideTo = performed.slideTo.map { $0 + Double(semitones) }
            case .skipped, .none:
                break
            }
            result.append(performed)
        }
        result.append(contentsOf: errors.extraNotes)
        return result.sorted { $0.time < $1.time }
    }
}

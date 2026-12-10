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
    /// Extra ringing (seconds) after `duration` before damping; curves still follow `duration`.
    public var ringExtra: Double = 0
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
    public indirect enum NoteError: Sendable, Hashable {
        /// Played early (negative) or late (positive), in milliseconds.
        case timing(ms: Double)
        /// Played this many semitones away from the written note.
        case wrongPitch(semitones: Int)
        /// Not played at all.
        case skipped
        /// Several mistakes on the same note (e.g. late and wrong).
        case combined([NoteError])

        var flattened: [NoteError] {
            if case .combined(let errors) = self { return errors.flatMap(\.flattened) }
            return [self]
        }
    }

    /// Mistakes by `ExpectedNote.id`.
    public var noteErrors: [Int: NoteError]
    /// Notes played that are not in the tablature (times relative to the phrase start).
    public var extraNotes: [PerformedNote]
    /// Whole-guitar detuning in cents (e.g. ±20).
    public var detuneCents: Double
    /// Extra detuning of single strings in cents, by string number.
    public var stringDetuneCents: [Int: Double]
    /// Every note keeps ringing this long (seconds) past its written end, under the next note on another
    /// string (two notes overlapping). A note on the same string still stops it.
    public var overlapSeconds: Double
    /// Background white noise level (linear amplitude, e.g. 0.01 ≈ -40 dBFS).
    public var noiseLevel: Double

    public init(noteErrors: [Int: NoteError] = [:], extraNotes: [PerformedNote] = [], detuneCents: Double = 0,
                stringDetuneCents: [Int: Double] = [:], overlapSeconds: Double = 0, noiseLevel: Double = 0) {
        self.noteErrors = noteErrors
        self.extraNotes = extraNotes
        self.detuneCents = detuneCents
        self.stringDetuneCents = stringDetuneCents
        self.overlapSeconds = overlapSeconds
        self.noiseLevel = noiseLevel
    }

    public static let none = ErrorInjection()

    func detune(string: Int) -> Double {
        (detuneCents + (stringDetuneCents[string] ?? 0)) / 100
    }
}

public enum Performance {
    /// The notes a guitarist plays for this timeline, optionally with injected mistakes.
    /// Tie continuations are part of their origin note; skipped notes (chords, dead, ghost, harmonics) are still played.
    /// - Parameter leadIn: seconds of silence before the phrase (all times shifted), so early mistakes on the
    ///   first note are not clamped and the analysis has history.
    public static func notes(for timeline: Timeline, errors: ErrorInjection = .none, leadIn: Double = 0,
                             config: TabSynthConfig = TabSynthConfig()) -> [PerformedNote] {
        let played = timeline.notes.filter { !$0.isTieContinuation }

        // First pass: each note's own pitch and timing, mistakes included.
        var performed: [PerformedNote?] = played.map { note in
            let mistakes = errors.noteErrors[note.id]?.flattened ?? []
            if mistakes.contains(.skipped) { return nil }
            var p = PerformedNote(
                time: note.time + leadIn, duration: note.duration,
                pitch: Double(note.pitch) + errors.detune(string: note.string),
                bend: note.techniques.bend, vibrato: note.techniques.vibrato,
                isLegato: note.attack == .legato, isPalmMuted: note.techniques.isPalmMuted,
                isDead: note.techniques.isDeadNote,
                letRing: note.techniques.isLetRing,
                string: note.string,
                velocity: note.techniques.isGhost ? config.ghostVelocity : config.velocity
            )
            p.ringExtra = max(errors.overlapSeconds, 0)
            if note.techniques.harmonic != nil { p.pitch += 12 }
            for mistake in mistakes {
                switch mistake {
                case .timing(let ms): p.time = max(0, p.time + ms / 1000)
                case .wrongPitch(let semitones): p.pitch += Double(semitones)
                case .skipped, .combined: break
                }
            }
            return p
        }

        // Second pass: slides glide to the pitch actually played next on the same string.
        for (index, note) in played.enumerated() where performed[index] != nil {
            let slides = note.techniques.slides
            guard slides.contains(.legato) || slides.contains(.shift) else { continue }
            if let nextIndex = played.indices.first(where: { $0 > index && played[$0].string == note.string }),
               let next = performed[nextIndex] {
                performed[index]?.slideTo = next.pitch
            }
        }

        var result = performed.compactMap { $0 }
        result.append(contentsOf: errors.extraNotes.map { var n = $0; n.time += leadIn; return n })
        return result.sorted { $0.time < $1.time }
    }
}

extension TabSynth {
    /// Renders a timeline as a guitarist would play it, with optional mistakes, background noise from
    /// `errors.noiseLevel`, `leadIn` seconds of silence before and `tail` seconds after.
    public func render(timeline: Timeline, errors: ErrorInjection = .none, leadIn: Double = 0, tail: Double = 0.5,
                       seed: UInt64 = 1) -> [Float] {
        let notes = Performance.notes(for: timeline, errors: errors, leadIn: leadIn, config: config)
        return render(notes, duration: leadIn + timeline.duration + tail, noiseLevel: errors.noiseLevel, seed: seed)
    }
}

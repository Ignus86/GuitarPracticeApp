/// Instrument family, used to propose the first guitar track.
public enum InstrumentKind: String, Sendable, Hashable, Codable {
    case guitar, bass, drums, other
}

/// One instrument part.
public struct Track: Sendable, Hashable, Codable {
    public var name: String
    /// Open-string MIDI pitches. Index 0 = string 1 = highest-pitched string (tab convention).
    public var tuning: [Int]
    public var capo: Int
    public var instrument: InstrumentKind
    /// One entry per master bar.
    public var bars: [Bar]

    public init(name: String = "", tuning: [Int] = Track.standardTuning, capo: Int = 0, instrument: InstrumentKind = .guitar, bars: [Bar] = []) {
        self.name = name
        self.tuning = tuning
        self.capo = capo
        self.instrument = instrument
        self.bars = bars
    }

    /// E4 B3 G3 D3 A2 E2.
    public static let standardTuning = [64, 59, 55, 50, 45, 40]

    /// Valid ranges enforced by importers, so pitch arithmetic can never overflow.
    public static let pitchRange = 0...127
    public static let fretRange = 0...36
    public static let capoRange = 0...24
    public static let maxStrings = 12

    public var stringCount: Int { tuning.count }
    public var isPercussion: Bool { instrument == .drums }

    /// Sounding MIDI pitch of a fretted note, including capo. Nil if the string does not exist.
    public func midiPitch(string: Int, fret: Int) -> Int? {
        guard string >= 1, string <= tuning.count, Track.fretRange.contains(fret) else { return nil }
        return tuning[string - 1] + capo + fret
    }

    public var hasNotes: Bool {
        bars.contains { bar in bar.voices.contains { voice in voice.beats.contains { !$0.notes.isEmpty } } }
    }

    /// Best guess when the file has no instrument information.
    public static func guessInstrument(tuning: [Int]) -> InstrumentKind {
        guard let highest = tuning.max() else { return .other }
        if tuning.count <= 6, highest < 50 { return .bass }
        return .guitar
    }
}

public struct Bar: Sendable, Hashable, Codable {
    public var voices: [Voice]

    public init(voices: [Voice] = []) {
        self.voices = voices
    }
}

public struct Voice: Sendable, Hashable, Codable {
    public var beats: [Beat]

    public init(beats: [Beat] = []) {
        self.beats = beats
    }
}

/// A rhythmic event: zero notes (rest), one note, or several (chord).
public struct Beat: Sendable, Hashable, Codable {
    public var duration: Duration
    public var notes: [Note]

    public init(duration: Duration, notes: [Note] = []) {
        self.duration = duration
        self.notes = notes
    }

    public var isRest: Bool { notes.isEmpty }
    public var isChord: Bool { notes.count > 1 }
}

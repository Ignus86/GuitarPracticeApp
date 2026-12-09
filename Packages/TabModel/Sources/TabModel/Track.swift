/// One instrument part.
public struct Track: Sendable, Hashable, Codable {
    public var name: String
    /// Open-string MIDI pitches. Index 0 = string 1 = highest-pitched string (tab convention).
    public var tuning: [Int]
    public var capo: Int
    public var isPercussion: Bool
    /// One entry per master bar.
    public var bars: [Bar]

    public init(name: String = "", tuning: [Int] = Track.standardTuning, capo: Int = 0, isPercussion: Bool = false, bars: [Bar] = []) {
        self.name = name
        self.tuning = tuning
        self.capo = capo
        self.isPercussion = isPercussion
        self.bars = bars
    }

    /// E4 B3 G3 D3 A2 E2.
    public static let standardTuning = [64, 59, 55, 50, 45, 40]

    public var stringCount: Int { tuning.count }

    /// Sounding MIDI pitch of a fretted note, including capo. Nil if the string does not exist.
    public func midiPitch(string: Int, fret: Int) -> Int? {
        guard string >= 1, string <= tuning.count else { return nil }
        return tuning[string - 1] + capo + fret
    }

    public var hasNotes: Bool {
        bars.contains { bar in bar.voices.contains { voice in voice.beats.contains { !$0.notes.isEmpty } } }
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

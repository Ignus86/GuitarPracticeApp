/// Base rhythmic value of a beat, expressed as the denominator of a whole note.
public enum NoteValue: Int, Sendable, Hashable, Codable, CaseIterable {
    case whole = 1, half = 2, quarter = 4, eighth = 8, sixteenth = 16, thirtySecond = 32, sixtyFourth = 64, oneTwentyEighth = 128
}

/// Tuplet ratio: `notes` notes in the time of `inTimeOf` (e.g. triplet = 3 in the time of 2).
public struct Tuplet: Sendable, Hashable, Codable {
    public var notes: Int
    public var inTimeOf: Int

    public init(notes: Int, inTimeOf: Int) {
        precondition(notes > 0 && inTimeOf > 0, "Tuplet values must be positive")
        self.notes = notes
        self.inTimeOf = inTimeOf
    }

    public static let none = Tuplet(notes: 1, inTimeOf: 1)
    public static let triplet = Tuplet(notes: 3, inTimeOf: 2)
}

/// Written duration of a beat.
public struct Duration: Sendable, Hashable, Codable {
    public var value: NoteValue
    public var dots: Int
    public var tuplet: Tuplet

    public init(_ value: NoteValue, dots: Int = 0, tuplet: Tuplet = .none) {
        self.value = value
        self.dots = dots
        self.tuplet = tuplet
    }

    /// Length in whole notes (a quarter = 1/4), including dots and tuplet.
    public var wholeNotes: Fraction {
        var length = Fraction(1, value.rawValue)
        var dotLength = length
        for _ in 0..<max(dots, 0) {
            dotLength = dotLength * Fraction(1, 2)
            length += dotLength
        }
        return length * Fraction(tuplet.inTimeOf, tuplet.notes)
    }
}

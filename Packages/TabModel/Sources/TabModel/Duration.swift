/// Base rhythmic value of a beat, expressed as the denominator of a whole note.
public enum NoteValue: Int, Sendable, Hashable, Codable, CaseIterable {
    case whole = 1, half = 2, quarter = 4, eighth = 8, sixteenth = 16, thirtySecond = 32, sixtyFourth = 64, oneTwentyEighth = 128
}

/// Tuplet ratio: `notes` notes in the time of `inTimeOf` (e.g. triplet = 3 in the time of 2).
public struct Tuplet: Sendable, Hashable {
    public let notes: Int
    public let inTimeOf: Int

    /// Accepted range for both values; importers reject anything outside it.
    public static let validRange = 1...32

    /// Nil when either value is outside `validRange`.
    public init?(validating notes: Int, inTimeOf: Int) {
        guard Tuplet.validRange.contains(notes), Tuplet.validRange.contains(inTimeOf) else { return nil }
        self.notes = notes
        self.inTimeOf = inTimeOf
    }

    public init(notes: Int, inTimeOf: Int) {
        precondition(Tuplet.validRange.contains(notes) && Tuplet.validRange.contains(inTimeOf), "Tuplet values out of range")
        self.notes = notes
        self.inTimeOf = inTimeOf
    }

    public static let none = Tuplet(notes: 1, inTimeOf: 1)
    public static let triplet = Tuplet(notes: 3, inTimeOf: 2)
}

extension Tuplet: Codable {
    private enum CodingKeys: String, CodingKey { case notes, inTimeOf }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let value = Tuplet(validating: try c.decode(Int.self, forKey: .notes), inTimeOf: try c.decode(Int.self, forKey: .inTimeOf)) else {
            throw DecodingError.dataCorruptedError(forKey: .notes, in: c, debugDescription: "tuplet out of range")
        }
        self = value
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(notes, forKey: .notes)
        try c.encode(inTimeOf, forKey: .inTimeOf)
    }
}

/// Written duration of a beat.
public struct Duration: Sendable, Hashable, Codable {
    public static let maxDots = 3

    public var value: NoteValue
    /// Augmentation dots, clamped to 0...`maxDots`.
    public var dots: Int {
        didSet { dots = min(max(dots, 0), Duration.maxDots) }
    }
    public var tuplet: Tuplet

    public init(_ value: NoteValue, dots: Int = 0, tuplet: Tuplet = .none) {
        self.value = value
        self.dots = min(max(dots, 0), Duration.maxDots)
        self.tuplet = tuplet
    }

    private enum CodingKeys: String, CodingKey { case value, dots, tuplet }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(try c.decode(NoteValue.self, forKey: .value),
                  dots: try c.decode(Int.self, forKey: .dots),
                  tuplet: try c.decode(Tuplet.self, forKey: .tuplet))
    }

    /// Length in whole notes (a quarter = 1/4), including dots and tuplet.
    public var wholeNotes: Fraction {
        var length = Fraction(1, value.rawValue)
        var dotLength = length
        for _ in 0..<dots {
            dotLength = dotLength * Fraction(1, 2)
            length += dotLength
        }
        return length * Fraction(tuplet.inTimeOf, tuplet.notes)
    }
}

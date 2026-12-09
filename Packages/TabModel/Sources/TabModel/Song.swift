/// Module metadata.
public enum TabModelInfo {
    /// Version of the serialized data model, bumped on breaking changes (used for migrations).
    public static let schemaVersion = 1
}

/// A whole tablature file: metadata, bar structure shared by all tracks, tempo map and tracks.
public struct Song: Sendable, Hashable, Codable {
    public var title: String
    public var artist: String
    public var album: String
    /// Bar structure shared by all tracks (time signature, repeats, endings).
    public var masterBars: [MasterBar]
    /// Tempo map, sorted by position. The first entry defines the initial tempo.
    public var tempoChanges: [TempoChange]
    public var tracks: [Track]

    public init(
        title: String = "",
        artist: String = "",
        album: String = "",
        masterBars: [MasterBar] = [],
        tempoChanges: [TempoChange] = [],
        tracks: [Track] = []
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.masterBars = masterBars
        self.tempoChanges = tempoChanges
        self.tracks = tracks
    }

    /// Tempo used before any tempo change.
    public static let defaultTempo: Double = 120

    /// Tempo at the very start (bar 0, offset 0), in quarter notes per minute; `defaultTempo` if none.
    public var initialTempo: Double {
        tempoChanges.first { $0.barIndex == 0 && $0.offset == .zero }?.bpm ?? Song.defaultTempo
    }

    /// Track proposed by default: the first guitar track with notes, then any guitar,
    /// then any non-drum track with notes, then any non-drum track.
    public var defaultTrackIndex: Int? {
        tracks.firstIndex { $0.instrument == .guitar && $0.hasNotes }
            ?? tracks.firstIndex { $0.instrument == .guitar }
            ?? tracks.firstIndex { !$0.isPercussion && $0.hasNotes }
            ?? tracks.firstIndex { !$0.isPercussion }
    }
}

/// Swing / shuffle feel applied to straight-written notes.
public enum TripletFeel: String, Sendable, Hashable, Codable {
    case none
    /// Pairs of eighths played as triplet quarter + eighth.
    case eighth
    /// Pairs of sixteenths played as triplet eighth + sixteenth.
    case sixteenth
}

public struct TimeSignature: Sendable, Hashable, Codable {
    public let numerator: Int
    public let denominator: Int

    public static let validNumerators = 1...32
    public static let validDenominators: Set<Int> = [1, 2, 4, 8, 16, 32, 64]

    /// Nil when outside the valid ranges (importers use this for file data).
    public init?(validating numerator: Int, _ denominator: Int) {
        guard TimeSignature.validNumerators.contains(numerator), TimeSignature.validDenominators.contains(denominator) else { return nil }
        self.numerator = numerator
        self.denominator = denominator
    }

    public init(_ numerator: Int, _ denominator: Int) {
        precondition(TimeSignature.validNumerators.contains(numerator) && TimeSignature.validDenominators.contains(denominator),
                     "Time signature out of range")
        self.numerator = numerator
        self.denominator = denominator
    }

    private enum CodingKeys: String, CodingKey { case numerator, denominator }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let value = TimeSignature(validating: try c.decode(Int.self, forKey: .numerator), try c.decode(Int.self, forKey: .denominator)) else {
            throw DecodingError.dataCorruptedError(forKey: .numerator, in: c, debugDescription: "time signature out of range")
        }
        self = value
    }

    public static let fourFour = TimeSignature(4, 4)

    /// Bar length in whole notes (4/4 = 1, 6/8 = 3/4).
    public var barLength: Fraction { Fraction(numerator, denominator) }
}

/// Per-bar properties shared by all tracks.
public struct MasterBar: Sendable, Hashable, Codable {
    public var timeSignature: TimeSignature
    /// A repeat section starts at this bar.
    public var isRepeatStart: Bool
    /// Number of times the section is played when this bar closes a repeat (0 = no repeat end).
    public var repeatCount: Int
    /// Alternate endings this bar belongs to, 1-based (e.g. [1] = "1.", [2, 3] = "2.3."). Empty = always played.
    public var alternateEndings: [Int]
    public var marker: String?
    public var tripletFeel: TripletFeel

    public init(
        timeSignature: TimeSignature = .fourFour,
        isRepeatStart: Bool = false,
        repeatCount: Int = 0,
        alternateEndings: [Int] = [],
        marker: String? = nil,
        tripletFeel: TripletFeel = .none
    ) {
        self.timeSignature = timeSignature
        self.isRepeatStart = isRepeatStart
        self.repeatCount = repeatCount
        self.alternateEndings = alternateEndings
        self.marker = marker
        self.tripletFeel = tripletFeel
    }

    public var isRepeatEnd: Bool { repeatCount > 0 }
}

/// Tempo change at a position inside a bar.
public struct TempoChange: Sendable, Hashable, Codable {
    public var barIndex: Int
    /// Offset from the bar start, in whole notes.
    public var offset: Fraction
    /// Quarter notes per minute.
    public var bpm: Double

    public init(barIndex: Int, offset: Fraction = .zero, bpm: Double) {
        self.barIndex = barIndex
        self.offset = offset
        self.bpm = bpm
    }
}

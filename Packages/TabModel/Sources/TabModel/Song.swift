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

    /// Initial tempo in quarter notes per minute (120 if the file defines none).
    public var initialTempo: Double {
        tempoChanges.first?.bpm ?? 120
    }

    /// Index of the track proposed by default: the first non-percussion string track with notes.
    public var defaultTrackIndex: Int? {
        tracks.firstIndex { !$0.isPercussion && $0.hasNotes }
            ?? tracks.firstIndex { !$0.isPercussion }
    }
}

public struct TimeSignature: Sendable, Hashable, Codable {
    public var numerator: Int
    public var denominator: Int

    public init(_ numerator: Int, _ denominator: Int) {
        self.numerator = numerator
        self.denominator = denominator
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

    public init(
        timeSignature: TimeSignature = .fourFour,
        isRepeatStart: Bool = false,
        repeatCount: Int = 0,
        alternateEndings: [Int] = [],
        marker: String? = nil
    ) {
        self.timeSignature = timeSignature
        self.isRepeatStart = isRepeatStart
        self.repeatCount = repeatCount
        self.alternateEndings = alternateEndings
        self.marker = marker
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

import Foundation
import Scoring

/// A saved practice phrase: a range of bars of one track of a song, with the user's name for it.
public struct Phrase: Sendable, Hashable, Codable, Identifiable {
    public var id: UUID
    /// Library identifier of the song.
    public var songID: String
    public var name: String
    public var trackIndex: Int
    /// Written bars, 0-based inclusive.
    public var firstBar: Int
    public var lastBar: Int

    public init(id: UUID = UUID(), songID: String, name: String, trackIndex: Int, firstBar: Int, lastBar: Int) {
        self.id = id
        self.songID = songID
        self.name = name
        self.trackIndex = trackIndex
        self.firstBar = min(firstBar, lastBar)
        self.lastBar = max(firstBar, lastBar)
    }

    public var bars: ClosedRange<Int> { firstBar...lastBar }
}

/// How the phrase is practised (remembered so the next launch is "one tap and play").
public struct PracticeSettings: Sendable, Hashable, Codable {
    public static let speedRange = 0.4...1.2

    /// Fraction of the original tempo, 0.4...1.2.
    public var speed: Double
    public var difficulty: Difficulty
    public var loop: Bool
    public var metronome: Bool
    public var guide: Bool

    public init(speed: Double = 1, difficulty: Difficulty = .normal, loop: Bool = false, metronome: Bool = true, guide: Bool = false) {
        self.speed = speed.isFinite ? min(max(speed, Self.speedRange.lowerBound), Self.speedRange.upperBound) : 1
        self.difficulty = difficulty
        self.loop = loop
        self.metronome = metronome
        self.guide = guide
    }
}

/// One pass of a phrase, as saved in the history (enough to draw progress charts later).
public struct Attempt: Sendable, Hashable, Codable, Identifiable {
    public var id: UUID
    public var date: Date
    public var phraseID: UUID
    public var songID: String
    public var speed: Double
    /// Effective tempo at the phrase start (quarter notes per minute, after the speed factor).
    public var bpm: Double
    public var difficulty: Difficulty
    /// 1-based pass number within the take (loops).
    public var pass: Int
    public var result: ScoreResult

    public init(id: UUID = UUID(), date: Date, phraseID: UUID, songID: String, speed: Double, bpm: Double,
                difficulty: Difficulty, pass: Int, result: ScoreResult) {
        self.id = id
        self.date = date
        self.phraseID = phraseID
        self.songID = songID
        self.speed = speed
        self.bpm = bpm
        self.difficulty = difficulty
        self.pass = pass
        self.result = result
    }

    public var percentage: Double { result.summary.percentage }
}

/// Where attempts are saved. Implemented by the Persistence module; PracticeCore only depends on this protocol.
public protocol AttemptStore: AnyObject {
    func save(_ attempt: Attempt) throws
    func attempts(forPhrase phraseID: UUID) throws -> [Attempt]
}

/// In-memory store for tests and previews.
public final class InMemoryAttemptStore: AttemptStore {
    public private(set) var all: [Attempt] = []

    public init() {}

    public func save(_ attempt: Attempt) throws { all.append(attempt) }

    public func attempts(forPhrase phraseID: UUID) throws -> [Attempt] {
        all.filter { $0.phraseID == phraseID }.sorted { $0.date < $1.date }
    }
}

public enum PracticeError: Error, Equatable, Sendable {
    case invalidPhrase
    case emptyPhrase
    case invalidSampleRate
}

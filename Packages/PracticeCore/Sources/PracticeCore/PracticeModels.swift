import Foundation
import Scoring
import TabModel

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
/// A session's settings are fixed: changing speed or options starts a new session.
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
    /// When the pass started (wall clock).
    public var date: Date
    public var phraseID: UUID
    public var songID: String
    /// Phrase as it was when played (the phrase may be edited later).
    public var trackIndex: Int
    public var firstBar: Int
    public var lastBar: Int
    public var speed: Double
    /// Effective tempo at the phrase start (quarter notes per minute, after the speed factor).
    public var bpm: Double
    public var difficulty: Difficulty
    /// 1-based pass number within the take (loops).
    public var pass: Int
    /// Latency compensation used, seconds, and a fingerprint of the configuration (to compare like with like).
    public var latency: Double
    public var configHash: String
    public var result: ScoreResult

    public init(id: UUID = UUID(), date: Date, phrase: Phrase, settings: PracticeSettings, bpm: Double, pass: Int,
                latency: Double, configHash: String, result: ScoreResult) {
        self.id = id
        self.date = date
        phraseID = phrase.id
        songID = phrase.songID
        trackIndex = phrase.trackIndex
        firstBar = phrase.firstBar
        lastBar = phrase.lastBar
        speed = settings.speed
        self.bpm = bpm
        difficulty = settings.difficulty
        self.pass = pass
        self.latency = latency
        self.configHash = configHash
        self.result = result
    }

    public var percentage: Double { result.summary.percentage }
}

/// A song in the library.
public struct SongEntry: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    public var title: String
    public var artist: String
    public var importedAt: Date
    /// Original file name (shown, and used to re-import).
    public var fileName: String

    public init(id: String, title: String, artist: String, importedAt: Date, fileName: String) {
        self.id = id
        self.title = title
        self.artist = artist
        self.importedAt = importedAt
        self.fileName = fileName
    }
}

/// What the app reopens at launch: "one tap and play" on the last phrase with the same settings.
public struct LastSession: Sendable, Hashable, Codable {
    public var phraseID: UUID
    public var settings: PracticeSettings

    public init(phraseID: UUID, settings: PracticeSettings) {
        self.phraseID = phraseID
        self.settings = settings
    }
}

/// App-wide settings that survive any library change: calibration, plugin and its preset, volumes.
public struct AppSettings: Sendable, Hashable, Codable {
    /// Residual latency measured by the calibration, seconds (nil = never calibrated).
    public var latency: Double?
    /// Effect plugin in use (e.g. ToneX) and its saved state (preset).
    public var pluginID: String?
    public var pluginState: Data?
    /// Monitoring volumes, 0...1.
    public var guitarVolume: Float
    public var metronomeVolume: Float
    public var guideVolume: Float
    /// Volume of the backing track (MP3), 0...1.
    public var backingVolume: Float

    public init(latency: Double? = nil, pluginID: String? = nil, pluginState: Data? = nil,
                guitarVolume: Float = 1, metronomeVolume: Float = 0.6, guideVolume: Float = 0.6,
                backingVolume: Float = 0.8) {
        self.latency = latency
        self.pluginID = pluginID
        self.pluginState = pluginState
        self.guitarVolume = guitarVolume
        self.metronomeVolume = metronomeVolume
        self.guideVolume = guideVolume
        self.backingVolume = backingVolume
    }

    private enum CodingKeys: String, CodingKey {
        case latency, pluginID, pluginState, guitarVolume, metronomeVolume, guideVolume, backingVolume
    }

    /// Fields added later are optional, so settings saved by an older version still load.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings()
        latency = try c.decodeIfPresent(Double.self, forKey: .latency)
        pluginID = try c.decodeIfPresent(String.self, forKey: .pluginID)
        pluginState = try c.decodeIfPresent(Data.self, forKey: .pluginState)
        guitarVolume = try c.decodeIfPresent(Float.self, forKey: .guitarVolume) ?? defaults.guitarVolume
        metronomeVolume = try c.decodeIfPresent(Float.self, forKey: .metronomeVolume) ?? defaults.metronomeVolume
        guideVolume = try c.decodeIfPresent(Float.self, forKey: .guideVolume) ?? defaults.guideVolume
        backingVolume = try c.decodeIfPresent(Float.self, forKey: .backingVolume) ?? defaults.backingVolume
    }
}

/// Everything the app keeps between launches. Implemented by the Persistence module (which owns the
/// on-disk format and its schema version/migrations); PracticeCore only defines the contract.
/// Calls are async so the implementation can run on its own actor, never on the audio or analysis thread.
/// Song identifiers are created by the app on import (a UUID string is recommended).
/// Deleting a phrase also deletes its attempts; the app asks for confirmation first.
public protocol PracticeStore: AnyObject, Sendable {
    func songs() async throws -> [SongEntry]
    func song(id: String) async throws -> Song
    func saveSong(_ song: Song, entry: SongEntry) async throws
    func deleteSong(id: String) async throws
    /// The original imported file, for re-importing with a newer importer.
    func saveOriginal(_ data: Data, songID: String, fileExtension: String) async throws
    func original(songID: String) async throws -> (data: Data, fileExtension: String)?

    /// Backing track of a song: alignment and audio file. `audio` nil keeps the current file (alignment only).
    func backingTrack(songID: String) async throws -> BackingTrack?
    /// Local file of the backing audio (read it directly, e.g. with AVAudioFile).
    func backingAudioURL(songID: String) async throws -> URL?
    func saveBackingTrack(_ track: BackingTrack, audio: (data: Data, fileExtension: String)?, songID: String) async throws
    func deleteBackingTrack(songID: String) async throws

    func phrases(forSong songID: String) async throws -> [Phrase]
    func phrase(id: UUID) async throws -> Phrase?
    func savePhrase(_ phrase: Phrase) async throws
    func deletePhrase(id: UUID) async throws

    func saveAttempt(_ attempt: Attempt) async throws
    func attempts(forPhrase phraseID: UUID) async throws -> [Attempt]
    /// Every attempt of every phrase of a song (charts, CSV export).
    func attempts(forSong songID: String) async throws -> [Attempt]

    func lastSession() async throws -> LastSession?
    func saveLastSession(_ session: LastSession) async throws
    func appSettings() async throws -> AppSettings
    func saveAppSettings(_ settings: AppSettings) async throws
}

/// In-memory store for tests and previews.
public actor InMemoryPracticeStore: PracticeStore {
    private var songEntries: [String: (Song, SongEntry)] = [:]
    private var originals: [String: (Data, String)] = [:]
    private var backings: [String: (BackingTrack, URL)] = [:]
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("InMemoryPracticeStore-" + UUID().uuidString)
    private var phraseList: [UUID: Phrase] = [:]
    private var attemptList: [Attempt] = []
    private var last: LastSession?
    private var settings = AppSettings()

    public init() {}

    public enum Failure: Error { case notFound }

    public func songs() -> [SongEntry] { songEntries.values.map(\.1).sorted { $0.importedAt < $1.importedAt } }
    public func song(id: String) throws -> Song {
        guard let s = songEntries[id] else { throw Failure.notFound }
        return s.0
    }
    public func saveSong(_ song: Song, entry: SongEntry) { songEntries[entry.id] = (song, entry) }
    public func deleteSong(id: String) {
        songEntries[id] = nil
        originals[id] = nil
        deleteBackingTrack(songID: id)
        let removed = phraseList.values.filter { $0.songID == id }.map(\.id)
        phraseList = phraseList.filter { $0.value.songID != id }
        attemptList.removeAll { removed.contains($0.phraseID) }
        if let last, removed.contains(last.phraseID) { self.last = nil }
    }
    public func saveOriginal(_ data: Data, songID: String, fileExtension: String) { originals[songID] = (data, fileExtension) }
    public func original(songID: String) -> (data: Data, fileExtension: String)? { originals[songID].map { ($0.0, $0.1) } }

    public func backingTrack(songID: String) -> BackingTrack? { backings[songID]?.0 }
    public func backingAudioURL(songID: String) -> URL? { backings[songID]?.1 }
    public func saveBackingTrack(_ track: BackingTrack, audio: (data: Data, fileExtension: String)?, songID: String) throws {
        var url = backings[songID]?.1
        if let audio {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let old = url { try? FileManager.default.removeItem(at: old) }
            let file = folder.appendingPathComponent(UUID().uuidString + "." + audio.fileExtension)
            try audio.data.write(to: file)
            url = file
        }
        guard let url else { throw Failure.notFound }
        backings[songID] = (track.validated(), url)
    }
    public func deleteBackingTrack(songID: String) {
        if let url = backings[songID]?.1 { try? FileManager.default.removeItem(at: url) }
        backings[songID] = nil
    }

    public func phrases(forSong songID: String) -> [Phrase] { phraseList.values.filter { $0.songID == songID }.sorted { $0.firstBar < $1.firstBar } }
    public func phrase(id: UUID) -> Phrase? { phraseList[id] }
    public func savePhrase(_ phrase: Phrase) { phraseList[phrase.id] = phrase }
    public func deletePhrase(id: UUID) {
        phraseList[id] = nil
        attemptList.removeAll { $0.phraseID == id }
        if last?.phraseID == id { last = nil }
    }

    public func saveAttempt(_ attempt: Attempt) { attemptList.append(attempt) }
    public func attempts(forPhrase phraseID: UUID) -> [Attempt] { attemptList.filter { $0.phraseID == phraseID }.sorted { $0.date < $1.date } }
    public func attempts(forSong songID: String) -> [Attempt] { attemptList.filter { $0.songID == songID }.sorted { $0.date < $1.date } }

    public func lastSession() -> LastSession? { last }
    public func saveLastSession(_ session: LastSession) { last = session }
    public func appSettings() -> AppSettings { settings }
    public func saveAppSettings(_ settings: AppSettings) { self.settings = settings }
}

public enum PracticeError: Error, Equatable, Sendable {
    case invalidPhrase
    case emptyPhrase
    case invalidSampleRate
}

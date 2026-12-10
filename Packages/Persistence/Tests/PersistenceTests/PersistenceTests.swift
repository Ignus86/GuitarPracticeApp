import Foundation
import Testing
import PracticeCore
import Scoring
import TabModel
@testable import Persistence

private func tempRoot() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("gpa-store-\(UUID().uuidString)")
}

private func song(_ title: String = "Solo") -> Song {
    Song(title: title, artist: "Me", masterBars: [MasterBar(), MasterBar(timeSignature: TimeSignature(6, 8))],
         tempoChanges: [TempoChange(barIndex: 0, bpm: 132)],
         tracks: [Track(name: "Gtr", capo: 2, bars: [Bar(voices: [Voice(beats: [Beat(duration: Duration(.whole), notes: [Note(string: 1, fret: 5, techniques: Techniques(bend: Bend(to: 200)))])])]), Bar()])])
}

private func entry(_ id: String, title: String = "Solo") -> SongEntry {
    SongEntry(id: id, title: title, artist: "Me", importedAt: Date(timeIntervalSince1970: 100), fileName: "solo.gp")
}

private func attempt(_ phrase: Phrase, pass: Int, at date: Date) -> Attempt {
    let result = ScoreResult(notes: [NoteResult(noteID: 0, outcome: .perfect, offsetMs: 0.1, playedMidi: 69.3, barIndex: 0)],
                             extraEvents: [], summary: ScoreSummary([NoteResult(noteID: 0, outcome: .perfect, offsetMs: 0.1)], extras: 0))
    return Attempt(date: date, phrase: phrase, settings: PracticeSettings(speed: 0.7), bpm: 105.6, pass: pass,
                   latency: 0.0043, configHash: "abc", result: result)
}

private func attempt(_ phrase: Phrase, pass: Int, at seconds: Double) -> Attempt {
    attempt(phrase, pass: pass, at: Date(timeIntervalSince1970: seconds))
}

private let phraseA = Phrase(songID: "song-1", name: "Assolo, battute 17-20", trackIndex: 0, firstBar: 16, lastBar: 19)

struct StoreRoundTripTests {
    @Test func everythingSurvivesARestart() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()                                   // arbitrary sub-second date
        let first = attempt(phraseA, pass: 1, at: now)
        do {
            let store = try FilePracticeStore(root: root)
            try await store.saveSong(song(), entry: entry("song-1"))
            try await store.saveOriginal(Data([1, 2, 3]), songID: "song-1", fileExtension: "GP")
            try await store.savePhrase(phraseA)
            try await store.saveAttempt(first)
            try await store.saveAttempt(attempt(phraseA, pass: 2, at: now.addingTimeInterval(10)))
            try await store.saveLastSession(LastSession(phraseID: phraseA.id, settings: PracticeSettings(speed: 0.8, loop: true)))
            try await store.saveAppSettings(AppSettings(latency: 0.0043, pluginID: "1-2-3", pluginState: Data([9, 8]), guideVolume: 0.3))
        }
        let reopened = try FilePracticeStore(root: root)
        #expect(await reopened.warnings.isEmpty)
        #expect(await !reopened.isReadOnly)
        #expect(try await reopened.songs() == [entry("song-1")])
        #expect(try await reopened.song(id: "song-1") == song())
        #expect(try await reopened.phrases(forSong: "song-1") == [phraseA])
        let attempts = try await reopened.attempts(forPhrase: phraseA.id)
        #expect(attempts.map(\.pass) == [1, 2])
        #expect(attempts[0] == first)                      // exact dates and doubles (0.1, 105.6, 69.3)
        #expect(try await reopened.attempts(forSong: "song-1").count == 2)
        #expect(try await reopened.lastSession()?.settings.loop == true)
        #expect(try await reopened.appSettings().pluginState == Data([9, 8]))
        let original = try #require(try await reopened.original(songID: "song-1"))
        #expect(original.data == Data([1, 2, 3]) && original.fileExtension == "gp")
    }

    @Test func updatingAPhraseReplacesIt() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try FilePracticeStore(root: root)
        var phrase = Phrase(songID: "s", name: "A", trackIndex: 0, firstBar: 0, lastBar: 3)
        try await store.savePhrase(phrase)
        phrase.name = "B"
        try await store.savePhrase(phrase)
        #expect(try await store.phrases(forSong: "s").map(\.name) == ["B"])
    }

    @Test func deletingASongRemovesPhrasesAttemptsFilesAndLastSession() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try FilePracticeStore(root: root)
        try await store.saveSong(song(), entry: entry("song-1"))
        try await store.saveOriginal(Data([1]), songID: "song-1", fileExtension: "gp5")
        try await store.savePhrase(phraseA)
        try await store.saveAttempt(attempt(phraseA, pass: 1, at: 1))
        try await store.saveLastSession(LastSession(phraseID: phraseA.id, settings: PracticeSettings()))
        try await store.saveAppSettings(AppSettings(latency: 0.01))
        try await store.deleteSong(id: "song-1")
        #expect(try await store.songs().isEmpty)
        #expect(try await store.phrases(forSong: "song-1").isEmpty)
        #expect(try await store.attempts(forPhrase: phraseA.id).isEmpty)
        #expect(try await store.lastSession() == nil)
        #expect(try await store.appSettings().latency == 0.01)          // app settings survive
        #expect(try await store.original(songID: "song-1") == nil)
        await #expect(throws: StoreError.notFound("song-1")) { try await store.song(id: "song-1") }
    }

    @Test func idsNeverShareFiles() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try FilePracticeStore(root: root)
        let ids = ["a.b", "a_b", "a/b", "Song", "song", "../../etc/passwd"]
        for (i, id) in ids.enumerated() {
            try await store.saveSong(song("T\(i)"), entry: entry(id, title: "T\(i)"))
            try await store.saveOriginal(Data([UInt8(i)]), songID: id, fileExtension: "gp")
        }
        for (i, id) in ids.enumerated() {
            #expect(try await store.song(id: id).title == "T\(i)")
            #expect(try await store.original(songID: id)?.data == Data([UInt8(i)]))
        }
        try await store.deleteSong(id: "a.b")
        #expect(try await store.original(songID: "a_b") != nil)
        await #expect(throws: StoreError.invalidID) { try await store.saveSong(song(), entry: entry("")) }
        let names = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("songs").path)
        #expect(names.allSatisfy { !$0.hasPrefix(".") && !$0.contains("/") })
    }
}

struct SafetyTests {
    @Test func newerSchemaMakesTheStoreReadOnlyAndNothingIsOverwritten() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let newer = Data(#"{"schemaVersion": 99, "songs": [], "phrases": [], "future": true}"#.utf8)
        let url = root.appendingPathComponent("manifest.json")
        try newer.write(to: url)
        let store = try FilePracticeStore(root: root)
        #expect(await store.isReadOnly)
        await #expect(throws: StoreError.readOnly) { try await store.savePhrase(phraseA) }
        await #expect(throws: StoreError.readOnly) { try await store.saveLastSession(LastSession(phraseID: phraseA.id, settings: PracticeSettings())) }
        await #expect(throws: StoreError.readOnly) { try await store.saveAttempt(attempt(phraseA, pass: 1, at: 1)) }
        #expect(try Data(contentsOf: url) == newer)
    }

    @Test func tornLastLineDoesNotSwallowTheNextAttempt() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try FilePracticeStore(root: root)
        try await store.saveAttempt(attempt(phraseA, pass: 1, at: 1))
        let url = root.appendingPathComponent("attempts/\(phraseA.id.uuidString).jsonl")
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"schemaVersion":1,"attempt":{"da"#.utf8))     // crash mid-write
        try handle.close()
        try await store.saveAttempt(attempt(phraseA, pass: 2, at: 2))
        #expect(try await store.attempts(forPhrase: phraseA.id).map(\.pass) == [1, 2])
        #expect(await store.warnings.count == 1)
        _ = try await store.attempts(forPhrase: phraseA.id)
        #expect(await store.warnings.count == 1)                 // reported once
    }

    @Test func damagedManifestFallsBackToTheBackup() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            let store = try FilePracticeStore(root: root)
            try await store.savePhrase(phraseA)
            try await store.saveSong(song(), entry: entry("song-1"))     // backup now holds the phrase
        }
        try Data("{ broken".utf8).write(to: root.appendingPathComponent("manifest.json"))
        let store = try FilePracticeStore(root: root)
        #expect(try await store.phrases(forSong: "song-1") == [phraseA])
        #expect(await store.warnings.contains { $0.contains("backup") })
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(files.contains { $0.hasPrefix("manifest.corrupt-") })
    }

    @Test func libraryIsRebuiltFromSongFilesWhenEverythingElseIsLost() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            let store = try FilePracticeStore(root: root)
            try await store.saveSong(song(), entry: entry("song-1"))
        }
        try Data("{ broken".utf8).write(to: root.appendingPathComponent("manifest.json"))
        try? FileManager.default.removeItem(at: root.appendingPathComponent("manifest.json.bak"))
        let store = try FilePracticeStore(root: root)
        #expect(try await store.songs() == [entry("song-1")])
    }

    @Test func unversionedFilesAreMigrated() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("songs"), withIntermediateDirectories: true)
        let old = Phrase(songID: "old", name: "Old", trackIndex: 0, firstBar: 0, lastBar: 0)
        var manifest = try JSONSerialization.jsonObject(with: JSONEncoder().encode(["phrases": [old]])) as! [String: Any]
        manifest["songs"] = [try JSONSerialization.jsonObject(with: JSONEncoder().encode(entry("old")))]
        try JSONSerialization.data(withJSONObject: manifest).write(to: root.appendingPathComponent("manifest.json"))
        let songObject: [String: Any] = ["song": try JSONSerialization.jsonObject(with: JSONEncoder().encode(song("Old"))), "modelVersion": 1]
        try JSONSerialization.data(withJSONObject: songObject).write(to: root.appendingPathComponent("songs/\(try FilePracticeStore.key("old")).json"))

        let store = try FilePracticeStore(root: root)
        #expect(await store.warnings.isEmpty)
        #expect(try await store.phrases(forSong: "old") == [old])
        #expect(try await store.song(id: "old").title == "Old")
    }

    @Test func outdatedSongModelAsksForReimport() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try FilePracticeStore(root: root)
        let object: [String: Any] = ["schemaVersion": 1, "modelVersion": 0,
                                     "song": try JSONSerialization.jsonObject(with: JSONEncoder().encode(song()))]
        try JSONSerialization.data(withJSONObject: object).write(to: root.appendingPathComponent("songs/\(try FilePracticeStore.key("x")).json"))
        await #expect(throws: StoreError.outdatedModel("x")) { try await store.song(id: "x") }
    }

    @Test func schemaRejectsFutureVersions() {
        var future: [String: Any] = ["schemaVersion": StoreSchema.current + 1]
        #expect(throws: StoreError.newerSchema(StoreSchema.current + 1)) { try StoreSchema.migrate(&future, kind: .manifest) }
    }

    @Test func concurrentAttemptSavesAreAllKept() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try FilePracticeStore(root: root)
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<50 {
                group.addTask { try? await store.saveAttempt(attempt(phraseA, pass: i + 1, at: Double(i))) }
            }
        }
        #expect(try await store.attempts(forPhrase: phraseA.id).count == 50)
    }

    @Test func largeHistoryLoadsQuickly() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("attempts"), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        var lines = Data()
        for i in 0..<5_000 {
            struct Line: Encodable { var schemaVersion = 1; var attempt: Attempt }
            lines += try encoder.encode(Line(attempt: attempt(phraseA, pass: i, at: Double(i))))
            lines.append(0x0A)
        }
        try lines.write(to: root.appendingPathComponent("attempts/\(phraseA.id.uuidString).jsonl"))
        let store = try FilePracticeStore(root: root)
        let start = Date()
        #expect(try await store.attempts(forPhrase: phraseA.id).count == 5_000)
        #expect(Date().timeIntervalSince(start) < 10)
    }
}

struct BackingTrackStoreTests {
    @Test func backingTrackSurvivesARestartAndAlignmentUpdatesKeepTheAudio() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try FilePracticeStore(root: root)
        try await store.saveSong(song(), entry: entry("song-1"))
        #expect(try await store.backingTrack(songID: "song-1") == nil)
        let track = BackingTrack(fileName: "base.mp3", duration: 180, offset: 1.25, rate: 1.01)
        try await store.saveBackingTrack(track, audio: (Data([1, 2, 3]), "MP3"), songID: "song-1")

        var aligned = track
        aligned.offset = 1.5
        try await store.saveBackingTrack(aligned, audio: nil, songID: "song-1")

        let reopened = try FilePracticeStore(root: root)
        #expect(try await reopened.backingTrack(songID: "song-1") == aligned)
        let url = try #require(try await reopened.backingAudioURL(songID: "song-1"))
        #expect(url.pathExtension == "mp3")
        #expect(try Data(contentsOf: url) == Data([1, 2, 3]))
    }

    @Test func replacingTheAudioRemovesTheOldFile() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try FilePracticeStore(root: root)
        try await store.saveBackingTrack(BackingTrack(fileName: "a.mp3"), audio: (Data([1]), "mp3"), songID: "s")
        try await store.saveBackingTrack(BackingTrack(fileName: "b.m4a"), audio: (Data([2]), "m4a"), songID: "s")
        let files = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("backing").path)
        #expect(files.count == 2)                                  // info + one audio file
        #expect(try await store.backingAudioURL(songID: "s")?.pathExtension == "m4a")
    }

    @Test func alignmentWithoutAudioIsRejected() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try FilePracticeStore(root: root)
        await #expect(throws: StoreError.notFound("s")) {
            try await store.saveBackingTrack(BackingTrack(fileName: "a.mp3"), audio: nil, songID: "s")
        }
    }

    @Test func deletingTheSongOrTheTrackRemovesTheBackingFiles() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try FilePracticeStore(root: root)
        try await store.saveSong(song(), entry: entry("song-1"))
        try await store.saveBackingTrack(BackingTrack(fileName: "a.mp3"), audio: (Data([1]), "mp3"), songID: "song-1")
        try await store.deleteSong(id: "song-1")
        #expect(try await store.backingTrack(songID: "song-1") == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("backing").path).isEmpty)

        try await store.saveBackingTrack(BackingTrack(fileName: "a.mp3"), audio: (Data([1]), "mp3"), songID: "song-2")
        try await store.deleteBackingTrack(songID: "song-2")
        #expect(try await store.backingAudioURL(songID: "song-2") == nil)
    }

    @Test func settingsFromAnOlderVersionGetTheDefaultBackingVolume() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let old = #"{"schemaVersion":1,"value":{"latency":0.004,"guitarVolume":0.5,"metronomeVolume":0.3,"guideVolume":0.2}}"#
        try Data(old.utf8).write(to: root.appendingPathComponent("settings.json"))
        let settings = try await FilePracticeStore(root: root).appSettings()
        #expect(settings.latency == 0.004)
        #expect(settings.guitarVolume == 0.5)
        #expect(settings.backingVolume == AppSettings().backingVolume)
    }

    @Test func outOfRangeAlignmentIsClamped() {
        let track = BackingTrack(fileName: "a", offset: .nan, rate: 3)
        #expect(track.offset == 0)
        #expect(track.rate == BackingTrack.rateRange.upperBound)
    }
}

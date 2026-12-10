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

private func entry(_ id: String) -> SongEntry {
    SongEntry(id: id, title: "Solo", artist: "Me", importedAt: Date(timeIntervalSince1970: 100), fileName: "solo.gp")
}

private func attempt(_ phrase: Phrase, pass: Int, at seconds: Double) -> Attempt {
    let result = ScoreResult(notes: [NoteResult(noteID: 0, outcome: .perfect, offsetMs: 3, playedMidi: 69, barIndex: 0)],
                             extraEvents: [], summary: ScoreSummary([NoteResult(noteID: 0, outcome: .perfect)], extras: 0))
    return Attempt(date: Date(timeIntervalSince1970: seconds), phrase: phrase, settings: PracticeSettings(speed: 0.8),
                   bpm: 105.6, pass: pass, latency: 0.004, configHash: "abc", result: result)
}

struct StoreRoundTripTests {
    @Test func songsPhrasesAttemptsAndLastSessionSurviveARestart() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let phrase = Phrase(songID: "song-1", name: "Assolo, battute 17-20", trackIndex: 0, firstBar: 16, lastBar: 19)
        let first = attempt(phrase, pass: 1, at: 200.25)
        do {
            let store = try FilePracticeStore(root: root)
            try await store.saveSong(song(), entry: entry("song-1"))
            try await store.saveOriginal(Data([1, 2, 3]), songID: "song-1", fileExtension: "GP")
            try await store.savePhrase(phrase)
            try await store.saveAttempt(first)
            try await store.saveAttempt(attempt(phrase, pass: 2, at: 210))
            try await store.saveLastSession(LastSession(phraseID: phrase.id, settings: PracticeSettings(speed: 0.8, loop: true),
                                                        latency: 0.004, pluginID: "1-2-3", pluginState: Data([9, 8]), volumes: [1, 0.5, 0.3]))
        }
        let reopened = try FilePracticeStore(root: root)
        #expect(await reopened.warnings.isEmpty)
        #expect(try await reopened.songs() == [entry("song-1")])
        #expect(try await reopened.song(id: "song-1") == song())
        #expect(try await reopened.phrases(forSong: "song-1") == [phrase])
        let attempts = try await reopened.attempts(forPhrase: phrase.id)
        #expect(attempts.map(\.pass) == [1, 2])
        #expect(attempts[0] == first)
        let last = try #require(try await reopened.lastSession())
        #expect(last.settings.loop && last.pluginState == Data([9, 8]) && last.volumes == [1, 0.5, 0.3])
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("originals/song-1.gp").path))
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

    @Test func deletingASongRemovesItsPhrasesAttemptsAndFiles() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try FilePracticeStore(root: root)
        let phrase = Phrase(songID: "song-1", name: "A", trackIndex: 0, firstBar: 0, lastBar: 1)
        try await store.saveSong(song(), entry: entry("song-1"))
        try await store.saveOriginal(Data([1]), songID: "song-1", fileExtension: "gp5")
        try await store.savePhrase(phrase)
        try await store.saveAttempt(attempt(phrase, pass: 1, at: 1))
        try await store.deleteSong(id: "song-1")
        #expect(try await store.songs().isEmpty)
        #expect(try await store.phrases(forSong: "song-1").isEmpty)
        #expect(try await store.attempts(forPhrase: phrase.id).isEmpty)
        await #expect(throws: StoreError.notFound("song-1")) { try await store.song(id: "song-1") }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("originals").path).isEmpty)
    }

    @Test func deletingTheLastPhraseClearsTheLastSession() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try FilePracticeStore(root: root)
        let phrase = Phrase(songID: "s", name: "A", trackIndex: 0, firstBar: 0, lastBar: 1)
        try await store.savePhrase(phrase)
        try await store.saveLastSession(LastSession(phraseID: phrase.id, settings: PracticeSettings(), latency: 0))
        try await store.deletePhrase(id: phrase.id)
        #expect(try await store.lastSession() == nil)
    }

    @Test func unsafeIdentifiersBecomeSafeFileNames() {
        #expect(FilePracticeStore.safe("../../etc/passwd") == "______etc_passwd")
        #expect(FilePracticeStore.safe("Song à 1") == "Song_à_1")
    }
}

struct RobustnessTests {
    @Test func damagedAttemptLineIsSkipped() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try FilePracticeStore(root: root)
        let phrase = Phrase(songID: "s", name: "A", trackIndex: 0, firstBar: 0, lastBar: 1)
        try await store.saveAttempt(attempt(phrase, pass: 1, at: 1))
        let url = root.appendingPathComponent("attempts/\(phrase.id.uuidString).jsonl")
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{ this is not json\n".utf8))
        try handle.close()
        try await store.saveAttempt(attempt(phrase, pass: 2, at: 2))
        #expect(try await store.attempts(forPhrase: phrase.id).map(\.pass) == [1, 2])
        #expect(await store.warnings.count == 1)
    }

    @Test func damagedManifestIsSetAsideAndTheStoreStartsEmpty() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("{ broken".utf8).write(to: root.appendingPathComponent("manifest.json"))
        let store = try FilePracticeStore(root: root)
        #expect(try await store.songs().isEmpty)
        #expect(await store.warnings.count == 1)
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(files.contains { $0.hasPrefix("manifest.corrupt-") })
    }

    @Test func manifestFromANewerAppIsNotOverwrittenSilently() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(#"{"schemaVersion": 99, "songs": [], "phrases": []}"#.utf8).write(to: root.appendingPathComponent("manifest.json"))
        let store = try FilePracticeStore(root: root)
        #expect(await store.warnings.first?.contains("newer") == true)
    }

    @Test func unversionedFilesAreMigrated() async throws {
        // A manifest and a song file written before schema versioning (no "schemaVersion" key).
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("songs"), withIntermediateDirectories: true)
        let phrase = Phrase(songID: "old", name: "Old", trackIndex: 0, firstBar: 0, lastBar: 0)
        let encoder = JSONEncoder()
        var manifest = try JSONSerialization.jsonObject(with: encoder.encode(["phrases": [phrase]])) as! [String: Any]
        manifest["songs"] = [try JSONSerialization.jsonObject(with: encoder.encode(entry("old")))]
        try JSONSerialization.data(withJSONObject: manifest).write(to: root.appendingPathComponent("manifest.json"))
        let songObject = ["song": try JSONSerialization.jsonObject(with: encoder.encode(song("Old"))), "modelVersion": 1]
        try JSONSerialization.data(withJSONObject: songObject).write(to: root.appendingPathComponent("songs/old.json"))

        let store = try FilePracticeStore(root: root)
        #expect(await store.warnings.isEmpty)
        #expect(try await store.phrases(forSong: "old") == [phrase])
        #expect(try await store.song(id: "old").title == "Old")
    }

    @Test func schemaRejectsFutureVersionsAndMissingMigrations() {
        var future: [String: Any] = ["schemaVersion": StoreSchema.current + 1]
        #expect(throws: StoreError.newerSchema(StoreSchema.current + 1)) { try StoreSchema.migrate(&future, kind: .manifest) }
        var old: [String: Any] = [:]
        #expect(throws: Never.self) { try StoreSchema.migrate(&old, kind: .song) }
        #expect(old["schemaVersion"] as? Int == StoreSchema.current)
    }

    @Test func concurrentAttemptSavesAreAllKept() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try FilePracticeStore(root: root)
        let phrase = Phrase(songID: "s", name: "A", trackIndex: 0, firstBar: 0, lastBar: 1)
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<50 {
                group.addTask { try? await store.saveAttempt(attempt(phrase, pass: i + 1, at: Double(i))) }
            }
        }
        #expect(try await store.attempts(forPhrase: phrase.id).count == 50)
    }
}

import Foundation
import Testing
import PracticeCore
import TabImport
import TabModel
@testable import Persistence

private struct FakeImporter: TabImporter {
    var fileExtensions: Set<String> { ["fake"] }
    func canImport(_ data: Data) -> Bool { data.starts(with: Data("FAKE".utf8)) }
    func importSong(from data: Data) throws(TabImportError) -> Song {
        guard data.count > 4 else { throw .invalidContent("empty") }
        return Song(title: data.count > 5 ? "Titled" : "", artist: "Band", masterBars: [MasterBar()],
                    tracks: [Track(name: "Gtr", bars: [Bar()])])
    }
}

struct SongLibraryTests {
    private func library() throws -> (SongLibrary, FilePracticeStore, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("gpa-lib-\(UUID().uuidString)")
        let store = try FilePracticeStore(root: root)
        let library = SongLibrary(store: store, importer: TabImportService(importers: [FakeImporter()]),
                                  now: { Date(timeIntervalSince1970: 5) })
        return (library, store, root)
    }

    @Test func importSavesSongEntryAndOriginal() async throws {
        let (library, store, root) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let data = Data("FAKE12".utf8)
        let imported = try await library.importFile(data, fileName: "My Solo.fake")
        #expect(imported.entry.title == "Titled" && imported.entry.artist == "Band" && imported.entry.fileName == "My Solo.fake")
        #expect(try await store.songs() == [imported.entry])
        #expect(try await store.song(id: imported.entry.id) == imported.song)
        #expect(try await store.original(songID: imported.entry.id)?.data == data)
    }

    @Test func untitledSongTakesTheFileName() async throws {
        let (library, _, root) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(try await library.importFile(Data("FAKE1".utf8), fileName: "Riff.fake").entry.title == "Riff")
    }

    @Test func unreadableFileThrowsAndSavesNothing() async throws {
        let (library, store, root) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        await #expect(throws: TabImportError.unsupportedFormat(fileExtension: "txt")) {
            try await library.importFile(Data("hello".utf8), fileName: "notes.txt")
        }
        await #expect(throws: TabImportError.invalidContent("empty")) {
            try await library.importFile(Data("FAKE".utf8), fileName: "x.fake")
        }
        #expect(try await store.songs().isEmpty)
    }

    @Test func outdatedSongIsReimportedFromTheOriginal() async throws {
        let (library, store, root) = try library()
        defer { try? FileManager.default.removeItem(at: root) }
        let imported = try await library.importFile(Data("FAKE12".utf8), fileName: "a.fake")
        // Rewrite the song file as if saved by an older model.
        let url = root.appendingPathComponent("songs/\(try FilePracticeStore.key(imported.entry.id)).json")
        var object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        object["modelVersion"] = 0
        try JSONSerialization.data(withJSONObject: object).write(to: url)
        await #expect(throws: StoreError.outdatedModel(imported.entry.id)) { try await store.song(id: imported.entry.id) }
        #expect(try await library.song(id: imported.entry.id) == imported.song)
        #expect(try await store.song(id: imported.entry.id) == imported.song)
    }
}

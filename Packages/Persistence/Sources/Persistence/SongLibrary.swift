import Foundation
import PracticeCore
import TabImport
import TabModel

/// Import into the library: parse the file, keep the original, save song and entry. Also re-imports songs
/// saved with an older tablature model.
public struct SongLibrary: Sendable {
    public let store: any PracticeStore
    public let importer: TabImportService
    private let now: @Sendable () -> Date

    public init(store: any PracticeStore, importer: TabImportService, now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.importer = importer
        self.now = now
    }

    /// Imports a file (from Files or the Share sheet). Errors: `TabImportError` for unreadable files,
    /// store errors for saving.
    public func importFile(_ data: Data, fileName: String) async throws -> (entry: SongEntry, song: Song) {
        let ext = (fileName as NSString).pathExtension
        let song = try importer.importSong(from: data, fileExtension: ext)
        let base = (fileName as NSString).deletingPathExtension
        let entry = SongEntry(id: UUID().uuidString, title: song.title.isEmpty ? base : song.title,
                              artist: song.artist, importedAt: now(), fileName: fileName)
        // Song first: if keeping the original fails the song is still usable (no orphan original files).
        try await store.saveSong(song, entry: entry)
        try await store.saveOriginal(data, songID: entry.id, fileExtension: ext)
        return (entry, song)
    }

    /// Loads a song; one saved with an older tablature model is re-imported from its original file.
    public func song(id: String) async throws -> Song {
        do {
            return try await store.song(id: id)
        } catch StoreError.outdatedModel {
            guard let original = try await store.original(songID: id),
                  let entry = try await store.songs().first(where: { $0.id == id }) else { throw StoreError.notFound(id) }
            let song = try importer.importSong(from: original.data, fileExtension: original.fileExtension)
            try await store.saveSong(song, entry: entry)
            return song
        }
    }
}

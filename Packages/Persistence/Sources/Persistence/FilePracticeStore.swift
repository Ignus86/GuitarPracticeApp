import Foundation
import PracticeCore
import TabModel

/// `PracticeStore` on plain JSON files under one folder. Recommended folder: Application Support (backed up
/// with the iPad, not exposed in the Files app).
///
/// Layout:
/// - `manifest.json` (+ `manifest.json.bak`, the previous good copy) — songs and phrases
/// - `songs/<key>.json` — parsed song and its library entry (the library can be rebuilt from these)
/// - `originals/<key>.<ext>` — the imported files, for re-import
/// - `backing/<key>.json` + `backing/<key>.<ext>` — backing track alignment and audio
/// - `attempts/<phraseID>.jsonl` — one attempt per line, appended (a damaged line loses only that attempt)
/// - `last-session.json`, `settings.json` — small, rewritten often
///
/// `<key>` = lowercased safe prefix of the id + a 64-bit hash of the exact id: distinct ids never share a
/// file, also on case-insensitive file systems.
///
/// Safety: every file carries `schemaVersion` and is migrated on read. If the index cannot be read
/// (I/O error) or was written by a newer app, the store is **read-only**: every change throws instead of
/// overwriting data it could not understand. A damaged index falls back to the backup, then to rebuilding
/// the library from the song files; `warnings` tells the app.
public actor FilePracticeStore: PracticeStore {
    public let root: URL
    public private(set) var warnings: [String] = []
    /// True when the store refuses changes (see above).
    public private(set) var isReadOnly = false
    private var manifest: Manifest
    private let fileManager = FileManager.default
    private var reportedDamage = Set<UUID>()

    struct Manifest: Codable {
        var schemaVersion = StoreSchema.current
        var songs: [SongEntry] = []
        var phrases: [Phrase] = []
    }

    private struct SongFile: Codable {
        var schemaVersion = StoreSchema.current
        var modelVersion = TabModelInfo.schemaVersion
        var entry: SongEntry?
        var song: Song
    }

    private struct AttemptLine: Codable {
        var schemaVersion = StoreSchema.current
        var attempt: Attempt
    }

    private struct Versioned<T: Codable>: Codable {
        var schemaVersion = StoreSchema.current
        var value: T
    }

    private struct Header: Decodable {
        var schemaVersion: Int?
    }

    public init(root: URL) throws {
        self.root = root
        let fm = FileManager.default
        for dir in ["", "songs", "originals", "attempts", "backing"] {
            try fm.createDirectory(at: root.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        var warnings: [String] = []
        var readOnly = false
        manifest = Self.loadManifest(at: root, warnings: &warnings, readOnly: &readOnly)
        self.warnings = warnings
        isReadOnly = readOnly
    }

    // MARK: - Encoding

    private static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }

    /// Decodes a file, migrating it to the current schema only when its version is older.
    private static func decodeMigrated<T: Decodable>(_ type: T.Type, from data: Data, kind: StoreSchema.FileKind) throws -> T {
        let version = (try? JSONDecoder().decode(Header.self, from: data))?.schemaVersion ?? 0
        if version == StoreSchema.current { return try JSONDecoder().decode(T.self, from: data) }
        guard version < StoreSchema.current else { throw StoreError.newerSchema(version) }
        guard var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw StoreError.corrupt("not a JSON object")
        }
        try StoreSchema.migrate(&object, kind: kind)
        return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: object))
    }

    // MARK: - Manifest

    private var manifestURL: URL { root.appendingPathComponent("manifest.json") }
    private var backupURL: URL { root.appendingPathComponent("manifest.json.bak") }

    private static func loadManifest(at root: URL, warnings: inout [String], readOnly: inout Bool) -> Manifest {
        let fm = FileManager.default
        let url = root.appendingPathComponent("manifest.json")
        let backup = root.appendingPathComponent("manifest.json.bak")
        guard fm.fileExists(atPath: url.path) else {
            return fm.fileExists(atPath: backup.path) ? loadManifest(fromBackup: backup, root: root, warnings: &warnings, readOnly: &readOnly) : Manifest()
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            // Exists but unreadable (protection, I/O): never overwrite it.
            readOnly = true
            warnings.append("The library index could not be read (\(error)); changes are disabled until the app restarts.")
            return Manifest()
        }
        do {
            return try decodeMigrated(Manifest.self, from: data, kind: .manifest)
        } catch StoreError.newerSchema(let version) {
            readOnly = true
            warnings.append("The library was saved by a newer version of the app (schema \(version)); changes are disabled.")
            return Manifest()
        } catch {
            let aside = root.appendingPathComponent("manifest.corrupt-\(Int(Date().timeIntervalSince1970)).json")
            try? fm.moveItem(at: url, to: aside)
            warnings.append("The library index was damaged and has been set aside (\(aside.lastPathComponent)).")
            return loadManifest(fromBackup: backup, root: root, warnings: &warnings, readOnly: &readOnly)
        }
    }

    private static func loadManifest(fromBackup backup: URL, root: URL, warnings: inout [String], readOnly: inout Bool) -> Manifest {
        if let data = try? Data(contentsOf: backup), let m = try? decodeMigrated(Manifest.self, from: data, kind: .manifest) {
            warnings.append("The library was restored from its backup copy.")
            return m
        }
        // Last resort: rebuild the song list from the song files (phrases are lost, attempts stay on disk).
        let songsDir = root.appendingPathComponent("songs")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: songsDir.path)) ?? []
        let entries = files.compactMap { file -> SongEntry? in
            guard let data = try? Data(contentsOf: songsDir.appendingPathComponent(file)) else { return nil }
            return (try? decodeMigrated(SongFile.self, from: data, kind: .song))?.entry
        }
        if !entries.isEmpty { warnings.append("The song list was rebuilt from the song files; saved phrases could not be recovered.") }
        return Manifest(songs: entries)
    }

    /// Writes a new manifest (keeping the previous one as backup), then adopts it. Memory changes only on success.
    private func commit(_ change: (inout Manifest) throws -> Void) throws {
        try ensureWritable()
        var updated = manifest
        try change(&updated)
        if fileManager.fileExists(atPath: manifestURL.path) {
            try? fileManager.removeItem(at: backupURL)
            try? fileManager.copyItem(at: manifestURL, to: backupURL)
        }
        try Self.encoder().encode(updated).write(to: manifestURL, options: .atomic)
        manifest = updated
    }

    private func ensureWritable() throws {
        if isReadOnly { throw StoreError.readOnly }
    }

    // MARK: - Keys

    /// File name stem for an id: safe lowercased prefix + FNV-1a hash of the exact UTF-8 id.
    static func key(_ id: String) throws -> String {
        guard !id.isEmpty else { throw StoreError.invalidID }
        let prefix = String(id.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "_" }.prefix(40))
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in id.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return prefix + "-" + String(hash, radix: 16)
    }

    private func songURL(_ id: String) throws -> URL {
        root.appendingPathComponent("songs").appendingPathComponent(try Self.key(id) + ".json")
    }

    private func attemptsURL(_ phraseID: UUID) -> URL {
        root.appendingPathComponent("attempts").appendingPathComponent(phraseID.uuidString + ".jsonl")
    }

    private func originalURLs(_ id: String) throws -> [URL] {
        let dir = root.appendingPathComponent("originals")
        let stem = try Self.key(id) + "."
        return ((try? fileManager.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0.hasPrefix(stem) && !$0.dropFirst(stem.count).contains(".") }
            .map { dir.appendingPathComponent($0) }
    }

    // MARK: - Songs

    public func songs() -> [SongEntry] { manifest.songs.sorted { $0.importedAt > $1.importedAt } }

    /// The parsed song. Throws `StoreError.outdatedModel` when it was saved with an older data model: the app
    /// should re-import it from `original(songID:)`.
    public func song(id: String) throws -> Song {
        guard let data = try? Data(contentsOf: songURL(id)) else { throw StoreError.notFound(id) }
        let file = try Self.decodeMigrated(SongFile.self, from: data, kind: .song)
        guard file.modelVersion == TabModelInfo.schemaVersion else { throw StoreError.outdatedModel(id) }
        return file.song
    }

    public func saveSong(_ song: Song, entry: SongEntry) throws {
        try ensureWritable()
        let url = try songURL(entry.id)
        if let existing = try? Data(contentsOf: url),
           let version = (try? JSONDecoder().decode(Header.self, from: existing))?.schemaVersion, version > StoreSchema.current {
            throw StoreError.newerSchema(version)
        }
        try Self.encoder().encode(SongFile(entry: entry, song: song)).write(to: url, options: .atomic)
        try commit { m in
            m.songs.removeAll { $0.id == entry.id }
            m.songs.append(entry)
        }
    }

    public func saveOriginal(_ data: Data, songID: String, fileExtension: String) throws {
        try ensureWritable()
        let ext = String(fileExtension.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(8))
        for old in try originalURLs(songID) { try? fileManager.removeItem(at: old) }
        let name = try Self.key(songID) + "." + (ext.isEmpty ? "bin" : ext)
        try data.write(to: root.appendingPathComponent("originals").appendingPathComponent(name), options: .atomic)
    }

    public func original(songID: String) throws -> (data: Data, fileExtension: String)? {
        guard let url = try originalURLs(songID).first else { return nil }
        return (try Data(contentsOf: url), url.pathExtension)
    }

    // MARK: - Backing track

    private var backingDir: URL { root.appendingPathComponent("backing") }

    private func backingInfoURL(_ id: String) throws -> URL {
        backingDir.appendingPathComponent(try Self.key(id) + ".json")
    }

    /// Audio files of a song (normally one): same stem as the info file, any other extension.
    private func backingAudioURLs(_ id: String) throws -> [URL] {
        let stem = try Self.key(id) + "."
        return ((try? fileManager.contentsOfDirectory(atPath: backingDir.path)) ?? [])
            .filter { $0.hasPrefix(stem) && $0 != stem + "json" && !$0.dropFirst(stem.count).contains(".") }
            .map { backingDir.appendingPathComponent($0) }
    }

    public func backingTrack(songID: String) throws -> BackingTrack? {
        guard let data = try? Data(contentsOf: backingInfoURL(songID)),
              try backingAudioURLs(songID).first != nil else { return nil }
        return try Self.decodeMigrated(Versioned<BackingTrack>.self, from: data, kind: .manifest).value.validated()
    }

    public func backingAudioURL(songID: String) throws -> URL? {
        try backingAudioURLs(songID).first
    }

    /// Saves the alignment and, when given, replaces the audio file (written before the alignment that refers to it).
    public func saveBackingTrack(_ track: BackingTrack, audio: (data: Data, fileExtension: String)?, songID: String) throws {
        try ensureWritable()
        if let audio {
            let ext = String(audio.fileExtension.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(8))
            let safe = ext.isEmpty || ext == "json" ? "audio" : ext
            let target = backingDir.appendingPathComponent(try Self.key(songID) + "." + safe)
            for old in try backingAudioURLs(songID) where old != target { try? fileManager.removeItem(at: old) }
            try audio.data.write(to: target, options: .atomic)
        } else if try backingAudioURLs(songID).isEmpty {
            throw StoreError.notFound(songID)
        }
        try Self.encoder().encode(Versioned(value: track.validated())).write(to: backingInfoURL(songID), options: .atomic)
    }

    public func deleteBackingTrack(songID: String) throws {
        try ensureWritable()
        try? fileManager.removeItem(at: backingInfoURL(songID))
        for url in try backingAudioURLs(songID) { try? fileManager.removeItem(at: url) }
    }

    /// Removes the song, its phrases and their attempts. The index is updated first, then the files.
    public func deleteSong(id: String) throws {
        let phraseIDs = Set(manifest.phrases.filter { $0.songID == id }.map(\.id))
        try commit { m in
            m.songs.removeAll { $0.id == id }
            m.phrases.removeAll { $0.songID == id }
        }
        if let last = try? lastSession(), phraseIDs.contains(last.phraseID) { try? removeLastSession() }
        try? fileManager.removeItem(at: songURL(id))
        for url in (try? originalURLs(id)) ?? [] { try? fileManager.removeItem(at: url) }
        try? deleteBackingTrack(songID: id)
        for phrase in phraseIDs { try? fileManager.removeItem(at: attemptsURL(phrase)) }
    }

    // MARK: - Phrases

    public func phrases(forSong songID: String) -> [Phrase] {
        manifest.phrases.filter { $0.songID == songID }.sorted { ($0.firstBar, $0.name) < ($1.firstBar, $1.name) }
    }

    public func phrase(id: UUID) -> Phrase? { manifest.phrases.first { $0.id == id } }

    public func savePhrase(_ phrase: Phrase) throws {
        try commit { m in
            if let i = m.phrases.firstIndex(where: { $0.id == phrase.id }) {
                m.phrases[i] = phrase
            } else {
                m.phrases.append(phrase)
            }
        }
    }

    /// Removes the phrase and its attempts (the app confirms first).
    public func deletePhrase(id: UUID) throws {
        try commit { m in m.phrases.removeAll { $0.id == id } }
        if let last = try? lastSession(), last.phraseID == id { try? removeLastSession() }
        try? fileManager.removeItem(at: attemptsURL(id))
    }

    // MARK: - Attempts

    /// Appends one line. An existing file that cannot be opened is an error (never replaced); a last line cut
    /// short by a crash is terminated first so the new record stays readable.
    public func saveAttempt(_ attempt: Attempt) throws {
        try ensureWritable()
        var line = try Self.encoder().encode(AttemptLine(attempt: attempt))
        line.append(0x0A)
        let url = attemptsURL(attempt.phraseID)
        guard fileManager.fileExists(atPath: url.path) else {
            try line.write(to: url, options: .atomic)
            return
        }
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        if end > 0 {
            try handle.seek(toOffset: end - 1)
            if handle.readData(ofLength: 1) != Data([0x0A]) { line.insert(0x0A, at: 0) }
            try handle.seekToEnd()
        }
        try handle.write(contentsOf: line)
    }

    /// All attempts of a phrase, oldest first. Damaged lines are skipped (reported once per phrase in `warnings`).
    public func attempts(forPhrase phraseID: UUID) -> [Attempt] {
        guard let data = try? Data(contentsOf: attemptsURL(phraseID)) else { return [] }
        var result: [Attempt] = []
        var damaged = 0, newer = 0
        for line in data.split(separator: 0x0A) where !line.isEmpty {
            do {
                result.append(try Self.decodeMigrated(AttemptLine.self, from: Data(line), kind: .attempt).attempt)
            } catch StoreError.newerSchema {
                newer += 1
            } catch {
                damaged += 1
            }
        }
        if (damaged > 0 || newer > 0) && reportedDamage.insert(phraseID).inserted {
            if damaged > 0 { warnings.append("\(damaged) damaged attempt record(s) skipped for phrase \(phraseID).") }
            if newer > 0 { warnings.append("\(newer) attempt record(s) from a newer app version skipped for phrase \(phraseID).") }
        }
        return result.sorted { $0.date < $1.date }
    }

    public func attempts(forSong songID: String) -> [Attempt] {
        manifest.phrases.filter { $0.songID == songID }.flatMap { attempts(forPhrase: $0.id) }.sorted { $0.date < $1.date }
    }

    // MARK: - Last session and settings (separate small files)

    private var lastSessionURL: URL { root.appendingPathComponent("last-session.json") }
    private var settingsURL: URL { root.appendingPathComponent("settings.json") }

    public func lastSession() throws -> LastSession? {
        guard let data = try? Data(contentsOf: lastSessionURL) else { return nil }
        return try? Self.decodeMigrated(Versioned<LastSession>.self, from: data, kind: .manifest).value
    }

    public func saveLastSession(_ session: LastSession) throws {
        try ensureWritable()
        try Self.encoder().encode(Versioned(value: session)).write(to: lastSessionURL, options: .atomic)
    }

    private func removeLastSession() throws {
        try? fileManager.removeItem(at: lastSessionURL)
    }

    public func appSettings() -> AppSettings {
        guard let data = try? Data(contentsOf: settingsURL),
              let settings = try? Self.decodeMigrated(Versioned<AppSettings>.self, from: data, kind: .manifest).value
        else { return AppSettings() }
        return settings
    }

    public func saveAppSettings(_ settings: AppSettings) throws {
        try ensureWritable()
        try Self.encoder().encode(Versioned(value: settings)).write(to: settingsURL, options: .atomic)
    }
}

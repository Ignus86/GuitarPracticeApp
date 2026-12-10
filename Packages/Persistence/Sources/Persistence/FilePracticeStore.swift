import Foundation
import PracticeCore
import TabModel

/// `PracticeStore` on plain JSON files under one folder (the app passes its Documents folder, which iOS
/// includes in the iPad backup).
///
/// Layout:
/// - `manifest.json` — songs, phrases, last session (small, rewritten atomically on change)
/// - `songs/<id>.json` — parsed songs; `originals/<id>.<ext>` — the imported files, for re-import
/// - `attempts/<phraseID>.jsonl` — one attempt per line, appended (a damaged line loses only that attempt)
///
/// Every file carries `schemaVersion`; older files are migrated on read (see `StoreSchema`). A damaged
/// manifest is moved aside (`manifest.corrupt-<time>.json`) and the store starts empty instead of failing;
/// `warnings` tells the app.
public actor FilePracticeStore: PracticeStore {
    public let root: URL
    public private(set) var warnings: [String] = []
    private var manifest: Manifest
    private let fileManager = FileManager.default

    struct Manifest: Codable {
        var schemaVersion = StoreSchema.current
        var songs: [SongEntry] = []
        var phrases: [Phrase] = []
        var lastSession: LastSession?
    }

    private struct SongFile: Codable {
        var schemaVersion = StoreSchema.current
        var modelVersion = TabModelInfo.schemaVersion
        var song: Song
    }

    private struct AttemptLine: Codable {
        var schemaVersion = StoreSchema.current
        var attempt: Attempt
    }

    public init(root: URL) throws {
        self.root = root
        let fm = FileManager.default
        for dir in ["", "songs", "originals", "attempts"] {
            try fm.createDirectory(at: root.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        var warnings: [String] = []
        manifest = Self.loadManifest(at: root, warnings: &warnings)
        self.warnings = warnings
    }

    // MARK: - Files

    private var manifestURL: URL { root.appendingPathComponent("manifest.json") }

    private static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }

    private static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        return d
    }

    /// Decodes a JSON file after migrating it to the current schema.
    private static func decodeMigrated<T: Decodable>(_ type: T.Type, from data: Data, kind: StoreSchema.FileKind) throws -> T {
        guard var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw StoreError.corrupt("not a JSON object")
        }
        try StoreSchema.migrate(&object, kind: kind)
        let migrated = try JSONSerialization.data(withJSONObject: object)
        return try decoder().decode(T.self, from: migrated)
    }

    private static func loadManifest(at root: URL, warnings: inout [String]) -> Manifest {
        let url = root.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: url) else { return Manifest() }
        do {
            return try decodeMigrated(Manifest.self, from: data, kind: .manifest)
        } catch StoreError.newerSchema(let version) {
            warnings.append("The library was saved by a newer version of the app (schema \(version)); it is read-only.")
            return Manifest()
        } catch {
            let stamp = Int(Date().timeIntervalSince1970)
            let aside = root.appendingPathComponent("manifest.corrupt-\(stamp).json")
            try? FileManager.default.moveItem(at: url, to: aside)
            warnings.append("The library index was damaged and has been set aside (\(aside.lastPathComponent)).")
            return Manifest()
        }
    }

    private func saveManifest() throws {
        try Self.encoder().encode(manifest).write(to: manifestURL, options: .atomic)
    }

    private func songURL(_ id: String) -> URL { root.appendingPathComponent("songs").appendingPathComponent(Self.safe(id) + ".json") }

    private func attemptsURL(_ phraseID: UUID) -> URL {
        root.appendingPathComponent("attempts").appendingPathComponent(phraseID.uuidString + ".jsonl")
    }

    /// File-system-safe version of an identifier.
    static func safe(_ id: String) -> String {
        String(id.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" }).prefix(120).description
    }

    // MARK: - Songs

    public func songs() -> [SongEntry] { manifest.songs.sorted { $0.importedAt > $1.importedAt } }

    public func song(id: String) throws -> Song {
        guard let data = try? Data(contentsOf: songURL(id)) else { throw StoreError.notFound(id) }
        return try Self.decodeMigrated(SongFile.self, from: data, kind: .song).song
    }

    public func saveSong(_ song: Song, entry: SongEntry) throws {
        try Self.encoder().encode(SongFile(song: song)).write(to: songURL(entry.id), options: .atomic)
        manifest.songs.removeAll { $0.id == entry.id }
        manifest.songs.append(entry)
        try saveManifest()
    }

    /// Keeps the original imported file (for re-import with a newer importer).
    public func saveOriginal(_ data: Data, songID: String, fileExtension: String) throws {
        let name = Self.safe(songID) + "." + Self.safe(fileExtension.lowercased())
        try data.write(to: root.appendingPathComponent("originals").appendingPathComponent(name), options: .atomic)
    }

    public func deleteSong(id: String) throws {
        let phraseIDs = manifest.phrases.filter { $0.songID == id }.map(\.id)
        manifest.songs.removeAll { $0.id == id }
        manifest.phrases.removeAll { $0.songID == id }
        try saveManifest()
        try? fileManager.removeItem(at: songURL(id))
        let originals = root.appendingPathComponent("originals")
        for file in (try? fileManager.contentsOfDirectory(atPath: originals.path)) ?? [] where file.hasPrefix(Self.safe(id) + ".") {
            try? fileManager.removeItem(at: originals.appendingPathComponent(file))
        }
        for phrase in phraseIDs { try? fileManager.removeItem(at: attemptsURL(phrase)) }
    }

    // MARK: - Phrases

    public func phrases(forSong songID: String) -> [Phrase] {
        manifest.phrases.filter { $0.songID == songID }.sorted { ($0.firstBar, $0.name) < ($1.firstBar, $1.name) }
    }

    public func phrase(id: UUID) -> Phrase? { manifest.phrases.first { $0.id == id } }

    public func savePhrase(_ phrase: Phrase) throws {
        if let i = manifest.phrases.firstIndex(where: { $0.id == phrase.id }) {
            manifest.phrases[i] = phrase
        } else {
            manifest.phrases.append(phrase)
        }
        try saveManifest()
    }

    public func deletePhrase(id: UUID) throws {
        manifest.phrases.removeAll { $0.id == id }
        if manifest.lastSession?.phraseID == id { manifest.lastSession = nil }
        try saveManifest()
        try? fileManager.removeItem(at: attemptsURL(id))
    }

    // MARK: - Attempts

    public func saveAttempt(_ attempt: Attempt) throws {
        var line = try Self.encoder().encode(AttemptLine(attempt: attempt))
        line.append(0x0A)
        let url = attemptsURL(attempt.phraseID)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        } else {
            try line.write(to: url, options: .atomic)
        }
    }

    /// All attempts of a phrase, oldest first. Damaged lines are skipped (and reported in `warnings`).
    public func attempts(forPhrase phraseID: UUID) -> [Attempt] {
        guard let data = try? Data(contentsOf: attemptsURL(phraseID)) else { return [] }
        var result: [Attempt] = []
        var damaged = 0
        for line in data.split(separator: 0x0A) where !line.isEmpty {
            if let a = try? Self.decodeMigrated(AttemptLine.self, from: Data(line), kind: .attempt).attempt {
                result.append(a)
            } else {
                damaged += 1
            }
        }
        if damaged > 0 { warnings.append("\(damaged) damaged attempt record(s) skipped for phrase \(phraseID).") }
        return result.sorted { $0.date < $1.date }
    }

    // MARK: - Last session

    public func lastSession() -> LastSession? { manifest.lastSession }

    public func saveLastSession(_ session: LastSession) throws {
        manifest.lastSession = session
        try saveManifest()
    }
}

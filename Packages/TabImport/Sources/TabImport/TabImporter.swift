import Foundation
import TabModel

/// Converts one file format into a `Song`. Add a format by adding a conforming type;
/// nothing else in the app changes.
public protocol TabImporter: Sendable {
    /// Lowercased file extensions handled, without the dot (e.g. "gp").
    var fileExtensions: Set<String> { get }
    /// Cheap content sniffing (magic bytes), used when the extension is missing or wrong.
    func canImport(_ data: Data) -> Bool
    func importSong(from data: Data) throws(TabImportError) -> Song
}

/// Import failure. The app maps each case to a localized, user-friendly message.
public enum TabImportError: Error, Equatable, Sendable {
    /// No importer recognizes the file.
    case unsupportedFormat(fileExtension: String)
    /// Recognized format, but a version we do not read yet (e.g. GP6 .gpx).
    case unsupportedVersion(String)
    /// The container (zip) is damaged.
    case corruptArchive(String)
    /// The file structure is invalid or incomplete.
    case invalidContent(String)
    /// The file was read but contains no track.
    case noTracks
}

/// Picks the right importer for a file: by extension first, then by content.
public struct TabImportService: Sendable {
    private let importers: [any TabImporter]

    public init(importers: [any TabImporter]) {
        self.importers = importers
    }

    /// A new service with every format supported by this module (a factory, not a shared instance:
    /// the app builds it once and injects it).
    public static var standard: TabImportService {
        TabImportService(importers: [GPImporter(), GP5Importer()])
    }

    public var supportedExtensions: Set<String> {
        importers.reduce(into: Set<String>()) { $0.formUnion($1.fileExtensions) }
    }

    public func importSong(from data: Data, fileExtension: String) throws(TabImportError) -> Song {
        let ext = fileExtension.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let candidate = importers.first { $0.fileExtensions.contains(ext) && $0.canImport(data) }
            ?? importers.first { $0.canImport(data) }
        guard let importer = candidate else {
            if ext == "gpx" { throw .unsupportedVersion("Guitar Pro 6 (.gpx)") }
            throw .unsupportedFormat(fileExtension: ext)
        }
        let song = try importer.importSong(from: data)
        guard !song.tracks.isEmpty else { throw .noTracks }
        return song
    }
}

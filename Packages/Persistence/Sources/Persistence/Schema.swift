import Foundation

/// On-disk schema version and migrations. Every file written by the store carries `schemaVersion`.
/// To change the format: bump `current`, add a migration from the previous version, add a test with a
/// file in the old format.
public enum StoreSchema {
    public static let current = 1

    /// A migration rewrites the JSON object of one file from `version` to `version + 1`.
    typealias Migration = (_ kind: FileKind, _ object: inout [String: Any]) throws -> Void

    enum FileKind: String {
        case manifest, song, attempt, backing
    }

    /// Migration from `version` to `version + 1`. Version 0 = files written before versioning existed
    /// (no `schemaVersion`): only the version field is added.
    static func migration(from version: Int) -> Migration? {
        switch version {
        case 0: return { _, object in object["schemaVersion"] = 1 }
        default: return nil
        }
    }

    /// Brings a decoded JSON object to the current version. Files from a newer app are rejected.
    static func migrate(_ object: inout [String: Any], kind: FileKind) throws {
        var version = object["schemaVersion"] as? Int ?? 0
        guard version <= current else { throw StoreError.newerSchema(version) }
        while version < current {
            guard let step = migration(from: version) else { throw StoreError.missingMigration(version) }
            try step(kind, &object)
            version += 1
            object["schemaVersion"] = version
        }
    }
}

public enum StoreError: Error, Equatable, Sendable {
    case notFound(String)
    /// The file was written by a newer version of the app.
    case newerSchema(Int)
    case missingMigration(Int)
    case corrupt(String)
    /// The store is read-only (index unreadable or written by a newer app): nothing is overwritten.
    case readOnly
    case invalidID
    /// The song was saved with an older tablature data model: re-import it from the original file.
    case outdatedModel(String)
}

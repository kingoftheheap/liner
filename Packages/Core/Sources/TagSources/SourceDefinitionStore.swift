import Foundation
import MetaCore

/// Errors thrown by `SourceDefinitionStore`.
public enum SourceDefinitionStoreError: Error, Equatable {
    case readOnlyStarter(id: String)
    case invalidID(String)
}

/// Persists user-authored custom source definitions (M7c, SRC-03) as one JSON file per
/// definition — so a corrupt file only drops that one source rather than the whole set — under
/// `~/Library/Application Support/Liner/CustomSources/` by default; the directory is injectable
/// for tests. Mirrors `ActionGroupStore`'s Application Support layout.
///
/// Starter definitions (`StarterDefinitions.all`) are read-only (Ruling 5): `save` and `delete`
/// reject a starter's id rather than letting a user silently overwrite or remove a shipped
/// example. That policy lives here, not as a field on `SourceDefinition` — a persisted flag in
/// user-editable JSON could just be edited back to false.
public struct SourceDefinitionStore: Sendable {
    public let directory: URL

    public init(directory: URL = SourceDefinitionStore.defaultDirectory()) {
        self.directory = directory
    }

    public static func defaultDirectory() -> URL {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Liner/CustomSources")
    }

    public func load() -> [SourceDefinition] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        ) else { return [] }
        let decoder = JSONDecoder()
        let definitions = urls
            .filter { $0.pathExtension == "json" }
            .compactMap { url -> SourceDefinition? in
                guard let data = try? Data(contentsOf: url) else { return nil }
                guard let definition = try? decoder.decode(SourceDefinition.self, from: data)
                else {
                    // The file exists but won't decode (partial write / schema change). Move it
                    // aside so the next save doesn't overwrite recoverable data, same as
                    // `ActionGroupStore`.
                    FileSafety.moveAsideCorrupt(url)
                    return nil
                }
                return definition
            }
            // A file named after a starter id (hand-edited, stale, or imported) must not shadow
            // or duplicate the shipped starter — `save`/`delete` already refuse to produce one.
            .filter { !Self.starterIDs.contains($0.id) }
        return definitions.sorted { ($0.displayName, $0.id) < ($1.displayName, $1.id) }
    }

    public func save(_ definition: SourceDefinition) throws {
        guard !Self.starterIDs.contains(definition.id) else {
            throw SourceDefinitionStoreError.readOnlyStarter(id: definition.id)
        }
        // The UI only ever generates safe, read-only ids, so this is unreachable from the
        // app today — but `id` becomes a path component below, and a public store API
        // shouldn't write to a caller-supplied one unchecked.
        guard SourceDefinitionValidator.isSlug(definition.id) else {
            throw SourceDefinitionStoreError.invalidID(definition.id)
        }
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(definition)
        let url = fileURL(for: definition.id)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600], ofItemAtPath: url.path
        )
    }

    public func delete(id: String) throws {
        guard !Self.starterIDs.contains(id) else {
            throw SourceDefinitionStoreError.readOnlyStarter(id: id)
        }
        // Same guard as `save`: `id` becomes a path component below, and `load()` returns
        // whatever `id` field is inside a JSON file — which need not match its filename — so
        // a hand-planted file with a traversal id could otherwise unlink something outside
        // `directory` on delete.
        guard SourceDefinitionValidator.isSlug(id) else {
            throw SourceDefinitionStoreError.invalidID(id)
        }
        try FileManager.default.removeItem(at: fileURL(for: id))
    }

    private func fileURL(for id: String) -> URL {
        directory.appendingPathComponent("\(id).json")
    }

    private static var starterIDs: Set<String> {
        Set(StarterDefinitions.all.map(\.id))
    }
}

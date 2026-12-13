import Foundation

/// Persists action groups as JSON so they survive relaunches (AG-04). The default
/// location is `~/Library/Application Support/Liner/ActionGroups.json`; the file URL is
/// injectable for tests. A missing or unreadable file loads as an empty list.
public struct ActionGroupStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL = ActionGroupStore.defaultFile()) {
        self.fileURL = fileURL
    }

    public static func defaultFile() -> URL {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Liner/ActionGroups.json")
    }

    public func load() -> [ActionGroup] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        guard let groups = try? JSONDecoder().decode([ActionGroup].self, from: data) else {
            // The file exists but won't decode (partial write / schema change). Move it
            // aside so the next save doesn't overwrite recoverable data (#0).
            FileSafety.moveAsideCorrupt(fileURL)
            return []
        }
        return groups
    }

    public func save(_ groups: [ActionGroup]) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Self.exportData(groups).write(to: fileURL, options: .atomic)
    }

    /// Encodes saved edits for the store file and for sharing (AG-05): the same JSON.
    public static func exportData(_ groups: [ActionGroup]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(groups)
    }

    /// Decodes a shared file (AG-05): a list of saved edits, or one. Every group and action
    /// gets a fresh id, so an import never replaces an existing saved edit. Throws when
    /// the data isn't saved edits or holds none.
    public static func importGroups(from data: Data) throws -> [ActionGroup] {
        let decoder = JSONDecoder()
        let groups = try (try? decoder.decode([ActionGroup].self, from: data))
            ?? [decoder.decode(ActionGroup.self, from: data)]
        guard !groups.isEmpty else { throw ImportError.empty }
        return groups.map { ActionGroup(name: $0.name, actions: $0.actions.map(\.action)) }
    }

    public enum ImportError: Error {
        case empty
    }
}

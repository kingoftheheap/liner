import Foundation
import Testing
@testable import MetaCore

// #45: a rename moves the file's backups to its new name, so Restore still lists the
// backups made before the rename, including when the file moves into a new folder, and
// a batch that swaps two names keeps each file's backups apart.

private struct Work {
    let dir: URL
    let store: BackupStore

    init() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rename-backups-\(UUID().uuidString)")
        dir = root.appendingPathComponent("music")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        store = BackupStore(root: root.appendingPathComponent("backups"))
    }

    func file(_ name: String, _ text: String) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    func rename(_ files: [(URL, String)], pattern: String) -> RenameExecutor.BatchResult {
        let tracks = files
            .map { LoadedTrack(url: $0.0, tags: TrackTags(fields: ["TITLE": [$0.1]])) }
        return RenameExecutor.execute(RenamePlanner.plan(tracks, pattern: RenamePattern(pattern)),
                                      backup: store)
    }

    func contents(_ urls: [URL]) -> [String] {
        urls.map { (try? String(contentsOf: $0, encoding: .utf8)) ?? "?" }
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: dir.deletingLastPathComponent())
    }
}

@Test func renameMovesTheFilesBackupsToItsNewName() throws {
    let work = try Work(); defer { work.cleanUp() }
    let old = try work.file("old.mp3", "v1")
    try work.store.backup(old) // an earlier tag-edit backup
    try Data("v2".utf8).write(to: old)

    let result = work.rename([(old, "New")], pattern: "%title%")
    #expect(result.failures.isEmpty)
    let renamed = work.dir.appendingPathComponent("New.mp3")
    #expect(work.contents(work.store.backups(for: renamed)).sorted() == ["v1", "v2"])
    #expect(work.store.backups(for: old).isEmpty)
}

@Test func renameIntoAFolderMovesTheBackupsThere() throws {
    let work = try Work(); defer { work.cleanUp() }
    let old = try work.file("old.mp3", "v1")
    try work.store.backup(old)

    _ = work.rename([(old, "New")], pattern: "Album/%title%")
    let renamed = work.dir.appendingPathComponent("Album/New.mp3")
    #expect(FileManager.default.fileExists(atPath: renamed.path))
    #expect(work.store.backups(for: renamed).count == 2)
}

@Test func swappingTwoNamesKeepsEachFilesBackups() throws {
    let work = try Work(); defer { work.cleanUp() }
    let a = try work.file("a.mp3", "A")
    let b = try work.file("b.mp3", "B")
    try work.store.backup(a)
    try work.store.backup(b)

    let result = work.rename([(a, "b"), (b, "a")], pattern: "%title%")
    #expect(result.failures.isEmpty)
    // b.mp3 now holds A's audio, and every backup listed for it is A's.
    #expect(work.contents([b]) == ["A"])
    #expect(work.contents(work.store.backups(for: b)) == ["A", "A"])
    #expect(work.contents(work.store.backups(for: a)) == ["B", "B"])
}

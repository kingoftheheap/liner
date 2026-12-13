import Foundation
import Testing
@testable import TagSources

private func makeDefinition(id: String = "my-source") throws -> SourceDefinition {
    let search = try RequestSpec(
        urlTemplate: "https://api.example.com/search?q={query}",
        headers: [:],
        resultsPath: ValuePath("results[]"),
        fields: ["id": FieldMapping(path: ValuePath("id"), transforms: [])]
    )
    let release = try RequestSpec(
        urlTemplate: "https://api.example.com/release/{id}",
        headers: [:],
        resultsPath: nil,
        fields: [:]
    )
    return try SourceDefinition(
        id: id, displayName: "My Source", search: search, release: release
    )
}

private func tempDirectory() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("sds-\(UUID().uuidString)")
}

// MARK: - load / save round-trip

@Test func loadOnMissingDirectoryReturnsEmpty() {
    let store = SourceDefinitionStore(directory: tempDirectory())
    #expect(store.load().isEmpty)
}

@Test func saveThenLoadRoundTrips() throws {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SourceDefinitionStore(directory: dir)
    let definition = try makeDefinition()

    try store.save(definition)

    // A fresh instance reads the same definition back.
    #expect(SourceDefinitionStore(directory: dir).load() == [definition])
}

@Test func saveOverwritesExistingDefinitionWithSameID() throws {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SourceDefinitionStore(directory: dir)
    try store.save(makeDefinition())

    var updated = try makeDefinition()
    updated.displayName = "Renamed"
    try store.save(updated)

    #expect(store.load() == [updated])
}

// MARK: - corrupt files

@Test func corruptFileIsSkippedNotWholeLoad() throws {
    let dir = tempDirectory()
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SourceDefinitionStore(directory: dir)
    let good = try makeDefinition(id: "good-source")
    try store.save(good)
    try "not json".write(
        to: dir.appendingPathComponent("corrupt.json"), atomically: true, encoding: .utf8
    )

    #expect(store.load() == [good])
}

/// Mirrors `ActionGroupStore`'s handling: a file that exists but won't decode is moved aside
/// (recoverable), not silently overwritten by a later save with no trace it ever existed.
@Test func corruptFileIsPreservedAlongsideTheGoodOnes() throws {
    let fm = FileManager.default
    let dir = tempDirectory()
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let store = SourceDefinitionStore(directory: dir)
    let good = try makeDefinition(id: "good-source")
    try store.save(good)
    let corruptFile = dir.appendingPathComponent("corrupt.json")
    try "not json".write(to: corruptFile, atomically: true, encoding: .utf8)

    #expect(store.load() == [good])

    #expect(!fm.fileExists(atPath: corruptFile.path))
    let siblings = try fm.contentsOfDirectory(atPath: dir.path)
    #expect(siblings.contains("corrupt.json.corrupt"))
}

// MARK: - file permissions

@Test func saveWritesFileWithOwnerOnlyPermissions() throws {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SourceDefinitionStore(directory: dir)
    let definition = try makeDefinition()

    try store.save(definition)

    let attributes = try FileManager.default.attributesOfItem(
        atPath: dir.appendingPathComponent("my-source.json").path
    )
    let permissions = attributes[.posixPermissions] as? NSNumber
    #expect(permissions?.intValue == 0o600)
}

// MARK: - delete

@Test func deleteRemovesDefinition() throws {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SourceDefinitionStore(directory: dir)
    let definition = try makeDefinition()
    try store.save(definition)
    #expect(store.load() == [definition])

    try store.delete(id: definition.id)

    #expect(store.load().isEmpty)
}

@Test func deleteMissingIDThrows() throws {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SourceDefinitionStore(directory: dir)
    #expect(throws: (any Error).self) {
        try store.delete(id: "does-not-exist")
    }
}

// MARK: - starter definitions

@Test func starterDefinitionsValidateCleanly() {
    for starter in StarterDefinitions.all {
        #expect(
            SourceDefinitionValidator.validate(starter) == [],
            "\(starter.id) failed validation: \(SourceDefinitionValidator.validate(starter))"
        )
    }
    #expect(StarterDefinitions.all.map(\.id).sorted() == ["deezer", "itunes-search"])
}

// MARK: - starters are read-only

@Test func saveOverStarterIDThrows() throws {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SourceDefinitionStore(directory: dir)
    let starterID = try #require(StarterDefinitions.all.first?.id)
    let impostor = try makeDefinition(id: starterID)

    #expect(throws: SourceDefinitionStoreError.readOnlyStarter(id: starterID)) {
        try store.save(impostor)
    }
    // Nothing was written for the rejected save.
    #expect(store.load().isEmpty)
}

// MARK: - load filters out files named after a starter id

/// `save`/`delete` refuse to produce a file named after a starter id, but nothing stops one
/// existing another way (hand-edited, stale from an old schema, or arriving via a future
/// import feature). `load()` must not let it shadow or duplicate the shipped starter.
@Test func loadFiltersOutFilesNamedAfterAStarterID() throws {
    let dir = tempDirectory()
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SourceDefinitionStore(directory: dir)
    let starterID = try #require(StarterDefinitions.all.first?.id)
    let impostor = try makeDefinition(id: starterID)
    try JSONEncoder().encode(impostor).write(
        to: dir.appendingPathComponent("\(starterID).json"), options: .atomic
    )
    let other = try makeDefinition(id: "user-source")
    try store.save(other)

    #expect(store.load() == [other])
}

// MARK: - sort order

/// Neither raw directory-enumeration order (which tracks filename, i.e. `id`) nor save order
/// matches display-name order here, by construction — so this can only pass if `load()` is
/// actually sorting by `displayName`, not by coincidentally already matching some other order
/// the filesystem or the save sequence happened to produce.
@Test func loadSortsByDisplayNameThenID() throws {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SourceDefinitionStore(directory: dir)
    var charlie = try makeDefinition(id: "id-a")
    charlie.displayName = "Charlie"
    var alpha = try makeDefinition(id: "id-d")
    alpha.displayName = "Alpha"
    var delta = try makeDefinition(id: "id-c")
    delta.displayName = "Delta"
    var bravo = try makeDefinition(id: "id-b")
    bravo.displayName = "Bravo"
    // Save order (Charlie, Alpha, Delta, Bravo) matches neither alphabetical-by-id
    // (a, b, c, d) nor the expected alphabetical-by-displayName order asserted below.
    try store.save(charlie)
    try store.save(alpha)
    try store.save(delta)
    try store.save(bravo)

    #expect(store.load().map(\.displayName) == ["Alpha", "Bravo", "Charlie", "Delta"])
}

// MARK: - id validation

/// `save` writes `id` straight into a path component (`fileURL(for:)`); the UI never
/// generates a non-slug id, but the store's own API contract shouldn't rely on that.
@Test func saveWithNonSlugIDThrows() throws {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SourceDefinitionStore(directory: dir)
    let definition = try makeDefinition(id: "../escape")

    #expect(throws: SourceDefinitionStoreError.invalidID("../escape")) {
        try store.save(definition)
    }
    #expect(store.load().isEmpty)
}

/// `delete` writes `id` into the same path component `save` does, and `load()` returns
/// whatever `id` field is inside a definition's JSON — which need not match its filename —
/// so a hand-planted file could otherwise smuggle a traversal id through to `removeItem`.
/// Plants a file *outside* `dir` at the traversal target so a regression here would delete
/// something this test can detect, not just silently no-op on a missing file.
@Test func deleteWithNonSlugIDThrowsAndDoesNotTouchDisk() throws {
    let dir = tempDirectory()
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SourceDefinitionStore(directory: dir)
    let canary = dir.deletingLastPathComponent().appendingPathComponent("canary.json")
    try "sentinel".write(to: canary, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: canary) }

    #expect(throws: SourceDefinitionStoreError.invalidID("../canary")) {
        try store.delete(id: "../canary")
    }
    #expect(FileManager.default.fileExists(atPath: canary.path))
}

@Test func deleteStarterIDThrows() throws {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SourceDefinitionStore(directory: dir)
    let starterID = try #require(StarterDefinitions.all.first?.id)

    #expect(throws: SourceDefinitionStoreError.readOnlyStarter(id: starterID)) {
        try store.delete(id: starterID)
    }
}

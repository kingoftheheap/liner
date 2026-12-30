import Foundation
import Testing
@testable import MetaCore

private func track(_ path: String, _ fields: [String: [String]]) -> LoadedTrack {
    LoadedTrack(url: URL(fileURLWithPath: path), tags: TrackTags(fields: fields))
}

@Test func renderSubstitutesTokensAndSanitizes() {
    let tags = TrackTags(fields: [
        "ARTIST": ["AC/DC"], "TITLE": ["T.N.T"], "ALBUM": ["High Voltage"],
    ])
    #expect(RenamePattern("%artist% - %title%").render(tags: tags) == "AC_DC - T.N.T")
    // literal slash in the pattern stays a folder separator; slash in a value does not
    #expect(RenamePattern("%album%/%artist%").render(tags: tags) == "High Voltage/AC_DC")
}

@Test func renderLeavesUnknownAndMissingTokensEmpty() {
    let tags = TrackTags(fields: ["TITLE": ["Solo"]])
    #expect(RenamePattern("%artist% - %title%").render(tags: tags) == " - Solo")
    #expect(RenamePattern("%bogus%x").render(tags: tags) == "x")
}

@Test func plannerBuildsDestinationsInSourceFolderWithExtension() {
    let t = track("/music/01.mp3", ["ARTIST": ["Adele"], "TITLE": ["Hello"]])
    let plan = RenamePlanner.plan([t], pattern: RenamePattern("%artist% - %title%"))
    #expect(plan.count == 1)
    #expect(plan[0].destination.path == "/music/Adele - Hello.mp3")
    #expect(plan[0].changes)
    #expect(plan[0].destinationName == "Adele - Hello.mp3")
}

@Test func plannerResolvesCollisionsWithinBatch() {
    // Two different files that render to the same name must not collide.
    let a = track("/music/a.flac", ["ARTIST": ["X"], "TITLE": ["Song"]])
    let b = track("/music/b.flac", ["ARTIST": ["X"], "TITLE": ["Song"]])
    let plan = RenamePlanner.plan([a, b], pattern: RenamePattern("%artist% - %title%"))
    let names = plan.map(\.destination.lastPathComponent)
    #expect(names == ["X - Song.flac", "X - Song (1).flac"])
}

@Test func backupCopiesOriginalIntoMirroredTree() throws {
    let fm = FileManager.default
    let work = fm.temporaryDirectory.appendingPathComponent("bk-\(UUID().uuidString)")
    let backupRoot = work.appendingPathComponent("backups")
    let musicDir = work.appendingPathComponent("music")
    try fm.createDirectory(at: musicDir, withIntermediateDirectories: true)
    let original = musicDir.appendingPathComponent("song.mp3")
    try "ORIGINAL".write(to: original, atomically: true, encoding: .utf8)
    defer { try? fm.removeItem(at: work) }

    let store = BackupStore(root: backupRoot)
    let date = Date(timeIntervalSince1970: 1_700_000_000)
    let backup = try store.backup(original, at: date)

    #expect(fm.fileExists(atPath: backup.path))
    #expect(try String(contentsOf: backup, encoding: .utf8) == "ORIGINAL")
    #expect(backup.path.hasPrefix(backupRoot.path))
    #expect(backup.lastPathComponent.hasSuffix(".bak"))

    // A second backup in the same second gets a numeric suffix instead of overwriting.
    let second = try store.backup(original, at: date)
    #expect(second.lastPathComponent == backup.lastPathComponent + ".1")
    #expect(fm.fileExists(atPath: backup.path))
}

@Test func moveAsideCorruptNeverOverwritesAnEarlierCopy() throws {
    let fm = FileManager.default
    let work = fm.temporaryDirectory.appendingPathComponent("cr-\(UUID().uuidString)")
    try fm.createDirectory(at: work, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: work) }
    let file = work.appendingPathComponent("data.json")
    for content in ["first", "second", "third"] {
        try content.write(to: file, atomically: true, encoding: .utf8)
        FileSafety.moveAsideCorrupt(file)
    }
    #expect(!fm.fileExists(atPath: file.path))
    #expect(try Set(fm.contentsOfDirectory(atPath: work.path))
        == ["data.json.corrupt", "data.json.corrupt.1", "data.json.corrupt.2"])
    let latest = work.appendingPathComponent("data.json.corrupt.2")
    #expect(try String(contentsOf: latest, encoding: .utf8) == "third")
}

// #5: writes must not follow symlinks to an unexpected location (NFR-06).
@Test func assertNotSymlinkThrowsOnlyForLinks() throws {
    let fm = FileManager.default
    let work = fm.temporaryDirectory.appendingPathComponent("sl-\(UUID().uuidString)")
    try fm.createDirectory(at: work, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: work) }
    let real = work.appendingPathComponent("real.mp3")
    try "AUDIO".write(to: real, atomically: true, encoding: .utf8)
    let link = work.appendingPathComponent("link.mp3")
    try fm.createSymbolicLink(at: link, withDestinationURL: real)

    try FileSafety.assertNotSymlink(real) // regular file: no throw
    #expect(throws: FileSafety.Violation.self) {
        try FileSafety.assertNotSymlink(link)
    }
}

@Test func backupRefusesSymlinkSource() throws {
    let fm = FileManager.default
    let work = fm.temporaryDirectory.appendingPathComponent("blk-\(UUID().uuidString)")
    let musicDir = work.appendingPathComponent("music")
    try fm.createDirectory(at: musicDir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: work) }
    let real = musicDir.appendingPathComponent("song.mp3")
    try "ORIGINAL".write(to: real, atomically: true, encoding: .utf8)
    let link = musicDir.appendingPathComponent("link.mp3")
    try fm.createSymbolicLink(at: link, withDestinationURL: real)

    let store = BackupStore(root: work.appendingPathComponent("backups"))
    #expect(throws: FileSafety.Violation.self) { try store.backup(link) }
}

@Test func executeRenameRefusesSymlinkSource() throws {
    let fm = FileManager.default
    let work = fm.temporaryDirectory.appendingPathComponent("rnl-\(UUID().uuidString)")
    let musicDir = work.appendingPathComponent("music")
    try fm.createDirectory(at: musicDir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: work) }
    let real = musicDir.appendingPathComponent("real.mp3")
    try "AUDIO".write(to: real, atomically: true, encoding: .utf8)
    let link = musicDir.appendingPathComponent("link.mp3")
    try fm.createSymbolicLink(at: link, withDestinationURL: real)

    let proposal = RenameProposal(
        source: link, destination: musicDir.appendingPathComponent("Renamed.mp3")
    )
    let result = RenameExecutor.execute([proposal], backup: nil)
    #expect(result.failures.first?.error is FileSafety.Violation)
    #expect(result.moved.isEmpty)
    #expect(fm.fileExists(atPath: real.path)) // target untouched
}

@Test func executeRenameBacksUpThenMoves() throws {
    let fm = FileManager.default
    let work = fm.temporaryDirectory.appendingPathComponent("rn-\(UUID().uuidString)")
    let musicDir = work.appendingPathComponent("music")
    try fm.createDirectory(at: musicDir, withIntermediateDirectories: true)
    let source = musicDir.appendingPathComponent("untitled.mp3")
    try "AUDIO".write(to: source, atomically: true, encoding: .utf8)
    defer { try? fm.removeItem(at: work) }

    let proposal = RenameProposal(
        source: source,
        destination: musicDir.appendingPathComponent("Renamed.mp3")
    )
    let store = BackupStore(root: work.appendingPathComponent("backups"))
    let result = RenameExecutor.execute([proposal], backup: store)
    #expect(result.failures.isEmpty && result.moved.count == 1)

    #expect(!fm.fileExists(atPath: source.path)) // moved
    #expect(fm.fileExists(atPath: proposal.destination.path))
    // a backup of the pre-rename original exists
    let backups = fm.enumerator(at: store.root, includingPropertiesForKeys: nil)?
        .allObjects.compactMap { $0 as? URL }.filter { $0.pathExtension == "bak" } ?? []
    #expect(backups.count == 1)
}

// #25: a rename pattern's folder ("%album%/…") that already exists as a symbolic link
// would move the file through the link to another place. The preview flags it and the
// rename refuses it, even if the link appears after the preview.
@Test func renameRefusesPatternFolderThatIsALink() throws {
    let fm = FileManager.default
    let work = fm.temporaryDirectory.appendingPathComponent("rnf-\(UUID().uuidString)")
    let musicDir = work.appendingPathComponent("music")
    let elsewhere = work.appendingPathComponent("elsewhere")
    try fm.createDirectory(at: musicDir, withIntermediateDirectories: true)
    try fm.createDirectory(at: elsewhere, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: work) }
    let song = musicDir.appendingPathComponent("song.mp3")
    try "AUDIO".write(to: song, atomically: true, encoding: .utf8)
    try fm.createSymbolicLink(
        at: musicDir.appendingPathComponent("Album"), withDestinationURL: elsewhere
    )

    let plan = RenamePlanner.plan(
        [track(song.path, ["ALBUM": ["Album"], "TITLE": ["Song"]])],
        pattern: RenamePattern("%album%/%title%")
    )
    #expect(plan.first?.problem?.contains("symbolic link") == true)

    let proposal = RenameProposal(
        source: song, destination: musicDir.appendingPathComponent("Album/Song.mp3")
    )
    let result = RenameExecutor.execute([proposal], backup: nil)
    #expect(result.failures.first?.error is FileSafety.Violation)
    #expect(result.moved.isEmpty)
    #expect(fm.fileExists(atPath: song.path))
    #expect(try fm.contentsOfDirectory(atPath: elsewhere.path).isEmpty)

    // A real folder of the same kind is fine.
    try fm.removeItem(at: musicDir.appendingPathComponent("Album"))
    let ok = RenameExecutor.execute([proposal], backup: nil)
    #expect(ok.failures.isEmpty)
    #expect(fm.fileExists(atPath: musicDir.appendingPathComponent("Album/Song.mp3").path))
}

// #25: tag writes and backups go to the paths the scanner returns. It doesn't descend
// into a symlinked folder (as a subfolder or as the folder opened), and a dropped file
// reached through a link comes back as its real path, so a loaded file's path never
// runs through a link the user made.
@Test func scannerSkipsLinkedFoldersAndResolvesPaths() throws {
    let fm = FileManager.default
    let work = fm.temporaryDirectory.appendingPathComponent("scl-\(UUID().uuidString)")
    let root = work.appendingPathComponent("root")
    let album = work.appendingPathComponent("elsewhere/album")
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    try fm.createDirectory(at: album, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: work) }
    try "AUDIO".write(to: root.appendingPathComponent("own.mp3"), atomically: true, encoding: .utf8)
    try "AUDIO".write(
        to: album.appendingPathComponent("song.mp3"),
        atomically: true,
        encoding: .utf8
    )
    let linked = root.appendingPathComponent("linked")
    try fm.createSymbolicLink(at: linked, withDestinationURL: album)

    #expect(AudioLibraryScanner.scan(directory: root).map(\.lastPathComponent) == ["own.mp3"])
    #expect(AudioLibraryScanner.scan(directory: linked).isEmpty)
    let dropped = AudioLibraryScanner.expand([linked.appendingPathComponent("song.mp3")])
    let real = album.appendingPathComponent("song.mp3").resolvingSymlinksInPath()
    #expect(dropped.map(\.path) == [real.path])
    #expect(!dropped[0].path.contains("/linked/"))
}

/// A symlinked audio file in an opened folder stays a link, so saving and renaming refuse it
/// (NFR-06) instead of acting on the file it points to in another folder (#89).
@Test func scannerKeepsLinkedFilesAsLinks() throws {
    let fm = FileManager.default
    let work = fm.temporaryDirectory.appendingPathComponent("scf-\(UUID().uuidString)")
    let root = work.appendingPathComponent("root")
    let elsewhere = work.appendingPathComponent("elsewhere")
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    try fm.createDirectory(at: elsewhere, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: work) }
    let real = elsewhere.appendingPathComponent("real.mp3")
    try "AUDIO".write(to: real, atomically: true, encoding: .utf8)
    let link = root.appendingPathComponent("link.mp3")
    try fm.createSymbolicLink(at: link, withDestinationURL: real)

    for found in [AudioLibraryScanner.scan(directory: root), AudioLibraryScanner.expand([link])] {
        #expect(found.map(\.lastPathComponent) == ["link.mp3"])
        #expect(found.allSatisfy { !$0.path.contains("/elsewhere/") })
        #expect(throws: (any Error).self) { try FileSafety.assertNotSymlink(found[0]) }
    }
}

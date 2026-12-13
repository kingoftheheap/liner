import Foundation
import Testing
@testable import MetaCore

private func workDir(_ tag: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(tag)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// A date in 2023: in the past, like every real backup, so it sorts before "now".
private func date(_ second: Int) -> Date {
    Date(timeIntervalSince1970: 1_700_000_000 + TimeInterval(second))
}

/// #5 step 1: each backup keeps only the newest `keepPerFile` copies of that file.
@Test func backupKeepsOnlyTheNewestCopiesPerFile() throws {
    let work = try workDir("keep")
    defer { try? FileManager.default.removeItem(at: work) }
    let music = work.appendingPathComponent("music")
    try FileManager.default.createDirectory(at: music, withIntermediateDirectories: true)
    let song = music.appendingPathComponent("song.mp3")
    let other = music.appendingPathComponent("song.mp3.txt") // name starts the same
    try "x".write(to: other, atomically: true, encoding: .utf8)
    var store = BackupStore(root: work.appendingPathComponent("backups"), keepPerFile: 3)
    try store.backup(other, at: date(0))

    var made: [URL] = []
    for i in 1 ... 5 {
        try "v\(i)".write(to: song, atomically: true, encoding: .utf8)
        try made.append(store.backup(song, at: date(i)))
    }
    // Two backups in the same second get a ".1" suffix and count as newer.
    try "v6".write(to: song, atomically: true, encoding: .utf8)
    try made.append(store.backup(song, at: date(5)))

    let kept = store.backups(for: song)
    #expect(kept == [made[5], made[4], made[3]]) // newest first
    #expect(store.backups(for: other).count == 1) // another file's backups untouched

    // 0 keeps everything.
    store.keepPerFile = 0
    try store.backup(song, at: date(9))
    #expect(store.backups(for: song).count == 4)
}

@Test func backupDateComesFromTheName() throws {
    let work = try workDir("bdate")
    defer { try? FileManager.default.removeItem(at: work) }
    let song = work.appendingPathComponent("song.mp3")
    try "x".write(to: song, atomically: true, encoding: .utf8)
    let store = BackupStore(root: work.appendingPathComponent("backups"))
    let made = try store.backup(song, at: date(42))
    #expect(BackupStore.date(of: made) == date(42))
}

/// #5 step 2: restoring puts a backup's bytes back and backs up the current file first.
@Test func restoreReplacesFileAndBacksUpCurrentState() throws {
    let work = try workDir("restore")
    defer { try? FileManager.default.removeItem(at: work) }
    let song = work.appendingPathComponent("song.mp3")
    try "old".write(to: song, atomically: true, encoding: .utf8)
    // Keep 1: backing up the current file deletes the chosen backup, which must still restore.
    let store = BackupStore(root: work.appendingPathComponent("backups"), keepPerFile: 1)
    let old = try store.backup(song, at: date(1))
    try "new".write(to: song, atomically: true, encoding: .utf8)

    try store.restore(old, to: song)
    #expect(try String(contentsOf: song, encoding: .utf8) == "old")
    let kept = store.backups(for: song)
    #expect(kept.count == 1)
    #expect(try String(contentsOf: kept[0], encoding: .utf8) == "new") // current state saved
    #expect(try FileManager.default.contentsOfDirectory(atPath: work.path).sorted() == [
        "backups",
        "song.mp3",
    ])
}

@Test func restoreRefusesLinksAndOtherFilesBackups() throws {
    let fm = FileManager.default
    let work = try workDir("restore-no")
    defer { try? fm.removeItem(at: work) }
    let song = work.appendingPathComponent("song.mp3")
    let other = work.appendingPathComponent("other.mp3")
    try "song".write(to: song, atomically: true, encoding: .utf8)
    try "other".write(to: other, atomically: true, encoding: .utf8)
    let store = BackupStore(root: work.appendingPathComponent("backups"))
    let otherBackup = try store.backup(other, at: date(1))
    let songBackup = try store.backup(song, at: date(1))

    #expect(throws: BackupStore.RestoreError.self) { try store.restore(otherBackup, to: song) }
    let link = work.appendingPathComponent("link.mp3")
    try fm.createSymbolicLink(at: link, withDestinationURL: song)
    #expect(throws: FileSafety.Violation.self) { try store.restore(songBackup, to: link) }
    #expect(try String(contentsOf: song, encoding: .utf8) == "song")
}

// #85: Settings shows how much space the backup folder uses.
@Test func totalSizeCountsEveryBackup() throws {
    let work = try workDir("size")
    defer { try? FileManager.default.removeItem(at: work) }
    let store = BackupStore(root: work.appendingPathComponent("backups"))
    #expect(store.totalSize() == 0) // folder not made yet
    let a = work.appendingPathComponent("a.mp3"), b = work.appendingPathComponent("b.mp3")
    try Data(count: 1000).write(to: a)
    try Data(count: 3000).write(to: b)
    try store.backup(a, at: date(1))
    try store.backup(b, at: date(1))
    #expect(store.totalSize() == 4000)
}

// #85: "Delete backups older than…" removes only Liner backups made before the cutoff,
// never other files in the folder, and drops folders it empties.
@Test func deleteBackupsOlderThanKeepsNewerAndOtherFiles() throws {
    let fm = FileManager.default
    let work = try workDir("older")
    defer { try? fm.removeItem(at: work) }
    let store = BackupStore(root: work.appendingPathComponent("backups"))
    let old = work.appendingPathComponent("old/song.mp3")
    let new = work.appendingPathComponent("new/song.mp3")
    for url in [old, new] {
        try fm.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(count: 10).write(to: url)
    }
    try store.backup(old, at: date(0))
    try store.backup(old, at: date(0)) // same second: ".bak.1"
    try store.backup(new, at: date(100))
    let stray = store.root.appendingPathComponent("notes.txt") // not a backup
    try "keep".write(to: stray, atomically: true, encoding: .utf8)
    let backupBytes = store.totalSize()
    #expect(backupBytes == 30) // only backups count, not notes.txt
    // Finder leaves .DS_Store in folders it shows; such a folder still counts as empty.
    let mirrorParent = store.backups(for: old)[0].deletingLastPathComponent()
    try Data(count: 8196).write(to: mirrorParent.appendingPathComponent(".DS_Store"))
    #expect(store.totalSize() == backupBytes) // .DS_Store isn't counted either

    #expect(store.backups(olderThan: date(50)).count == 2)
    #expect(store.deleteBackups(olderThan: date(50)) == 2)
    #expect(store.backups(for: old).isEmpty)
    #expect(store.backups(for: new).count == 1)
    #expect(fm.fileExists(atPath: stray.path))
    let oldFolder = store.root.appendingPathComponent(
        String(old.deletingLastPathComponent().resolvingSymlinksInPath().path.dropFirst())
    )
    #expect(!fm.fileExists(atPath: oldFolder.path)) // emptied folder removed
    #expect(!fm.fileExists(atPath: mirrorParent.path)) // it held only .DS_Store
    #expect(store.totalSize() == 10)
}

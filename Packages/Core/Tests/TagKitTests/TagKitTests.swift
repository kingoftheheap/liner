import Foundation
import MetaCore
import Testing
@testable import TagKit

/// Locates and copies the committed audio fixtures (one per format family).
enum Fixtures {
    /// repo-root `Fixtures/`, resolved relative to this source file.
    static let directory: URL = .init(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // TagKitTests
        .appendingPathComponent("../../../../Fixtures")
        .standardizedFileURL

    /// Every `sample.*` fixture, e.g. `sample.mp3`. Drives the parameterized tests.
    static let all: [String] = ((try? FileManager.default
            .contentsOfDirectory(atPath: directory.path)) ?? [])
        .filter { $0.hasPrefix("sample.") }
        .sorted()

    /// Every `untagged.*` fixture: the same formats with no tag fields (FMT-04).
    static let untagged: [String] = ((try? FileManager.default
            .contentsOfDirectory(atPath: directory.path)) ?? [])
        .filter { $0.hasPrefix("untagged.") }
        .sorted()

    /// Copies a fixture to a unique temp path (extension preserved — TagLib selects
    /// its parser by extension). Caller removes it.
    static func copyToTemp(_ name: String) throws -> String {
        let dst = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString)-\(name)")
        try FileManager.default.copyItem(at: directory.appendingPathComponent(name), to: dst)
        return dst.path
    }
}

/// A 1x1 PNG — smallest valid image, enough to verify cover-art byte round-trips.
private let onePixelPNG = Data([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
    0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53, 0xDE, 0x00, 0x00, 0x00,
    0x0C, 0x49, 0x44, 0x41, 0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
    0x00, 0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D, 0xB0, 0x00, 0x00,
    0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
])

@Test func fixturesArePresent() {
    #expect(Fixtures.all.count >= 16, "expected one fixture per format; found \(Fixtures.all)")
    #expect(Fixtures.untagged.count >= 16, "expected one untagged fixture per format")
}

/// FMT-01: every extension the scanner lists has a tagged and an untagged fixture, so the
/// round-trip tests cover every type Liner offers to open. `aif` is the same parser as `aiff`.
@Test func everySupportedExtensionHasFixtures() {
    for ext in SupportedFormats.extensions.subtracting(["aif"]).sorted() {
        #expect(Fixtures.all.contains("sample.\(ext)"), "no sample.\(ext)")
        #expect(Fixtures.untagged.contains("untagged.\(ext)"), "no untagged.\(ext)")
    }
}

/// FMT-01: tags written by another tool (ffmpeg, mpcenc, make-dsf-fixture.py) read back.
/// ffmpeg keeps a Matroska title only as the segment title, so MKA, MKV and WebM check the
/// TITLE fallback in TagKitC. AIFF is left out: ffmpeg writes only the title, as an AIFF NAME
/// chunk (no artist or album); `ffmpegAIFFTitleIsRead` checks that one (#18).
@Test(arguments: Fixtures.all.filter { $0 != "sample.aiff" })
func readsTagsWrittenByOtherTools(fixture: String) throws {
    let f = try #require(
        TagFile.open(path: Fixtures.directory.appendingPathComponent(fixture).path),
        "open failed: \(fixture)"
    )
    #expect(f.values(forKey: "TITLE") == ["Liner Sample"], "\(fixture): \(f.allKeys())")
    #expect(f.values(forKey: "ARTIST") == ["Test Artist"], "\(fixture)")
    #expect(f.values(forKey: "ALBUM") == ["Test Album"], "\(fixture)")
    #expect((f.durationMs ?? 0) > 0, "\(fixture): no audio length")
}

/// Write text fields with the engine, then read them back across a reopen — and
/// confirm an unrelated field survives a later single-field edit (FMT-03, TAG-07).
@Test(arguments: Fixtures.all)
func textRoundTripAndPreserve(fixture: String) throws {
    let path = try Fixtures.copyToTemp(fixture)
    defer { try? FileManager.default.removeItem(atPath: path) }

    do {
        let f = try #require(TagFile.open(path: path), "open failed: \(fixture)")
        f.setValues(["Title A"], forKey: "TITLE")
        f.setValues(["Artist A"], forKey: "ARTIST")
        f.setValues(["Album A"], forKey: "ALBUM")
        #expect(f.save(), "save failed: \(fixture)")
    }

    do {
        let f = try #require(TagFile.open(path: path))
        #expect(f.values(forKey: "TITLE").first == "Title A", "\(fixture)")
        #expect(f.values(forKey: "ARTIST").first == "Artist A", "\(fixture)")
        #expect(f.values(forKey: "ALBUM").first == "Album A", "\(fixture)")
    }

    let unicodeTitle = "Title B — Ünïcödé ⟂ 日本語"
    do {
        let f = try #require(TagFile.open(path: path))
        f.setValues([unicodeTitle], forKey: "TITLE") // touch only TITLE
        #expect(f.save())
    }

    do {
        let f = try #require(TagFile.open(path: path))
        #expect(f.values(forKey: "TITLE").first == unicodeTitle, "unicode round-trip: \(fixture)")
        #expect(f.values(forKey: "ARTIST").first == "Artist A", "artist not preserved: \(fixture)")
        #expect(f.values(forKey: "ALBUM").first == "Album A", "album not preserved: \(fixture)")
    }
}

/// Embed cover art, read it back byte-for-byte, and confirm it survives a later
/// text-only write (ART-01/02 + the picture half of FMT-03).
@Test(arguments: Fixtures.all)
func coverRoundTripAndPreserve(fixture: String) throws {
    let path = try Fixtures.copyToTemp(fixture)
    defer { try? FileManager.default.removeItem(atPath: path) }

    do {
        let f = try #require(TagFile.open(path: path))
        #expect(f.setCover(onePixelPNG, mimeType: "image/png"), "setCover failed: \(fixture)")
        f.setValues(["Has Art"], forKey: "ARTIST")
        #expect(f.save())
    }

    do {
        let f = try #require(TagFile.open(path: path))
        let cover = try #require(f.cover(), "no cover after save: \(fixture)")
        #expect(cover.data == onePixelPNG, "cover bytes differ: \(fixture)")
    }

    // A text-only edit must not drop the embedded picture.
    do {
        let f = try #require(TagFile.open(path: path))
        f.setValues(["New Title"], forKey: "TITLE")
        #expect(f.save())
    }

    do {
        let f = try #require(TagFile.open(path: path))
        #expect(f.values(forKey: "TITLE").first == "New Title", "\(fixture)")
        let cover = try #require(f.cover(), "cover dropped by text write: \(fixture)")
        #expect(cover.data == onePixelPNG, "\(fixture)")
    }
}

/// #33: a field name the format can't store fails the save with that name, and the file
/// is left as it was; a name the format can store saves normally.
@Test func unsupportedFieldNamesFailTheSave() throws {
    for (fixture, bad) in [
        ("sample.flac", "MY=KEY"),
        ("sample.ogg", "LOWER~"),
        ("sample.m4a", "ÄRTIST"),
    ] {
        let path = try Fixtures.copyToTemp(fixture)
        defer { try? FileManager.default.removeItem(atPath: path) }
        let before = try Data(contentsOf: URL(fileURLWithPath: path))

        #expect(throws: TagWriter.WriteError.fieldsNotSupported(path: path, keys: [bad])) {
            try TagWriter.update(path: path, backup: nil) {
                $0.setValues(["changed"], forKey: "TITLE")
                $0.setValues(["x"], forKey: bad)
            }
        }
        #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == before, "\(fixture)")

        try TagWriter.update(path: path, backup: nil) {
            $0.setValues(["fine"], forKey: "MYKEY")
        }
        #expect(try #require(TagFile.open(path: path)).values(forKey: "MYKEY") == ["fine"])
    }
}

/// #37: a file whose name is near the 255-character limit can be saved, with a backup.
@Test func atomicWriterSavesFilesWithLongNames() throws {
    let copy = try Fixtures.copyToTemp("sample.mp3")
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("twlong-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let long = dir.appendingPathComponent(String(repeating: "b", count: 250) + ".mp3")
    try FileManager.default.moveItem(at: URL(fileURLWithPath: copy), to: long)
    let store = BackupStore(root: dir.appendingPathComponent("backups"))

    try TagWriter.update(path: long.path, backup: store) {
        $0.setValues(["Long Name"], forKey: "TITLE")
    }

    #expect(try #require(TagFile.open(path: long.path)).values(forKey: "TITLE") == ["Long Name"])
    #expect(store.backups(for: long).count == 1)
}

/// The atomic writer applies edits, swaps the file in place (NFR-02), and backs up
/// the original first.
@Test func atomicWriterReplacesOriginalAndBacksUp() throws {
    let path = try Fixtures.copyToTemp("sample.flac")
    defer { try? FileManager.default.removeItem(atPath: path) }
    let backupRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("twbk-\(UUID().uuidString)")
    let store = BackupStore(root: backupRoot)
    defer { try? FileManager.default.removeItem(at: backupRoot) }

    try TagWriter.update(path: path, backup: store) {
        $0.setValues(["Atomic Write"], forKey: "TITLE")
    }

    let f = try #require(TagFile.open(path: path))
    #expect(f.values(forKey: "TITLE").first == "Atomic Write")

    let backups = FileManager.default
        .enumerator(at: backupRoot, includingPropertiesForKeys: nil)?
        .allObjects.compactMap { $0 as? URL }.filter { $0.pathExtension == "bak" } ?? []
    #expect(backups.count == 1)
}

/// A file TagLib can't open is reported as "could not be opened", not "could not be
/// saved", and leaves no temp copy behind.
@Test func writerReportsUnopenableFileAsOpenFailed() throws {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("tw-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("notes.txt")
    try Data("not audio".utf8).write(to: url)

    let error = #expect(throws: TagWriter.WriteError.self) {
        try TagWriter.update(path: url.path, backup: nil) { _ in }
    }
    guard case .openFailed = error else {
        Issue.record("expected openFailed, got \(String(describing: error))")
        return
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["notes.txt"])
}

@Test func openRejectsMissingAndNonAudioFiles() throws {
    #expect(TagFile.open(path: "/nonexistent/path/nope.mp3") == nil)

    let textPath = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(UUID().uuidString).txt")
    try "not audio".write(to: textPath, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: textPath) }
    #expect(TagFile.open(path: textPath.path) == nil)
}

@Test(arguments: Fixtures.all)
func reportsPositiveDuration(fixture: String) throws {
    let path = try Fixtures.copyToTemp(fixture)
    defer { try? FileManager.default.removeItem(atPath: path) }
    let track = try #require(TagStore.read(url: URL(fileURLWithPath: path)))
    #expect((track.durationMs ?? 0) > 0, "\(fixture)")
}

/// Guards the TagLib lazy-map warm-up in `TagKitC`: many tasks open, write and
/// re-read MP4 files at once. Before the warm-up, first concurrent use of
/// `MP4::ItemFactory` raced on its lazily built maps and crashed (SIGSEGV in
/// `nameForPropertyKey`). The singleton initializes once per process, so this
/// documents the guarantee rather than reliably failing without the fix.
@Test func concurrentMP4ReadWriteIsSafe() async throws {
    let total = 200
    let lanes = 16
    try await withThrowingTaskGroup(of: Void.self) { group in
        for lane in 0 ..< lanes {
            group.addTask {
                for i in stride(from: lane, to: total, by: lanes) {
                    let path = try Fixtures.copyToTemp("sample.m4a")
                    defer { try? FileManager.default.removeItem(atPath: path) }
                    let f = try #require(TagFile.open(path: path))
                    f.setValues(["Title \(i)"], forKey: TagKey.title)
                    f.setValues(["Artist \(i)"], forKey: TagKey.artist)
                    f.setValues(["\(i % 9 + 1)/12"], forKey: TagKey.track)
                    #expect(f.save())
                    let again = try #require(TagFile.open(path: path))
                    #expect(again.values(forKey: TagKey.title).first == "Title \(i)")
                    #expect(again.values(forKey: TagKey.artist).first == "Artist \(i)")
                    #expect(again.values(forKey: TagKey.track).first == "\(i % 9 + 1)/12")
                }
            }
        }
        try await group.waitForAll()
    }
}

/// TagWriter saves into a temp copy, and TagLib picks its parser from the file extension. With
/// a `.tmp` extension TagLib guessed from the contents and opened an MKA or MKV file holding
/// FLAC audio as FLAC, which dropped its tags and damaged the file. Editing one field through
/// TagWriter must keep the others, in every format.
@Test(arguments: Fixtures.all.filter { $0 != "sample.aiff" })
func tagWriterKeepsOtherFieldsInEveryFormat(fixture: String) throws {
    let path = try Fixtures.copyToTemp(fixture)
    defer { try? FileManager.default.removeItem(atPath: path) }
    try TagWriter.update(path: path, backup: nil) { $0.setValues(["Edited"], forKey: "TITLE") }

    let f = try #require(TagFile.open(path: path), "reopen failed: \(fixture)")
    #expect(f.values(forKey: "TITLE") == ["Edited"], "\(fixture)")
    #expect(f.values(forKey: "ARTIST") == ["Test Artist"], "\(fixture): \(f.allKeys())")
    #expect(f.values(forKey: "ALBUM") == ["Test Album"], "\(fixture)")
    #expect((f.durationMs ?? 0) > 0, "\(fixture): audio unreadable after the save")
}

/// #95: a save that fails leaves the file's backups as they were: no copy of the unchanged
/// file is added and no older backup is deleted, however often it is retried.
@Test func failedSaveKeepsTheBackupHistory() throws {
    let path = try Fixtures.copyToTemp("sample.flac")
    let url = URL(fileURLWithPath: path)
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("failed-save-\(UUID().uuidString)")
    defer {
        try? FileManager.default.removeItem(atPath: path)
        try? FileManager.default.removeItem(at: root)
    }
    let store = BackupStore(root: root, keepPerFile: 2)
    let older = try store.backup(url, at: Date(timeIntervalSince1970: 1_700_000_000))
    let newer = try store.backup(url, at: Date(timeIntervalSince1970: 1_700_000_100))

    for _ in 1 ... 3 {
        #expect(throws: TagWriter.WriteError.self) {
            try TagWriter
                .update(path: path, backup: store) { $0.setValues(["x"], forKey: "MY=KEY") }
        }
    }
    #expect(store.backups(for: url) == [newer, older])

    // A save that works still backs up first and keeps the newest two.
    try TagWriter.update(path: path, backup: store) { $0.setValues(["fine"], forKey: "TITLE") }
    let kept = store.backups(for: url)
    #expect(kept.count == 2)
    #expect(kept.last == newer)
}

/// #95: a locked file (Finder ▸ Get Info ▸ Locked) isn't saved, and the failed save leaves
/// no backup and no hidden temp copy behind. Copies of a locked file are locked too, so
/// Liner unlocks its own copies; otherwise they could never be deleted.
@Test func lockedFileSaveFailsAndLeavesNothingBehind() throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent("locked-\(UUID().uuidString)")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent("locked.flac")
    try fm.copyItem(atPath: Fixtures.copyToTemp("sample.flac"), toPath: url.path)
    let root = fm.temporaryDirectory.appendingPathComponent("locked-backups-\(UUID().uuidString)")
    let store = BackupStore(root: root, keepPerFile: 2)
    try fm.setAttributes([.immutable: true], ofItemAtPath: url.path)
    defer {
        for dir in [folder, root] {
            for path in fm.subpaths(atPath: dir.path) ?? [] {
                try? fm.setAttributes([.immutable: false],
                                      ofItemAtPath: dir.appendingPathComponent(path).path)
            }
            try? fm.removeItem(at: dir)
        }
    }

    #expect(throws: (any Error).self) {
        try TagWriter.update(path: url.path, backup: store) { $0.setValues(["x"], forKey: "TITLE") }
    }
    #expect(store.backups(for: url).isEmpty)
    #expect(try fm.contentsOfDirectory(atPath: folder.path).sorted() == ["locked.flac"])
}

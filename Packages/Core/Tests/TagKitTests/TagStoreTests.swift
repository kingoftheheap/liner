import Foundation
import MetaCore
import Testing
@testable import TagKit

/// Writes known tags onto temp copies of fixtures, then loads them through the
/// actor and checks the snapshots — exercising the off-main-thread read path.
@Test func tagStoreLoadsKnownTagsConcurrently() async throws {
    var urls: [URL] = []
    defer { urls.forEach { try? FileManager.default.removeItem(at: $0) } }

    for (i, fixture) in Fixtures.all.enumerated() {
        let path = try Fixtures.copyToTemp(fixture)
        let f = try #require(TagFile.open(path: path))
        f.setValues(["Title \(i)"], forKey: TagKey.title)
        f.setValues(["Artist \(i)"], forKey: TagKey.artist)
        #expect(f.save())
        urls.append(URL(fileURLWithPath: path))
    }

    let store = TagStore()
    let tracks = await store.loadAll(urls: urls)

    #expect(tracks.count == urls.count)
    for (i, track) in tracks.enumerated() {
        #expect(track.tags.first(TagKey.title) == "Title \(i)", "\(track.fileName)")
        #expect(track.tags.first(TagKey.artist) == "Artist \(i)", "\(track.fileName)")
        #expect(track.display(TagKey.title) == "Title \(i)")
    }
}

/// Edits read into a snapshot, then written via the diff-based `write`, round-trip
/// through disk — and only changed fields are touched.
@Test func tagStoreWritesEditedFieldsBackToDisk() throws {
    let path = try Fixtures.copyToTemp("sample.flac")
    defer { try? FileManager.default.removeItem(atPath: path) }
    let url = URL(fileURLWithPath: path)
    let backup = BackupStore(root: FileManager.default.temporaryDirectory
        .appendingPathComponent("twbk-\(UUID().uuidString)"))

    // Establish a known baseline on disk.
    var baseline = try #require(TagStore.read(url: url))
    baseline.tags.setValues(["Original"], forKey: TagKey.title)
    baseline.tags.setValues(["Band"], forKey: TagKey.artist)
    try TagStore.write(track: baseline, baseline: TrackTags(), backup: backup)

    // Re-read, edit only the title, write the diff.
    var edited = try #require(TagStore.read(url: url))
    let diskBaseline = edited.tags
    edited.tags.setValues(["Renamed Title"], forKey: TagKey.title)
    try TagStore.write(track: edited, baseline: diskBaseline, backup: backup)

    let reread = try #require(TagStore.read(url: url))
    #expect(reread.tags.first(TagKey.title) == "Renamed Title")
    #expect(reread.tags.first(TagKey.artist) == "Band") // untouched field preserved
}

/// A staged cover change written via `write` round-trips through disk and is
/// readable by `readCover` (ART-01/02/03).
@Test func tagStoreWritesAndReadsCoverArt() throws {
    let path = try Fixtures.copyToTemp("sample.m4a")
    defer { try? FileManager.default.removeItem(atPath: path) }
    let url = URL(fileURLWithPath: path)
    let backup = BackupStore(root: FileManager.default.temporaryDirectory
        .appendingPathComponent("cvbk-\(UUID().uuidString)"))

    #expect(TagStore.readCover(url: url) == nil) // fixture starts with no art

    let png = Data([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
        0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53, 0xDE, 0x00, 0x00, 0x00,
        0x0C, 0x49, 0x44, 0x41, 0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
        0x00, 0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D, 0xB0, 0x00, 0x00,
        0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
    ])
    let track = try #require(TagStore.read(url: url))
    try TagStore.write(track: track, baseline: track.tags,
                       coverChange: .set(data: png, mimeType: "image/png"), backup: backup)
    #expect(TagStore.readCover(url: url)?.data == png)

    try TagStore.write(track: track, baseline: track.tags, coverChange: .remove, backup: backup)
    #expect(TagStore.readCover(url: url) == nil)
}

@Test func tagStoreSkipsUnreadableFiles() async throws {
    let good = try URL(fileURLWithPath: Fixtures.copyToTemp("sample.flac"))
    defer { try? FileManager.default.removeItem(at: good) }
    let missing = URL(fileURLWithPath: "/nonexistent/nope.mp3")

    let tracks = await TagStore().loadAll(urls: [missing, good])
    #expect(tracks.count == 1)
    #expect(tracks.first?.url == good)
}

// MARK: Unreadable files have no duration (PR #35 QA)

@Test func unreadableFilesHaveNoDuration() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dur-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let contents: [(String, Data)] = [
        ("zero.mp3", Data()),
        ("text.mp3", Data("hello not audio".utf8)),
        ("zeros.mp3", Data(repeating: 0, count: 8192)),
        ("garbage.m4a", Data((0 ..< 4096).map { UInt8($0 % 251) })),
        ("text.flac", Data("%PDF-1.4 hello".utf8)),
    ]
    for (name, data) in contents {
        let url = dir.appendingPathComponent(name)
        try data.write(to: url)
        let loaded = TagStore.read(url: url)
        #expect(loaded?.durationMs == nil, "\(name) reported \(String(describing: loaded?.durationMs))")
    }
}

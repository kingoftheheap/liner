import Foundation
import Testing
@testable import TagKit

// #18 (FMT-01): AIFF's own text chunks (NAME, AUTH, ANNO, "(c) ") are read as Title, Artist,
// Comment and Copyright where the ID3 tag has no value. Saving moves them into the ID3 tag
// and removes the chunks, so the file keeps one copy.

private func chunk(_ id: String, _ text: String) -> Data {
    var body = Data(text.utf8)
    var data = Data(id.utf8) + withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) }
    if body.count % 2 == 1 {
        body.append(0)
    }
    data += body
    return data
}

/// A copy of `untagged.aiff` with text chunks inserted after the FORM header, and optionally
/// an ID3 tag (from `fileWithID3`'s layout) at the end.
private func aiffWithTextChunks(_ chunks: [(String, String)], id3Title: String? = nil) throws
    -> String
{
    let base = try Data(contentsOf: Fixtures.directory.appendingPathComponent("untagged.aiff"))
    var data = base.prefix(12) + chunks.map { chunk($0.0, $0.1) }.reduce(Data(), +) + base
        .dropFirst(12)
    if let id3Title {
        let title = Data([0]) + Data(id3Title.utf8)
        let frame = Data("TIT2".utf8) + Data([0, 0, 0, UInt8(title.count), 0, 0]) + title
        let tag = Data("ID3".utf8) + Data([4, 0, 0, 0, 0, 0, UInt8(frame.count)]) + frame
        data += Data("ID3 ".utf8) + withUnsafeBytes(of: UInt32(tag.count).bigEndian) { Data($0) }
        data += tag
        if tag.count % 2 == 1 {
            data.append(0)
        }
    }
    data.replaceSubrange(4 ..< 8, with: withUnsafeBytes(of: UInt32(data.count - 8).bigEndian) {
        Data($0)
    })
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(UUID().uuidString)-chunks.aiff")
    try data.write(to: url)
    return url.path
}

private func chunkIDs(_ path: String) throws -> [String] {
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    var ids: [String] = []
    var offset = 12
    while offset + 8 <= data.count {
        let id = String(decoding: data[offset ..< offset + 4], as: UTF8.self)
        let size = data[offset + 4 ..< offset + 8].reduce(0) { $0 << 8 | Int($1) }
        ids.append(id)
        offset += 8 + size + size % 2
    }
    return ids
}

private let allChunks = [
    ("NAME", "Chunk Title"), ("AUTH", "Chunk Author"), ("ANNO", "First note"),
    ("ANNO", "Second note"), ("(c) ", "2026 Someone"),
]

@Test func aiffTextChunksAreRead() throws {
    let path = try aiffWithTextChunks(allChunks)
    defer { try? FileManager.default.removeItem(atPath: path) }
    let file = try #require(TagFile.open(path: path))
    #expect(file.values(forKey: "TITLE") == ["Chunk Title"])
    #expect(file.values(forKey: "ARTIST") == ["Chunk Author"])
    #expect(file.values(forKey: "COMMENT") == ["First note", "Second note"])
    #expect(file.values(forKey: "COPYRIGHT") == ["2026 Someone"])
    #expect(Set(file.allKeys()) == ["TITLE", "ARTIST", "COMMENT", "COPYRIGHT"])
}

/// ffmpeg's own output: the fixture's title is only in a NAME chunk.
@Test func ffmpegAIFFTitleIsRead() throws {
    let file = try #require(
        TagFile.open(path: Fixtures.directory.appendingPathComponent("sample.aiff").path)
    )
    #expect(file.values(forKey: "TITLE") == ["Liner Sample"])
}

@Test func id3ValueWinsOverATextChunk() throws {
    let path = try aiffWithTextChunks([("NAME", "Chunk Title"), ("AUTH", "Chunk Author")],
                                      id3Title: "ID3 Title")
    defer { try? FileManager.default.removeItem(atPath: path) }
    let file = try #require(TagFile.open(path: path))
    #expect(file.values(forKey: "TITLE") == ["ID3 Title"])
    #expect(file.values(forKey: "ARTIST") == ["Chunk Author"])
}

@Test func savingMovesChunkValuesIntoID3AndRemovesTheChunks() throws {
    let path = try aiffWithTextChunks(allChunks)
    defer { try? FileManager.default.removeItem(atPath: path) }
    try TagWriter.update(path: path, backup: nil) { $0.setValues(["New Album"], forKey: "ALBUM") }

    let ids = try chunkIDs(path)
    #expect(!ids.contains("NAME") && !ids.contains("AUTH") && !ids.contains("ANNO")
        && !ids.contains("(c) "), "\(ids)")
    #expect(ids.contains("ID3 ") && ids.contains("SSND") && ids.contains("COMM"), "\(ids)")
    let file = try #require(TagFile.open(path: path))
    #expect(file.values(forKey: "TITLE") == ["Chunk Title"])
    #expect(file.values(forKey: "ARTIST") == ["Chunk Author"])
    #expect(file.values(forKey: "COMMENT") == ["First note", "Second note"])
    #expect(file.values(forKey: "COPYRIGHT") == ["2026 Someone"])
    #expect(file.values(forKey: "ALBUM") == ["New Album"])
    #expect((file.durationMs ?? 0) > 0, "audio unreadable after the save")
}

/// Clearing a field that came from a chunk sticks: the chunk doesn't fill it back in.
@Test func clearingAChunkFieldSticks() throws {
    let path = try aiffWithTextChunks(allChunks)
    defer { try? FileManager.default.removeItem(atPath: path) }
    try TagWriter.update(path: path, backup: nil) {
        $0.setValues([], forKey: "ARTIST")
        $0.setValues(["Edited"], forKey: "TITLE")
        #expect($0.values(forKey: "ARTIST").isEmpty)
    }
    let file = try #require(TagFile.open(path: path))
    #expect(file.values(forKey: "ARTIST").isEmpty)
    #expect(file.values(forKey: "TITLE") == ["Edited"])
    #expect(file.values(forKey: "COPYRIGHT") == ["2026 Someone"])
}

/// A chunk that isn't valid UTF-8 reads as Latin-1.
@Test func latin1ChunkText() throws {
    let base = try Data(contentsOf: Fixtures.directory.appendingPathComponent("untagged.aiff"))
    let text = Data([0x43, 0x61, 0x66, 0xE9]) // "Café" in Latin-1
    var data = base.prefix(12) + Data("NAME".utf8) + Data([0, 0, 0, 4]) + text + base.dropFirst(12)
    data.replaceSubrange(4 ..< 8, with: withUnsafeBytes(of: UInt32(data.count - 8).bigEndian) {
        Data($0)
    })
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(UUID().uuidString)-latin1.aiff")
    try data.write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    #expect(TagFile.open(path: url.path)?.values(forKey: "TITLE") == ["Café"])
}

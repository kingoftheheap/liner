import Foundation
import Testing
@testable import TagKit

// TAG-01 (#99) and TAG-06 (#103): ID3v1 is read, kept and updated when a file has it, not
// added when it doesn't, and removed when the user asks; the ID3v2 version can be chosen.

/// A 128-byte ID3v1.1 tag: "TAG", then title, artist and album (30 bytes each, zero-padded),
/// year (4), comment (28), a zero, the track and the genre.
private func id3v1(title: String, artist: String) -> Data {
    func field(_ text: String, _ length: Int) -> Data {
        Data(text.utf8.prefix(length)) + Data(repeating: 0, count: max(0, length - text.utf8.count))
    }
    return Data("TAG".utf8) + field(title, 30) + field(artist, 30) + field("", 30)
        + field("2001", 4) + field("", 28) + Data([0, 0, 255])
}

/// sample.mp3's audio with an optional ID3v2.4 tag (title "Old Title") and optional ID3v1 tag.
private func mp3(id3v2: Bool, id3v1Title: String?) throws -> String {
    var data = try Data(contentsOf: URL(fileURLWithPath: fileWithID3("mp3", version: 4)))
    if !id3v2 {
        let size = data[6 ..< 10].reduce(0) { $0 << 7 | Int($1 & 0x7F) }
        data = data[(10 + size)...]
    }
    if let id3v1Title {
        data += id3v1(title: id3v1Title, artist: "V1 Artist")
    }
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(UUID().uuidString)-id3v1.mp3")
    try data.write(to: url)
    return url.path
}

/// The title field of the file's ID3v1 tag, or nil when it has none.
private func id3v1Title(_ path: String) throws -> String? {
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    let tag = data.suffix(128)
    guard tag.prefix(3) == Data("TAG".utf8) else { return nil }
    let title = tag.dropFirst(3).prefix(30).prefix { $0 != 0 }
    return String(decoding: title, as: UTF8.self)
}

private func hasID3v2(_ path: String) throws -> Bool {
    try Data(contentsOf: URL(fileURLWithPath: path)).prefix(3) == Data("ID3".utf8)
}

@Test func id3v1OnlyFileReadsAndSaves() throws {
    let path = try mp3(id3v2: false, id3v1Title: "V1 Title")
    defer { try? FileManager.default.removeItem(atPath: path) }
    let before = try #require(TagFile.open(path: path))
    #expect(before.values(forKey: "TITLE") == ["V1 Title"])
    #expect(before.values(forKey: "ARTIST") == ["V1 Artist"])

    try TagWriter.update(path: path, backup: nil) { $0.setValues(["New Album"], forKey: "ALBUM") }

    let after = try #require(TagFile.open(path: path))
    #expect(after.values(forKey: "TITLE") == ["V1 Title"])
    #expect(after.values(forKey: "ALBUM") == ["New Album"])
    #expect(try id3v1Title(path) == "V1 Title", "the ID3v1 tag was not kept")
    #expect(try hasID3v2(path), "no ID3v2 tag to hold values longer than ID3v1 allows")
}

@Test func savingDoesNotAddID3v1() throws {
    let path = try mp3(id3v2: true, id3v1Title: nil)
    defer { try? FileManager.default.removeItem(atPath: path) }
    try TagWriter.update(path: path, backup: nil) { $0.setValues(["New"], forKey: "TITLE") }
    #expect(try id3v1Title(path) == nil, "a save added an ID3v1 tag")
}

@Test func existingID3v1IsUpdated() throws {
    let path = try mp3(id3v2: true, id3v1Title: "Old Title")
    defer { try? FileManager.default.removeItem(atPath: path) }
    try TagWriter.update(path: path, backup: nil) { $0.setValues(["New Title"], forKey: "TITLE") }
    #expect(try id3v1Title(path) == "New Title")
}

/// Removing ID3v1 keeps its values in ID3v2, even when the save changes no field.
@Test func removingID3v1KeepsItsValues() throws {
    let path = try mp3(id3v2: false, id3v1Title: "V1 Title")
    defer { try? FileManager.default.removeItem(atPath: path) }
    try TagWriter.update(path: path, backup: nil, id3: ID3SaveOptions(removeID3v1: true)) { _ in }
    #expect(try id3v1Title(path) == nil, "the ID3v1 tag is still there")
    let file = try #require(TagFile.open(path: path))
    #expect(file.values(forKey: "TITLE") == ["V1 Title"])
    #expect(file.values(forKey: "ARTIST") == ["V1 Artist"])
}

@Test(arguments: ["mp3", "wav", "aiff"], [UInt8(3), 4])
func chosenID3v2VersionIsWritten(ext: String, existing: UInt8) throws {
    let path = try fileWithID3(ext, version: existing)
    defer { try? FileManager.default.removeItem(atPath: path) }
    let target: ID3SaveOptions.Version = existing == 3 ? .v24 : .v23
    try TagWriter.update(path: path, backup: nil, id3: ID3SaveOptions(version: target)) {
        $0.setValues(["New Title"], forKey: "TITLE")
    }
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    let tag = try #require(data.range(of: Data("ID3".utf8) + Data([UInt8(target.rawValue)])))
    #expect(!tag.isEmpty, "\(ext): not rewritten as v2.\(target.rawValue)")
    #expect(TagFile.open(path: path)?.values(forKey: "TITLE") == ["New Title"])
}

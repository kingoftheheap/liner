import Foundation
import Testing
@testable import TagKit

// #16 (TAG-07): ID3v2.3 has no list of values in one frame. A reader stops at the first
// null, so a second value written null-separated is hidden from strict v2.3 players. A v2.3
// save joins the values with "/", the v2.3 convention; reading never splits on "/".

private func containsBytes(_ path: String, _ text: String) throws -> Bool {
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    // v2.3 text is Latin-1 or UTF-16 with a byte-order mark; check both spellings.
    let latin1 = Data(text.utf8)
    let utf16 = text.data(using: .utf16LittleEndian) ?? Data()
    return data.range(of: latin1) != nil || data.range(of: utf16) != nil
}

@Test(arguments: ["mp3", "wav", "aiff", "dsf"])
func id3v23SaveJoinsValuesWithSlash(ext: String) throws {
    let path = try fileWithID3(ext, version: 3)
    defer { try? FileManager.default.removeItem(atPath: path) }

    try TagWriter.update(path: path, backup: nil) {
        $0.setValues(["Artist One", "Artist Two"], forKey: "ARTIST")
        $0.setValues(["Rock", "Jazz"], forKey: "GENRE")
        $0.setValues(["Nora Reader", "Sam Voice"], forKey: "NARRATOR") // a TXXX frame
        $0.setValues(["AC/DC"], forKey: "ALBUMARTIST")
    }

    let file = try #require(TagFile.open(path: path))
    #expect(file.values(forKey: "ARTIST") == ["Artist One/Artist Two"], "\(ext)")
    #expect(file.values(forKey: "GENRE") == ["Rock/Jazz"], "\(ext)")
    #expect(file.values(forKey: "NARRATOR") == ["Nora Reader/Sam Voice"], "\(ext)")
    #expect(file.values(forKey: "ALBUMARTIST") == ["AC/DC"], "\(ext): never split on /")
    #expect(try containsBytes(path, "Artist One/Artist Two"), "\(ext): joined on disk")
}

/// Choosing ID3v2.3 in Settings converts a v2.4 file, and joins its lists the same way.
@Test func choosingV23JoinsAV24FilesValues() throws {
    let path = try fileWithID3("mp3", version: 4)
    defer { try? FileManager.default.removeItem(atPath: path) }
    try TagWriter.update(path: path, backup: nil) {
        $0.setValues(["Artist One", "Artist Two"], forKey: "ARTIST")
    }
    try TagWriter.update(path: path, backup: nil, id3: ID3SaveOptions(version: .v23)) {
        $0.setValues(["Edited"], forKey: "TITLE")
    }
    #expect(TagFile.open(path: path)?.values(forKey: "ARTIST") == ["Artist One/Artist Two"])
}

/// v2.4 allows a list in one frame, so the values stay separate.
@Test(arguments: ["mp3", "wav", "aiff", "dsf"])
func id3v24KeepsSeparateValues(ext: String) throws {
    let path = try fileWithID3(ext, version: 4)
    defer { try? FileManager.default.removeItem(atPath: path) }
    try TagWriter.update(path: path, backup: nil) {
        $0.setValues(["Artist One", "Artist Two"], forKey: "ARTIST")
    }
    #expect(TagFile.open(path: path)?.values(forKey: "ARTIST") == ["Artist One", "Artist Two"])
}

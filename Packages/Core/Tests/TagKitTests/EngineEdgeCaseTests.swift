import Foundation
import MetaCore
import Testing
@testable import TagKit

/// FMT-04 (#98): saving into a file with no tag fields creates the format's tag, the values
/// read back, and the audio is still readable.
@Test(arguments: Fixtures.untagged)
func savingIntoAFileWithNoTags(fixture: String) throws {
    let path = try Fixtures.copyToTemp(fixture)
    defer { try? FileManager.default.removeItem(atPath: path) }
    do {
        let file = try #require(TagFile.open(path: path), "open failed: \(fixture)")
        // Ogg and Opus must carry a comment block; ffmpeg leaves only ENCODER in it.
        #expect(file.allKeys().allSatisfy { $0 == "ENCODER" }, "\(fixture): \(file.allKeys())")
    }

    try TagWriter.update(path: path, backup: nil) {
        $0.setValues(["First Title"], forKey: "TITLE")
        $0.setValues(["Some Artist"], forKey: "ARTIST")
        $0.setValues(["3"], forKey: "TRACKNUMBER")
    }

    let file = try #require(TagFile.open(path: path), "reopen failed: \(fixture)")
    #expect(file.values(forKey: "TITLE") == ["First Title"], "\(fixture)")
    #expect(file.values(forKey: "ARTIST") == ["Some Artist"], "\(fixture)")
    #expect(file.values(forKey: "TRACKNUMBER") == ["3"], "\(fixture)")
    #expect((file.durationMs ?? 0) > 0, "\(fixture): audio unreadable after the save")
}

/// TAG-07 (#100): a field with two values (two artists, two genres) keeps both.
@Test(arguments: Fixtures.all)
func twoValuesForOneFieldReadBack(fixture: String) throws {
    let path = try Fixtures.copyToTemp(fixture)
    defer { try? FileManager.default.removeItem(atPath: path) }

    try TagWriter.update(path: path, backup: nil) {
        $0.setValues(["Artist One", "Artist Twö"], forKey: "ARTIST")
        $0.setValues(["Rock", "Jazz"], forKey: "GENRE")
    }

    let file = try #require(TagFile.open(path: path))
    #expect(file.values(forKey: "ARTIST") == ["Artist One", "Artist Twö"], "\(fixture)")
    #expect(file.values(forKey: "GENRE") == ["Rock", "Jazz"], "\(fixture)")
}

/// #99: a field name with a non-ASCII letter (TXXX "Erzähler") is read, edited and
/// written back as the one frame, not shown empty with a second frame added on save.
@Test func nonASCIIFieldNameEditsTheSameFrame() throws {
    let path = try Fixtures.copyToTemp("sample.mp3")
    defer { try? FileManager.default.removeItem(atPath: path) }
    try TagWriter.update(path: path, backup: nil) { $0.setValues(["One"], forKey: "Erzähler") }
    let url = URL(fileURLWithPath: path)
    let loaded = try #require(TagStore.read(url: url))
    #expect(loaded.tags.first("Erzähler") == "One")

    var edited = loaded
    edited.tags.setValues(["Two"], forKey: "Erzähler")
    try TagStore.write(track: edited, baseline: loaded.tags, backup: nil)
    let reread = try #require(TagStore.read(url: url))
    #expect(reread.tags.fields.keys.filter { $0.hasPrefix("ERZ") } == ["ERZäHLER"])
    #expect(reread.tags.first("Erzähler") == "Two")
}

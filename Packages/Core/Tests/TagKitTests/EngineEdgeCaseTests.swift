import Foundation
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

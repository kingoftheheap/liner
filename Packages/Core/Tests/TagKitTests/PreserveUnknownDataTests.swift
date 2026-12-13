import Foundation
import Testing
@testable import TagKit

// FMT-03 (#97): a save must keep tag data Liner doesn't show. Each test builds a file with
// data TagLib's property map can't represent, edits only the title through the real write
// path (TagWriter.update), and checks the raw bytes are still in the file.

private let payload = Data([0xDE, 0xAD, 0xBE, 0xEF, 0x4C, 0x69, 0x6E, 0x65, 0x72, 0x00, 0x7F])
private let png = Data([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
    0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53, 0xDE, 0x00, 0x00, 0x00,
    0x0C, 0x49, 0x44, 0x41, 0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
    0x00, 0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D, 0xB0, 0x00, 0x00,
    0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
])

private func bigEndian32(_ value: Int) -> Data {
    Data([UInt8(value >> 24 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF),
          UInt8(value & 0xFF)])
}

private func occurrences(of needle: Data, in haystack: Data) -> Int {
    var count = 0
    var start = haystack.startIndex
    while let range = haystack.range(of: needle, in: start ..< haystack.endIndex) {
        count += 1
        start = range.upperBound
    }
    return count
}

/// One ID3v2.3 frame: 4-byte id, plain 32-bit size, 2 flag bytes, body.
private func id3Frame(_ id: String, _ body: Data) -> Data {
    Data(id.utf8) + bigEndian32(body.count) + Data([0, 0]) + body
}

private func writeTempFile(_ data: Data, ext: String) throws -> String {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(UUID().uuidString)-unknown.\(ext)")
    try data.write(to: url)
    return url.path
}

private func setTitleAndReread(_ path: String) throws -> Data {
    try TagWriter.update(path: path, backup: nil) { $0.setValues(["New Title"], forKey: "TITLE") }
    let file = try #require(TagFile.open(path: path))
    #expect(file.values(forKey: "TITLE") == ["New Title"])
    return try Data(contentsOf: URL(fileURLWithPath: path))
}

/// MP3: a PRIV frame and a second (back cover) picture survive a title edit.
@Test func id3PrivateFrameAndBackCoverSurviveATitleEdit() throws {
    let sample = try Data(contentsOf: Fixtures.directory.appendingPathComponent("sample.mp3"))
    // Drop the fixture's own ID3v2 tag: 10-byte header plus a syncsafe size.
    let size = sample[6 ..< 10].reduce(0) { $0 << 7 | Int($1 & 0x7F) }
    let audio = sample[(10 + size)...]

    let owner = Data("com.example.liner-test".utf8) + Data([0])
    var frames = id3Frame("TIT2", Data([0]) + Data("Old Title".utf8))
    frames += id3Frame("PRIV", owner + payload)
    for (type, description) in [(UInt8(3), "front"), (UInt8(4), "back")] {
        let body = Data([0]) + Data("image/png".utf8) + Data([0, type])
            + Data(description.utf8) + Data([0]) + png
        frames += id3Frame("APIC", body)
    }
    let syncsafe = Data([3, 2, 1, 0].map { UInt8(frames.count >> ($0 * 7) & 0x7F) })
    let header = Data("ID3".utf8) + Data([3, 0, 0]) + syncsafe
    let path = try writeTempFile(header + frames + audio, ext: "mp3")
    defer { try? FileManager.default.removeItem(atPath: path) }

    #expect(TagFile.open(path: path)?.values(forKey: "TITLE") == ["Old Title"])
    let saved = try setTitleAndReread(path)
    #expect(occurrences(of: owner + payload, in: saved) == 1, "PRIV frame dropped")
    #expect(occurrences(of: png, in: saved) == 2, "a picture was dropped")
    #expect(occurrences(of: Data([4]) + Data("back".utf8), in: saved) == 1, "back cover lost")
}

/// FLAC: an APPLICATION metadata block survives a title edit.
@Test func flacApplicationBlockSurvivesATitleEdit() throws {
    var data = try Data(contentsOf: Fixtures.directory.appendingPathComponent("sample.flac"))
    // "fLaC", then STREAMINFO (4-byte header + 34 bytes), which must not be the last block.
    #expect(data[4] & 0x80 == 0)
    let body = Data("LNRT".utf8) + payload
    let block = Data([2]) + bigEndian32(body.count).suffix(3) + body // type 2 = APPLICATION
    data.insert(contentsOf: block, at: 42)
    let path = try writeTempFile(data, ext: "flac")
    defer { try? FileManager.default.removeItem(atPath: path) }

    #expect(TagFile.open(path: path)?.values(forKey: "TITLE") == ["Liner Sample"])
    let saved = try setTitleAndReread(path)
    #expect(occurrences(of: body, in: saved) == 1, "APPLICATION block dropped")
}

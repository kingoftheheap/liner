import Foundation
import Testing
@testable import TagKit

// TAG-02 (#95): saving keeps the ID3v2 version a file already has. Some players and car
// stereos read ID3v2.4 badly, so a v2.3 tag must stay v2.3. MP3, WAV, AIFF and DSF carry
// ID3v2.

/// An ID3v2 tag of the given major version (3 or 4) holding one title. v2.3 frame sizes are
/// plain 32-bit and v2.4 sizes are syncsafe; both read the same below 128.
private func id3Tag(version: UInt8) -> Data {
    let title = Data([0]) + Data("Old Title".utf8)
    let frame = Data("TIT2".utf8) + Data([0, 0, 0, UInt8(title.count), 0, 0]) + title
    return Data("ID3".utf8) + Data([version, 0, 0, 0, 0, 0, UInt8(frame.count)]) + frame
}

private func uint32(_ value: Int, bigEndian: Bool) -> Data {
    let bytes = [24, 16, 8, 0].map { UInt8(value >> $0 & 0xFF) }
    return Data(bigEndian ? bytes : bytes.reversed())
}

/// A copy of the fixture with an ID3v2 tag of `version`: at the front of an MP3 (replacing
/// the fixture's own), as an extra chunk at the end of a WAV or AIFF file, or at the end of an
/// untagged DSF file.
func fileWithID3(_ ext: String, version: UInt8) throws -> String {
    let fixture = ext == "dsf" ? "untagged.dsf" : "sample.\(ext)"
    let sample = try Data(contentsOf: Fixtures.directory.appendingPathComponent(fixture))
    let tag = id3Tag(version: version)
    var data: Data
    switch ext {
    case "dsf":
        // The DSD chunk holds the file size at offset 12 and the tag's offset at 20, both
        // 64-bit little-endian.
        func uint64(_ value: Int) -> Data {
            Data((0 ..< 8).map { UInt8(value >> ($0 * 8) & 0xFF) })
        }
        data = sample + tag
        data.replaceSubrange(12 ..< 20, with: uint64(data.count))
        data.replaceSubrange(20 ..< 28, with: uint64(sample.count))
    case "mp3":
        let size = sample[6 ..< 10].reduce(0) { $0 << 7 | Int($1 & 0x7F) }
        data = tag + sample[(10 + size)...]
    default:
        // RIFF (WAV) sizes are little-endian, IFF (AIFF) sizes big-endian. Chunks are padded
        // to an even length, and the size at offset 4 covers everything after it.
        let bigEndian = ext == "aiff"
        let id = bigEndian ? "ID3 " : "id3 "
        data = sample + Data(id.utf8) + uint32(tag.count, bigEndian: bigEndian) + tag
        if tag.count % 2 == 1 {
            data.append(0)
        }
        data.replaceSubrange(4 ..< 8, with: uint32(data.count - 8, bigEndian: bigEndian))
    }
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(UUID().uuidString)-v2\(version).\(ext)")
    try data.write(to: url)
    return url.path
}

/// The major version of the first ID3v2 tag in the file.
private func id3MajorVersion(_ path: String) throws -> UInt8? {
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    guard let range = data.range(of: Data("ID3".utf8) + Data([3])) ?? data
        .range(of: Data("ID3".utf8) + Data([4])) else { return nil }
    return data[range.upperBound - 1]
}

/// The text encoding byte of every text frame (T…) in the file's first ID3v2.3 tag, by
/// frame id. v2.3 frame sizes are plain 32-bit; TagLib writes no extended header.
private func id3v23TextEncodings(_ path: String) throws -> [String: UInt8] {
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    let start = try #require(data.range(of: Data("ID3".utf8) + Data([3]))).lowerBound
    let tagSize = data[start + 6 ..< start + 10].reduce(0) { $0 << 7 | Int($1 & 0x7F) }
    var offset = start + 10
    var encodings: [String: UInt8] = [:]
    while offset + 10 < start + 10 + tagSize, data[offset] != 0 {
        let id = String(decoding: data[offset ..< offset + 4], as: UTF8.self)
        let size = data[offset + 4 ..< offset + 8].reduce(0) { $0 << 8 | Int($1) }
        if id.hasPrefix("T"), size > 0 {
            encodings[id] = data[offset + 10]
        }
        offset += 10 + size
    }
    return encodings
}

@Test(arguments: ["mp3", "wav", "aiff", "dsf"], [UInt8(3), 4])
func savingKeepsTheID3v2Version(ext: String, version: UInt8) throws {
    let path = try fileWithID3(ext, version: version)
    defer { try? FileManager.default.removeItem(atPath: path) }
    #expect(TagFile.open(path: path)?.values(forKey: "TITLE") == ["Old Title"])

    try TagWriter.update(path: path, backup: nil) {
        $0.setValues(["Ünïcödé Title"], forKey: "TITLE")
    }

    #expect(try id3MajorVersion(path) == version, "\(ext) v2.\(version)")
    #expect(TagFile.open(path: path)?.values(forKey: "TITLE") == ["Ünïcödé Title"])
    // ID3v2.3 allows only Latin-1 (0) and UTF-16 (1) text; UTF-8 (3) is 2.4 only, and
    // players that follow 2.3 would show it garbled.
    if version == 3 {
        let encodings = try id3v23TextEncodings(path)
        #expect(encodings["TIT2"] != nil, "\(ext): no title frame found")
        #expect(encodings.values.allSatisfy { $0 <= 1 }, "\(ext): \(encodings)")
    }
}

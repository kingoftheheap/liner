import Foundation
import Testing
@testable import MetaCore

// #39: a Saved Edit's Import Cover file name reaches only a plain file next to the audio
// file, and only a regular, image-sized file is read.

private let audio = URL(fileURLWithPath: "/Music/Album/01.mp3")

@Test func coverNameMustBeAPlainFileInTheSameFolder() {
    #expect(CoverImport.location(of: "cover.jpg", nextTo: audio)?.path == "/Music/Album/cover.jpg")
    #expect(CoverImport.location(of: "Front Cover.PNG", nextTo: audio)?.path
        == "/Music/Album/Front Cover.PNG")
    for bad in ["", ".", "..", "../cover.jpg", "../../../../../../dev/zero", "/dev/zero",
                "art/cover.jpg", "cover\0.jpg"]
    {
        #expect(CoverImport.location(of: bad, nextTo: audio) == nil, "\(bad)")
    }
}

@Test func coverReadTakesOnlyARegularFileWithinTheLimit() throws {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("CoverImportTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    let small = folder.appendingPathComponent("cover.jpg")
    try Data(repeating: 1, count: 100).write(to: small)
    #expect(CoverImport.read(small, maxBytes: 100)?.count == 100)
    #expect(CoverImport.read(small, maxBytes: 99) == nil) // over the limit

    let link = folder.appendingPathComponent("link.jpg")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: small)
    #expect(CoverImport.read(link) == nil)

    #expect(CoverImport.read(folder) == nil) // a folder
    #expect(CoverImport.read(URL(fileURLWithPath: "/dev/zero")) == nil) // a device
    #expect(CoverImport.read(folder.appendingPathComponent("missing.jpg")) == nil)
}

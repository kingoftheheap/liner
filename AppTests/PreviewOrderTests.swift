import Foundation
import Testing
@testable import Liner
@testable import TagSources

// #106: the Get Tags preview lists files in the file list's order, not the release's
// track order, so files with names that don't follow the album don't look shuffled.

private func pair(_ name: String, _ position: Int) -> MatchPair {
    MatchPair(
        fileURL: URL(fileURLWithPath: "/m/\(name)"),
        track: SourceTrack(position: position, title: "T\(position)", artist: nil, discNumber: 1),
        confidence: 1.0, fits: nil
    )
}

@MainActor
@Test func previewRowsFollowTheFileListOrder() {
    let pairs = [pair("c.mp3", 1), pair("a.mp3", 2), pair("b.mp3", 3)]
    let list = ["a.mp3", "b.mp3", "c.mp3"].map { URL(fileURLWithPath: "/m/\($0)") }
    #expect(TagSourceSheet.inListOrder(pairs, list: list).map(\.fileURL.lastPathComponent)
        == ["a.mp3", "b.mp3", "c.mp3"])
}

@MainActor
@Test func previewRowsNotInTheListKeepTheirOrderAtTheEnd() {
    let pairs = [pair("z.mp3", 1), pair("b.mp3", 2), pair("y.mp3", 3)]
    let list = [URL(fileURLWithPath: "/m/b.mp3")]
    #expect(TagSourceSheet.inListOrder(pairs, list: list).map(\.fileURL.lastPathComponent)
        == ["b.mp3", "z.mp3", "y.mp3"])
}

@MainActor
@Test func unmatchedFilesFollowTheFileListOrder() {
    let files = ["c.mp3", "a.mp3"].map { URL(fileURLWithPath: "/m/\($0)") }
    let list = ["a.mp3", "b.mp3", "c.mp3"].map { URL(fileURLWithPath: "/m/\($0)") }
    #expect(TagSourceSheet.inListOrder(files, list: list).map(\.lastPathComponent)
        == ["a.mp3", "c.mp3"])
}

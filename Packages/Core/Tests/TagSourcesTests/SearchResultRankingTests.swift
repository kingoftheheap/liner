import Foundation
import Testing
@testable import TagSources

// Search results with as many tracks as the open files are marked and listed first, so the
// edition that fits the files is easy to find.

@Test func resultsWithTheFilesTrackCountComeFirstInSourceOrder() {
    let results = [result("deluxe", 15), result("standard", 12), result("unknown", nil),
                   result("reissue", 12)]
    let ranked = SourceSearchResult.matchingFileCountFirst(results, fileCount: 12)

    #expect(ranked.map(\.id) == ["standard", "reissue", "deluxe", "unknown"])
}

@Test func onlyAnEqualTrackCountMatchesTheFiles() {
    #expect(result("a", 12).matchesFileCount(12))
    #expect(!result("a", 13).matchesFileCount(12))
    #expect(!result("a", nil).matchesFileCount(12))
    #expect(!result("a", 0).matchesFileCount(0))
}

@Test func withNoFilesTheOrderIsUnchanged() {
    let results = [result("a", 3), result("b", 0), result("c", nil)]

    #expect(SourceSearchResult.matchingFileCountFirst(results, fileCount: 0) == results)
}

private func result(_ id: String, _ trackCount: Int?) -> SourceSearchResult {
    SourceSearchResult(id: id, title: "Album", artist: "Artist", date: nil, trackCount: trackCount)
}

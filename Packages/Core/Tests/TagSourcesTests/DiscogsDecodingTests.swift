import Foundation
import Testing
@testable import TagSources

private func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)"))
}

@Test func decodesDiscogsSearch() throws {
    let results = try DiscogsResponse.searchResults(from: fixture("discogs-search.json"))
    #expect(results.count == 2)
    #expect(results[0].artist == "Rick Astley") // split on first " - "
    #expect(results[0].title == "Whenever You Need Somebody")
    #expect(results[0].date == "1987")
    #expect(results[1].artist == "Adele")
}

@Test func decodesDiscogsRelease() throws {
    let release = try DiscogsResponse.release(from: fixture("discogs-release.json"))
    #expect(release.artist == "Rick Astley")
    #expect(release.title == "Whenever You Need Somebody")
    #expect(release.date == "1987")
    #expect(release.tracks.count == 3) // heading skipped
    #expect(release.tracks[0].position == 1) // sequential over kept tracks
    #expect(release.tracks[0].title == "Never Gonna Give You Up")
    #expect(release.coverArtAvailable) // has images
}

@Test func extractsDiscogsCoverURL() throws {
    let url = try DiscogsResponse.coverURL(from: fixture("discogs-release.json"))
    #expect(url?.absoluteString == "https://i.discogs.com/primary.jpg") // first image
    #expect(DiscogsResponse.coverURL(from: Data("{}".utf8)) == nil) // no images → nil
}

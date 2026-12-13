import Foundation
import Testing
@testable import TagSources

private func fixture(_ name: String) throws -> Data {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)")
    return try Data(contentsOf: url)
}

@Test func decodesSearchResults() throws {
    let results = try MusicBrainzResponse.searchResults(from: fixture("mb-search.json"))
    #expect(results.count == 2)
    #expect(results[0].artist.isEmpty == false)
    #expect(results[0].trackCount != nil)
}

@Test func decodesReleaseWithTracks() throws {
    let release = try MusicBrainzResponse.release(from: fixture("mb-release.json"))
    #expect(release.tracks.count == 3)
    #expect(release.tracks[0].position == 1)
    #expect(release.tracks[0].discNumber == 1) // 1-based medium index, not JSON position
    #expect(release.coverArtAvailable)
    #expect(release.artist.isEmpty == false)
}

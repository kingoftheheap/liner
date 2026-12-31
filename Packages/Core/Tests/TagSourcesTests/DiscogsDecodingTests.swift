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

/// #92: Discogs numbers a multi-disc release "1-1" … "2-2"; each disc's tracks are
/// numbered from 1 within it, as MusicBrainz does, and a "CD2-1" prefix still gives disc 2.
@Test func decodesDiscogsDiscPositions() throws {
    let json = Data("""
    {"id": 1, "title": "T", "artists": [{"name": "A"}], "tracklist": [
      {"position": "1-1", "title": "Alpha", "type_": "track"},
      {"position": "1-2", "title": "Bravo", "type_": "track"},
      {"position": "", "title": "Disc Two", "type_": "heading"},
      {"position": "2-1", "title": "Charlie", "type_": "track"},
      {"position": "CD2-2", "title": "Delta", "type_": "track"}
    ]}
    """.utf8)
    let tracks = try DiscogsResponse.release(from: json).tracks
    #expect(tracks.map(\.discNumber) == [1, 1, 2, 2])
    #expect(tracks.map(\.position) == [1, 2, 1, 2])
}

/// #99: classical releases list a work as an `index` entry holding its movements in
/// `sub_tracks`. Each movement is a track, titled "Work: Movement", so later files
/// don't shift; a `track` with sub-tracks stays one track.
@Test func decodesDiscogsIndexSubTracks() throws {
    let json = Data("""
    {"id": 1, "title": "T", "artists": [{"name": "A"}], "tracklist": [
      {"position": "1", "title": "Overture", "type_": "track"},
      {"position": "", "title": "Symphony No. 5", "type_": "index", "sub_tracks": [
        {"position": "2", "title": "Allegro", "type_": "track"},
        {"position": "3", "title": "Andante", "type_": "track"}
      ]},
      {"position": "4", "title": "Medley", "type_": "track", "sub_tracks": [
        {"position": "4a", "title": "Part A", "type_": "track"},
        {"position": "4b", "title": "Part B", "type_": "track"}
      ]},
      {"position": "5", "title": "Finale", "type_": "track"}
    ]}
    """.utf8)
    let tracks = try DiscogsResponse.release(from: json).tracks
    #expect(tracks.map(\.title) == [
        "Overture", "Symphony No. 5: Allegro", "Symphony No. 5: Andante", "Medley", "Finale",
    ])
    #expect(tracks.map(\.position) == [1, 2, 3, 4, 5])
}

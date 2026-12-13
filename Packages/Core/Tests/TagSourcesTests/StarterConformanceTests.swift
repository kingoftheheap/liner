import Foundation
import Testing
@testable import TagSources

/// Runs the two shipped `StarterDefinitions` through `CustomTagSource` against real response
/// bodies captured from the live iTunes Search and Deezer APIs (M7c, SRC-03, Task 6b Part C).
/// `SourceDefinitionValidator` only checks a definition's structure, not whether its field
/// paths actually resolve against a real response — these tests are what turn "the starters
/// are structurally valid" into "the starters work," without a live network call.
private func fixture(_ name: String) throws -> Data {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)")
    return try Data(contentsOf: url)
}

private func pngBytes() -> Data {
    Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(repeating: 0, count: 16)
}

private func starter(_ id: String) throws -> SourceDefinition {
    try #require(StarterDefinitions.all.first { $0.id == id })
}

// MARK: - iTunes

/// `itunes-release.json` is a real, trimmed `GET /lookup?id=617154241&entity=song` response for
/// Daft Punk's "Random Access Memories": index 0 is the album/collection element (real data,
/// `wrapperType: "collection"`), indices 1-3 are the first three real tracks. Every track field
/// below is the actual value from Apple's API, not a hand-written stand-in.
@Test func iTunesStarterProducesExactRelease() async throws {
    let definition = try starter("itunes-search")
    let mock = try MockHTTP(routes: [
        "/lookup?": (fixture("itunes-release.json"), 200),
        "is1-ssl.mzstatic.com": (pngBytes(), 200),
    ])
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { nil }, rateLimiter: RateLimiter(interval: 0)
    )

    let release = try await source.release("617154241")

    #expect(release.title == "Random Access Memories")
    #expect(release.artist == "Daft Punk")
    #expect(release.date == "2013-05-17")
    // 3 tracks, not 4: resultsFilter discarded the wrapperType: "collection" album header at
    // index 0, so it never becomes a phantom fourth "track".
    #expect(release.tracks.count == 3)
    #expect(release.tracks[0].position == 1)
    #expect(release.tracks[0].title == "Give Life Back to Music")
    #expect(release.tracks[0].artist == "Daft Punk")
    #expect(release.tracks[0].discNumber == 1)
    #expect(release.tracks[1].position == 2)
    #expect(release.tracks[1].title == "The Game of Love")
    #expect(release.tracks[2].position == 3)
    #expect(release.tracks[2].title == "Giorgio by Moroder")
    #expect(release.coverArtAvailable == true)

    let cover = try await source.coverArt(releaseID: "617154241")
    #expect(cover != nil)
    let requested = try #require(await mock.lastURL)
    // The cover transform rewrites the 100x100 thumbnail path to 600x600, on the same host —
    // this is the exact URL the app would fetch, not just "some URL under mzstatic.com".
    #expect(
        requested.absoluteString ==
            "https://is1-ssl.mzstatic.com/image/thumb/Music115/v4/e8/43/5f/e8435ffa-b6b9-b171-40ab-4ff3959ab661/886443919266.jpg/600x600bb.jpg"
    )
}

@Test func iTunesStarterSearchProducesExactResults() async throws {
    let definition = try starter("itunes-search")
    let mock = try MockHTTP(routes: ["/search?": (fixture("itunes-search.json"), 200)])
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { nil }, rateLimiter: RateLimiter(interval: 0)
    )

    let results = try await source.search("daft punk")

    #expect(results.count == 2)
    #expect(results[0].id == "617154241")
    #expect(results[0].title == "Random Access Memories")
    #expect(results[0].artist == "Daft Punk")
    #expect(results[0].date == "2013-05-17")
    #expect(results[0].trackCount == 14)
    #expect(results[1].id == "697194953")
    #expect(results[1].title == "Discovery")
}

// MARK: - Deezer

/// `deezer-release.json` is a real, trimmed `GET /album/302127` response for Daft Punk's
/// "Discovery". Deezer's album endpoint nests tracks under `tracks.data[]` with no album-header
/// mixing (unlike iTunes), so `resultsFilter` isn't needed here — this exercises the plain
/// happy path with real data instead.
@Test func deezerStarterProducesExactRelease() async throws {
    let definition = try starter("deezer")
    let mock = try MockHTTP(routes: [
        "/album/": (fixture("deezer-release.json"), 200),
        "cdn-images.dzcdn.net": (pngBytes(), 200),
    ])
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { nil }, rateLimiter: RateLimiter(interval: 0)
    )

    let release = try await source.release("302127")

    #expect(release.title == "Discovery")
    #expect(release.artist == "Daft Punk")
    #expect(release.date == "2001-03-07")
    #expect(release.tracks.count == 4)
    #expect(release.tracks[0].title == "One More Time")
    #expect(release.tracks[0].artist == "Daft Punk")
    #expect(release.tracks[1].title == "Aerodynamic")
    #expect(release.tracks[2].title == "Digital Love")
    #expect(release.tracks[3].title == "Harder, Better, Faster, Stronger")
    // FINDING (see the doc comment on `StarterDefinitions.deezer()` and task-6b-report.md):
    // Deezer's `/album/{id}` response nests tracks under `tracks.data[]` with no
    // `track_position`/`disk_number` key at all (confirmed live) — those exist only on the
    // separate `/album/{id}/tracks` endpoint, which this single-request runtime never calls.
    // So the starter has no `track.position`/`track.disc` mapping; both always come from
    // `CustomTagSource`'s sequential-index / disc-1 fallback, never a real per-track value.
    // Positions read correctly here only because this fixture album is single-disc and
    // already in track order; every track would report disc 1 even on a multi-disc release.
    #expect(release.tracks[0].position == 1) // fallback (no track.position mapping)
    #expect(release.tracks[0].discNumber == 1) // fallback default (no track.disc mapping)
    #expect(release.coverArtAvailable == true)

    let cover = try await source.coverArt(releaseID: "302127")
    #expect(cover != nil)
    let requested = try #require(await mock.lastURL)
    // No transform on the Deezer cover (cover_xl is already the largest size Deezer serves),
    // so the fetched URL is exactly the response's cover_xl value, untouched.
    #expect(
        requested.absoluteString ==
            "https://cdn-images.dzcdn.net/images/cover/5718f7c81c27e0b2417e2a4c45224f8a/1000x1000-000000-80-0-0.jpg"
    )
}

@Test func deezerStarterSearchProducesExactResults() async throws {
    let definition = try starter("deezer")
    let mock = try MockHTTP(routes: ["/search/album?": (fixture("deezer-search.json"), 200)])
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { nil }, rateLimiter: RateLimiter(interval: 0)
    )

    let results = try await source.search("daft punk")

    #expect(results.count == 2)
    #expect(results[0].id == "302127")
    #expect(results[0].title == "Discovery")
    #expect(results[0].artist == "Daft Punk")
    #expect(results[0].trackCount == 14)
    #expect(results[1].id == "6575789")
    #expect(results[1].title == "Random Access Memories")
}

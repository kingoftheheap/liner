import Foundation
import Testing
@testable import TagSources

private func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)"))
}

@Test func discogsSearchSetsTokenAndUserAgent() async throws {
    let mock = try MockHTTP(routes: ["/database/search": (fixture("discogs-search.json"), 200)])
    let source = DiscogsSource(
        client: mock,
        token: { "TESTTOKEN" },
        rateLimiter: RateLimiter(interval: 0)
    )
    let results = try await source.search("rick astley")
    #expect(results.count == 2)
    #expect(await mock.lastAuthorization == "Discogs token=TESTTOKEN")
    #expect(await mock.lastUserAgent?.contains("Liner/") == true)
}

@Test func discogsReleaseDecodes() async throws {
    let mock = try MockHTTP(routes: ["/releases/": (fixture("discogs-release.json"), 200)])
    let source = DiscogsSource(client: mock, token: { nil }, rateLimiter: RateLimiter(interval: 0))
    let release = try await source.release("249504")
    #expect(release.tracks.count == 3)
    #expect(await mock.lastAuthorization == nil) // no header when no token
}

@Test func discogsCoverArtFetchesImageURL() async throws {
    let mock = try MockHTTP(routes: [
        "/releases/": (fixture("discogs-release.json"), 200),
        "i.discogs.com": (fixture("discogs-release.json"), 200),
    ])
    let source = DiscogsSource(client: mock, token: { nil }, rateLimiter: RateLimiter(interval: 0))
    let cover = try await source.coverArt(releaseID: "249504")
    #expect(cover != nil)
}

/// Discogs's CDN URLs go stale, so a 404 on the image fetch is a real,
/// expected outcome — not a server error. `coverArt` should treat it the same
/// way `MusicBrainzSource.coverArt` treats a missing cover: return nil rather
/// than throwing (consistency across sources, per SRC-05).
@Test func discogsCoverArtReturnsNilOn404() async throws {
    let mock = try MockHTTP(routes: [
        "/releases/": (fixture("discogs-release.json"), 200),
        "i.discogs.com": (Data(), 404),
    ])
    let source = DiscogsSource(client: mock, token: { nil }, rateLimiter: RateLimiter(interval: 0))
    let cover = try await source.coverArt(releaseID: "249504")
    #expect(cover == nil)
}

/// The Discogs token is only needed for authenticated API calls, not the
/// image CDN — sending it there is an unnecessary credential exposure.
@Test func discogsDoesNotSendTokenToImageCDN() async throws {
    let mock = try MockHTTP(routes: [
        "/database/search": (fixture("discogs-search.json"), 200),
        "/releases/": (fixture("discogs-release.json"), 200),
        "i.discogs.com": (fixture("discogs-release.json"), 200),
    ])
    let source = DiscogsSource(
        client: mock,
        token: { "TESTTOKEN" },
        rateLimiter: RateLimiter(interval: 0)
    )
    _ = try await source.search("rick astley")
    _ = try await source.release("249504")
    _ = try await source.coverArt(releaseID: "249504")

    let searchAuth = await (mock.authorizationsByRoute["/database/search"]) ?? nil
    let releaseAuth = await (mock.authorizationsByRoute["/releases/"]) ?? nil
    let imageAuth = await (mock.authorizationsByRoute["i.discogs.com"]) ?? nil
    #expect(searchAuth == "Discogs token=TESTTOKEN")
    #expect(releaseAuth == "Discogs token=TESTTOKEN")
    #expect(imageAuth == nil)
}

@Test func discogsMapsStatusErrors() async {
    let unauthorized = DiscogsSource(
        client: MockHTTP(routes: ["/database/search": (Data(), 401)]),
        token: { "bad" }, rateLimiter: RateLimiter(interval: 0)
    )
    await #expect(throws: SourceError.http(401)) { _ = try await unauthorized.search("x") }
    let limited = DiscogsSource(
        client: MockHTTP(routes: ["/database/search": (Data(), 429)]),
        token: { "t" }, rateLimiter: RateLimiter(interval: 0)
    )
    await #expect(throws: SourceError.rateLimited) { _ = try await limited.search("x") }
}

/// A query containing `&` must be percent-encoded so it doesn't start a new
/// query parameter and truncate the search server-side.
@Test func discogsSearchEscapesAmpersandInQuery() async throws {
    let mock = try MockHTTP(routes: ["/database/search": (fixture("discogs-search.json"), 200)])
    let source = DiscogsSource(client: mock, token: { nil }, rateLimiter: RateLimiter(interval: 0))
    _ = try await source.search("Simon & Garfunkel")
    let requested = await mock.lastURL
    let components = try #require(requested.flatMap { URLComponents(
        url: $0,
        resolvingAgainstBaseURL: false
    ) })
    let queryValue = try #require(components.queryItems?.first(where: { $0.name == "q" })?.value)
    #expect(queryValue == "Simon & Garfunkel")
    let raw = try #require(requested?.absoluteString)
    let ampersandCount = raw.count(where: { $0 == "&" })
    #expect(ampersandCount == 2) // separators between q=..., type=release, per_page=25
}

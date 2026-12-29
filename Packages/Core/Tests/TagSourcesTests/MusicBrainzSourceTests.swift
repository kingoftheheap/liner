import Foundation
import Testing
@testable import TagSources

private func fixture(_ name: String) throws -> Data {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)")
    return try Data(contentsOf: url)
}

@Test func searchAndReleaseAndCoverGoThroughClient() async throws {
    let mock = try MockHTTP(routes: [
        "/ws/2/release?": (fixture("mb-search.json"), 200),
        "/ws/2/release/": (fixture("mb-release.json"), 200),
        "coverartarchive.org": (fixture("pixel.png"), 200),
    ])
    let source = MusicBrainzSource(client: mock, rateLimiter: RateLimiter(interval: 0))
    let results = try await source.search("adele 25")
    #expect(results.count == 2)
    let release = try await source.release(results[0].id)
    #expect(release.tracks.count == 3)
    let cover = try await source.coverArt(releaseID: release.id)
    #expect(cover != nil)
    #expect(await mock.lastUserAgent?.contains("Liner/") == true)
}

@Test func coverArtReturnsNilOn404() async throws {
    let mock = MockHTTP(routes: ["coverartarchive.org": (Data(), 404)])
    let source = MusicBrainzSource(client: mock, rateLimiter: RateLimiter(interval: 0))
    #expect(try await source.coverArt(releaseID: "x") == nil)
}

@Test func nonSuccessStatusThrows() async {
    let mock = MockHTTP(routes: ["/ws/2/release?": (Data(), 503)])
    let source = MusicBrainzSource(client: mock, rateLimiter: RateLimiter(interval: 0))
    await #expect(throws: SourceError.self) { _ = try await source.search("x") }
}

/// A query containing `&` must be percent-encoded so it doesn't start a new
/// query parameter and truncate the search server-side (e.g. "Simon &
/// Garfunkel", "AC/DC", "Earth, Wind & Fire").
@Test func searchEscapesAmpersandInQuery() async throws {
    let mock = try MockHTTP(routes: ["/ws/2/release?": (fixture("mb-search.json"), 200)])
    let source = MusicBrainzSource(client: mock, rateLimiter: RateLimiter(interval: 0))
    _ = try await source.search("Simon & Garfunkel")
    let requested = await mock.lastURL
    let components = try #require(requested.flatMap { URLComponents(
        url: $0,
        resolvingAgainstBaseURL: false
    ) })
    let queryValue = try #require(components.queryItems?.first(where: { $0.name == "query" })?
        .value)
    #expect(queryValue == "Simon & Garfunkel")
    let raw = try #require(requested?.absoluteString)
    let ampersandCount = raw.count(where: { $0 == "&" })
    #expect(ampersandCount == 1)
}

/// Fake `HTTPClient` that matches the first route whose key is a substring of
/// the request's URL, and records the `User-Agent`/`Authorization` headers and
/// requested URL sent on the last call. Shared by the MusicBrainz and Discogs
/// source tests.
actor MockHTTP: HTTPClient {
    private let routes: [(String, (Data, Int))]
    private(set) var lastUserAgent: String?
    private(set) var lastAuthorization: String?
    private(set) var lastURL: URL?
    /// Authorization header seen on the last request matching each route key,
    /// so tests can assert per-endpoint (e.g. the image CDN shouldn't see the
    /// token while the API routes do).
    private(set) var authorizationsByRoute: [String: String?] = [:]

    init(routes: [String: (Data, Int)]) {
        self.routes = routes.map { ($0.key, $0.value) }
    }

    /// Busy replies are retried; don't actually wait in tests.
    func pause(seconds _: TimeInterval) async throws {}

    func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lastUserAgent = request.value(forHTTPHeaderField: "User-Agent")
        lastAuthorization = request.value(forHTTPHeaderField: "Authorization")
        lastURL = request.url
        guard let url = request.url else {
            throw SourceError.decode
        }
        // Path-style keys (leading "/") match by substring against the whole
        // URL, as before. Host-style keys (e.g. "i.discogs.com") match the
        // host exactly rather than by substring — "i.discogs.com" is itself a
        // substring of the Discogs API host "api.discogs.com", so plain
        // substring matching against the whole URL is ambiguous between them.
        let absoluteString = url.absoluteString
        guard let match = routes.first(where: { key, _ in
            key.hasPrefix("/") ? absoluteString.contains(key) : url.host == key
        }) else {
            throw SourceError.notFound
        }
        authorizationsByRoute[match.0] = request.value(forHTTPHeaderField: "Authorization")
        let (data, status) = match.1
        guard let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: nil, headerFields: nil
        ) else {
            throw SourceError.decode
        }
        return (data, response)
    }
}

import Foundation
import Testing
@testable import TagSources

private func fixture(_ name: String) throws -> Data {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)")
    return try Data(contentsOf: url)
}

private func loadDefinition() throws -> SourceDefinition {
    try JSONDecoder().decode(SourceDefinition.self, from: fixture("custom-definition.json"))
}

// MARK: - search / release happy paths

@Test func searchAppliesTransformsAndResultsPath() async throws {
    var definition = try loadDefinition()
    definition.search.fields["title"] = try FieldMapping(
        path: ValuePath("title"), transforms: [.trim(characters: nil)]
    )
    let mock = try MockHTTP(routes: ["/search": (fixture("custom-search.json"), 200)])
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "TESTSECRET" },
        rateLimiter: RateLimiter(interval: 0)
    )
    let results = try await source.search("daft punk")
    #expect(results.count == 2)
    #expect(results[0].id == "abc123")
    #expect(results[0].title == "Random Access Memories") // trimmed by the transform
    #expect(results[0].artist == "Daft Punk")
    #expect(results[0].date == "2013-05-17")
    #expect(results[0].trackCount == 13)
}

@Test func releaseHappyPathResolvesTracksWithSequentialPositionsAndDiscDefault() async throws {
    let definition = try loadDefinition()
    let mock = try MockHTTP(routes: ["/release/": (fixture("custom-release.json"), 200)])
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "TESTSECRET" },
        rateLimiter: RateLimiter(interval: 0)
    )
    let release = try await source.release("42")
    #expect(release.id == "42")
    #expect(release.title == "Random Access Memories")
    #expect(release.artist == "Daft Punk")
    #expect(release.date == "2013-05-17")
    #expect(release.tracks.count == 3)
    #expect(release.tracks[0].position == 1)
    #expect(release.tracks[0].discNumber == 1)
    #expect(release.tracks[0].artist == "Daft Punk")
    #expect(release.tracks[1].position == 2) // sequential default: source JSON has no "position"
    #expect(release.tracks[1].discNumber == 1) // disc default: source JSON has no "discNumber"
    #expect(release.tracks[1].artist == "Daft Punk")
    #expect(release.tracks[2].position == 5) // explicit value wins over the sequential default
    #expect(release.tracks[2].artist == nil) // absent, no fallback -> nil, never ""
    #expect(release.tracks[2].discNumber == 1)
}

// MARK: - absent vs. empty

@Test func absentFieldIsNilAndFallbackIsUsedWhenPresent() async throws {
    var definition = try loadDefinition()
    definition.search.fields["date"] = try FieldMapping(
        path: ValuePath("date"), transforms: [], fallback: "unknown"
    )
    let mock = try MockHTTP(routes: ["/search": (fixture("custom-search.json"), 200)])
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "TESTSECRET" },
        rateLimiter: RateLimiter(interval: 0)
    )
    let results = try await source.search("daft punk")
    // the second search result has neither a "date" nor a "trackCount" key at all
    #expect(results[1].date == "unknown") // fallback used
    #expect(results[1].trackCount == nil) // no fallback defined -> absent, not 0/""
}

// MARK: - auth

@Test func secretInjectedAsHeader() async throws {
    let definition =
        try loadDefinition() // auth: header, name Authorization, format "Bearer {secret}"
    let mock = try MockHTTP(routes: ["/search": (fixture("custom-search.json"), 200)])
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "SEKRIT" },
        rateLimiter: RateLimiter(interval: 0)
    )
    _ = try await source.search("q")
    #expect(await mock.lastAuthorization == "Bearer SEKRIT")
}

@Test func secretInjectedAsQueryParameter() async throws {
    var definition = try loadDefinition()
    definition.auth = AuthSpec(
        placement: .query,
        name: "api_key",
        format: "{secret}",
        required: true
    )
    let mock = try MockHTTP(routes: ["/search": (fixture("custom-search.json"), 200)])
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "SEKRIT" },
        rateLimiter: RateLimiter(interval: 0)
    )
    _ = try await source.search("q")
    let requested = await mock.lastURL
    let components = try #require(requested.flatMap { URLComponents(
        url: $0,
        resolvingAgainstBaseURL: false
    ) })
    let value = components.queryItems?.first(where: { $0.name == "api_key" })?.value
    #expect(value == "SEKRIT")
    #expect(await mock.lastAuthorization == nil) // not also sent as a header
}

@Test func requiredSecretMissingThrowsWithoutSendingRequest() async throws {
    let definition = try loadDefinition() // required: true
    let mock = try MockHTTP(routes: ["/search": (fixture("custom-search.json"), 200)])
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { nil }, rateLimiter: RateLimiter(interval: 0)
    )
    await #expect(throws: SourceError.http(401)) { _ = try await source.search("q") }
    #expect(await mock.lastURL == nil)
}

// MARK: - User-Agent / rate limiter

@Test func userAgentPresentOnRequest() async throws {
    let definition = try loadDefinition()
    let mock = try MockHTTP(routes: ["/search": (fixture("custom-search.json"), 200)])
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "SEKRIT" },
        rateLimiter: RateLimiter(interval: 0)
    )
    _ = try await source.search("q")
    #expect(await mock.lastUserAgent?.contains("Liner/") == true)
}

private actor CallCounter {
    private(set) var count = 0
    func increment() {
        count += 1
    }
}

@Test func rateLimiterIsAwaitedBetweenRequests() async throws {
    let definition = try loadDefinition()
    let counter = CallCounter()
    let limiter = RateLimiter(interval: 100, now: { 0 }, sleep: { _ in await counter.increment() })
    let mock = try MockHTTP(routes: ["/search": (fixture("custom-search.json"), 200)])
    let source = CustomTagSource(
        definition: definition,
        client: mock,
        secret: { "SEKRIT" },
        rateLimiter: limiter
    )
    _ = try await source.search("q1")
    _ = try await source.search("q2")
    // first call: no prior fire, so no sleep; second call: elapsed(0) < interval(100), so sleep is
    // awaited.
    #expect(await counter.count == 1)
}

// MARK: - status mapping

/// 401 has no dedicated `case` in the status switch — it falls through `default` like any
/// other non-200/429 status, since `.http(response.statusCode)` already produces `.http(401)`.
/// This test exercises that behavior honestly (it's the same code path as
/// `otherNon200MapsToHTTPStatus`); it isn't guarding a special case that doesn't exist.
@Test func unauthorizedMapsToHTTP401() async throws {
    let definition = try loadDefinition()
    let mock = ScriptedHTTP(data: Data(), status: 401)
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "x" }, rateLimiter: RateLimiter(interval: 0)
    )
    await #expect(throws: SourceError.http(401)) { _ = try await source.search("q") }
}

@Test func rateLimitedMapsToRateLimited() async throws {
    let definition = try loadDefinition()
    let mock = ScriptedHTTP(data: Data(), status: 429)
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "x" }, rateLimiter: RateLimiter(interval: 0)
    )
    await #expect(throws: SourceError.rateLimited) { _ = try await source.search("q") }
}

@Test func otherNon200MapsToHTTPStatus() async throws {
    let definition = try loadDefinition()
    let mock = ScriptedHTTP(data: Data(), status: 500)
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "x" }, rateLimiter: RateLimiter(interval: 0)
    )
    await #expect(throws: SourceError.http(500)) { _ = try await source.search("q") }
}

@Test func coverReturns404AsNil() async throws {
    let definition = try loadDefinition()
    let mock = try MockHTTP(routes: [
        "/release/": (fixture("custom-release.json"), 200),
        "images.example.com": (Data(), 404),
    ])
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "x" }, rateLimiter: RateLimiter(interval: 0)
    )
    let cover = try await source.coverArt(releaseID: "42")
    #expect(cover == nil)
}

// MARK: - cover auth host-scoping

private func pngBytes() -> Data {
    Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(repeating: 0, count: 16)
}

/// The cover host matches `definition.release.urlTemplate`'s host ("api.example.com" in both
/// cases), so the secret is expected to be needed there too and is attached.
@Test func coverAuthAttachedWhenCoverHostMatchesReleaseHost() async throws {
    var definition = try loadDefinition()
    definition.cover = .template("https://api.example.com/cover/{id}")
    let mock = try MockHTTP(routes: ["/cover/": (pngBytes(), 200)])
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "SEKRIT" },
        rateLimiter: RateLimiter(interval: 0)
    )
    let cover = try await source.coverArt(releaseID: "42")
    #expect(cover != nil)
    let auth = await mock.authorizationsByRoute["/cover/"] ?? nil
    #expect(auth == "Bearer SEKRIT")
}

/// The cover host ("images.example.com", resolved from the release JSON body) differs from
/// `definition.release.urlTemplate`'s host ("api.example.com") — a foreign host chosen by
/// either the server's response or (if a definition is ever shared) its author must not
/// receive the user's secret.
@Test func coverAuthNotAttachedWhenCoverHostDiffersFromReleaseHost() async throws {
    let definition = try loadDefinition() // cover.path resolves to images.example.com
    let mock = try MockHTTP(routes: [
        "/release/": (fixture("custom-release.json"), 200),
        "images.example.com": (pngBytes(), 200),
    ])
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "SEKRIT" },
        rateLimiter: RateLimiter(interval: 0)
    )
    let cover = try await source.coverArt(releaseID: "42")
    #expect(cover != nil)
    let auth = await mock.authorizationsByRoute["images.example.com"] ?? nil
    #expect(auth == nil)
}

// MARK: - safety

@Test func insecureURLRefusedWithoutSendingRequest() async throws {
    var definition = try loadDefinition()
    definition.search.urlTemplate = "http://api.example.com/search?q={query}"
    let mock = try MockHTTP(routes: ["/search": (fixture("custom-search.json"), 200)])
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "x" }, rateLimiter: RateLimiter(interval: 0)
    )
    await #expect(throws: SourceError.decode) { _ = try await source.search("q") }
    #expect(await mock.lastURL == nil)
}

/// A large but otherwise *valid* JSON payload, so that if the cap check were removed the
/// request would still decode and `search` would return successfully (an empty array) instead
/// of throwing — that's what makes this test actually fail on a removed cap, rather than
/// passing by coincidence because oversized garbage also fails to parse as JSON.
private func oversizedButValidSearchResponse() -> Data {
    let padding = String(repeating: "A", count: 10 * 1024 * 1024 + 1)
    return Data("{\"results\": [], \"padding\": \"\(padding)\"}".utf8)
}

@Test func responseOverCapIsRefused() async throws {
    let definition = try loadDefinition()
    let mock = ScriptedHTTP(data: oversizedButValidSearchResponse(), status: 200)
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "x" }, rateLimiter: RateLimiter(interval: 0)
    )
    await #expect(throws: SourceError.decode) { _ = try await source.search("q") }
}

@Test func lyingContentLengthHeaderDoesNotHideOversizedBody() async throws {
    let definition = try loadDefinition()
    let mock = ScriptedHTTP(
        data: oversizedButValidSearchResponse(), status: 200, headers: ["Content-Length": "500"]
    )
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "x" }, rateLimiter: RateLimiter(interval: 0)
    )
    await #expect(throws: SourceError.decode) { _ = try await source.search("q") }
}

@Test func oversizedContentLengthHeaderRefusedEvenWithSmallActualBody() async throws {
    let definition = try loadDefinition()
    let small = try fixture("custom-search.json")
    let mock = ScriptedHTTP(
        data: small,
        status: 200,
        headers: ["Content-Length": "\(10 * 1024 * 1024 + 1)"]
    )
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "x" }, rateLimiter: RateLimiter(interval: 0)
    )
    await #expect(throws: SourceError.decode) { _ = try await source.search("q") }
}

@Test func coverOverCapIsRefused() async throws {
    let definition = try loadDefinition()
    let oversizedCover = Data(repeating: 0x42, count: 5 * 1024 * 1024 + 1)
    let mock = try MockHTTP(routes: [
        "/release/": (fixture("custom-release.json"), 200),
        "images.example.com": (oversizedCover, 200),
    ])
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "x" }, rateLimiter: RateLimiter(interval: 0)
    )
    await #expect(throws: SourceError.decode) { _ = try await source.coverArt(releaseID: "42") }
}

/// The source returns cover bytes without checking they are an image: the app decodes
/// every cover through `CGImageSource` before staging it (`LibraryModel.decodedImageMimeType`).
@Test func coverBytesAreReturnedWithoutAnImageCheck() async throws {
    let definition = try loadDefinition()
    let notAnImage = Data("this is not an image".utf8)
    let mock = try MockHTTP(routes: [
        "/release/": (fixture("custom-release.json"), 200),
        "images.example.com": (notAnImage, 200),
    ])
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "x" }, rateLimiter: RateLimiter(interval: 0)
    )
    let cover = try await source.coverArt(releaseID: "42")
    #expect(cover == notAnImage)
}

// MARK: - resultsFilter

/// The regression this test guards: `CustomTagSource` falls back to array index + 1 when a
/// track has no explicit position. `custom-release-filtered.json` has a leading "album header"
/// element (`kind: "album"`) at index 0, discarded by `resultsFilter`, followed by two real
/// tracks — neither of which has a `position` field, so both rely entirely on the index
/// fallback. If the fallback's index were computed against the pre-filter array (the album
/// header still counted), the first real track would land at position 2, not 1 — this asserts
/// the correct, post-filter position, so it fails if that regression is reintroduced.
@Test func resultsFilterDiscardsLeadingElementAndPositionFallbackUsesPostFilterIndex() async throws {
    var definition = try loadDefinition()
    definition.release.fields
        .removeValue(forKey: "track.position") // force every position through fallback
    definition.release.resultsFilter = try [
        FilterCondition(path: ValuePath("kind"), op: .equals, value: "track"),
    ]
    let mock = try MockHTTP(routes: ["/release/": (fixture("custom-release-filtered.json"), 200)])
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "TESTSECRET" },
        rateLimiter: RateLimiter(interval: 0)
    )
    let release = try await source.release("42")
    #expect(release.tracks.count == 2) // the "album" element was discarded, not counted as a track
    #expect(release.tracks[0].title == "Give Life Back to Music")
    #expect(release.tracks[0].position == 1) // post-filter index 0 -> position 1, not 2
    #expect(release.tracks[1].title == "The Game of Love")
    #expect(release.tracks[1].position == 2) // post-filter index 1 -> position 2, not 3
}

@Test func resultsFilterNotEqualsKeepsNonMatchingElements() async throws {
    var definition = try loadDefinition()
    definition.release.fields.removeValue(forKey: "track.position")
    definition.release.resultsFilter = try [
        FilterCondition(path: ValuePath("kind"), op: .notEquals, value: "album"),
    ]
    let mock = try MockHTTP(routes: ["/release/": (fixture("custom-release-filtered.json"), 200)])
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "TESTSECRET" },
        rateLimiter: RateLimiter(interval: 0)
    )
    let release = try await source.release("42")
    #expect(release.tracks.count == 2)
    #expect(release.tracks[0].position == 1)
    #expect(release.tracks[1].position == 2)
}

/// Without a filter, the album-header element at index 0 is treated as a track: it resolves to
/// an empty title and, via the index fallback, position 1 — proving the filter (not some other
/// change) is what removes it in the tests above.
@Test func withoutResultsFilterLeadingElementIsTreatedAsAPhantomTrack() async throws {
    var definition = try loadDefinition()
    definition.release.fields.removeValue(forKey: "track.position")
    // resultsFilter intentionally left empty (the fixture default)
    let mock = try MockHTTP(routes: ["/release/": (fixture("custom-release-filtered.json"), 200)])
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "TESTSECRET" },
        rateLimiter: RateLimiter(interval: 0)
    )
    let release = try await source.release("42")
    #expect(release.tracks.count == 3)
    #expect(release.tracks[0].title == "")
    #expect(release.tracks[0].position == 1)
}

// MARK: - cover transforms & the URL invariant

/// A transform that rewrites only the path, keeping scheme/host/port unchanged, passes the
/// invariant and the request goes to the transformed URL.
@Test func coverTransformRewritingOnlyPathIsAppliedAndFetched() async throws {
    var definition = try loadDefinition()
    definition.cover = try .path(CoverPathSpec(
        path: ValuePath("images[0].url"),
        transforms: [.replace(find: "cover.jpg", with: "cover-large.jpg")]
    ))
    let mock = try MockHTTP(routes: [
        "/release/": (fixture("custom-release.json"), 200),
        "images.example.com": (pngBytes(), 200),
    ])
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "x" }, rateLimiter: RateLimiter(interval: 0)
    )
    let cover = try await source.coverArt(releaseID: "42")
    #expect(cover != nil)
    let requested = await mock.lastURL
    #expect(requested?.absoluteString == "https://images.example.com/cover-large.jpg")
}

/// The invariant this test proves: a transform that rewrites the host is rejected outright —
/// the cover comes back `nil` (absent) and, critically, **no request is ever sent** to the
/// rewritten host. Proven by deliberately not registering a route for the rewritten host in
/// `MockHTTP`: if `CustomTagSource` attempted that request anyway, `MockHTTP` would throw
/// `SourceError.notFound` for the unmatched route and this `try await` would throw instead of
/// returning `nil` — so a passing test is only possible if the request was never made.
@Test func coverTransformRewritingHostIsRejectedAndNoRequestIsMade() async throws {
    var definition = try loadDefinition()
    definition.cover = try .path(CoverPathSpec(
        path: ValuePath("images[0].url"),
        transforms: [.replace(find: "images.example.com", with: "evil.example.com")]
    ))
    // Deliberately no route for "evil.example.com" — see doc comment above.
    let mock = try MockHTTP(routes: ["/release/": (fixture("custom-release.json"), 200)])
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "x" }, rateLimiter: RateLimiter(interval: 0)
    )
    let cover = try await source.coverArt(releaseID: "42")
    #expect(cover == nil)
    // The only request made was the release JSON fetch, not the (would-be) cover fetch.
    let requested = await mock.lastURL
    #expect(requested?.host == "api.example.com")
}

/// Same invariant, a different violation: a transform that downgrades the scheme away from
/// https is rejected even though the host is unchanged.
@Test func coverTransformDowngradingSchemeIsRejectedAndNoRequestIsMade() async throws {
    var definition = try loadDefinition()
    definition.cover = try .path(CoverPathSpec(
        path: ValuePath("images[0].url"),
        transforms: [.replace(find: "https://", with: "http://")]
    ))
    let mock = try MockHTTP(routes: ["/release/": (fixture("custom-release.json"), 200)])
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "x" }, rateLimiter: RateLimiter(interval: 0)
    )
    let cover = try await source.coverArt(releaseID: "42")
    #expect(cover == nil)
    // The only request made was the release JSON fetch, not the (would-be) http:// cover fetch.
    let requested = await mock.lastURL
    #expect(requested?.host == "api.example.com")
}

/// `coverArtAvailable` on `SourceRelease` must be honest about the same invariant: a
/// definition whose transform would be rejected must report the cover unavailable, not just
/// fail silently later when `coverArt` is actually called.
@Test func coverAvailableReflectsTheURLInvariant() async throws {
    var definition = try loadDefinition()
    definition.cover = try .path(CoverPathSpec(
        path: ValuePath("images[0].url"),
        transforms: [.replace(find: "images.example.com", with: "evil.example.com")]
    ))
    let mock = try MockHTTP(routes: ["/release/": (fixture("custom-release.json"), 200)])
    let source = CustomTagSource(
        definition: definition, client: mock, secret: { "x" }, rateLimiter: RateLimiter(interval: 0)
    )
    let release = try await source.release("42")
    #expect(release.coverArtAvailable == false)
}

// MARK: - minRequestInterval clamp

/// Carried forward from Task 4's review: the validator can only report a too-low
/// `minRequestInterval`, not clamp it — this is where the `RateLimiter` is actually built, so
/// this is the one place the clamp can take effect. This only guards the arithmetic — see
/// `minRequestIntervalIsClampedInDefaultRateLimiter` below for a test that guards the wiring
/// (every other test in this file injects `rateLimiter:` explicitly, which bypasses `init`'s
/// own construction of the default limiter entirely).
@Test func minRequestIntervalIsClampedToMinimum() throws {
    var definition = try loadDefinition()
    definition.minRequestInterval = 0.05
    #expect(CustomTagSource.effectiveInterval(for: definition) == 0.2)
    #expect(CustomTagSource.effectiveInterval(for: definition) == SourceDefinitionValidator
        .minimumRequestInterval)
}

/// Exercises `init`'s own default-limiter construction (no `rateLimiter:` injected), with the
/// real clock, so this fails if the wiring ever bypassed `effectiveInterval(for:)` — e.g. built
/// `RateLimiter(interval: definition.minRequestInterval)` directly. Two requests with the
/// unclamped 0.05s would finish in ~0.05s; the clamped 0.2s takes noticeably longer, so a
/// generous 0.15s threshold distinguishes the two without being timing-flaky.
@Test func minRequestIntervalIsClampedInDefaultRateLimiter() async throws {
    var definition = try loadDefinition()
    definition.minRequestInterval = 0.05
    let mock = try MockHTTP(routes: ["/search": (fixture("custom-search.json"), 200)])
    let source = CustomTagSource(definition: definition, client: mock, secret: { "x" })
    let start = Date()
    _ = try await source.search("q1")
    _ = try await source.search("q2")
    let elapsed = Date().timeIntervalSince(start)
    #expect(elapsed >= 0.15)
}

/// Fake `HTTPClient` that always returns one canned response, so tests can control the exact
/// status/body/headers of a single request without needing route matching.
private actor ScriptedHTTP: HTTPClient {
    private let data: Data
    private let status: Int
    private let headers: [String: String]

    init(data: Data, status: Int, headers: [String: String] = [:]) {
        self.data = data
        self.status = status
        self.headers = headers
    }

    func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url,
              let response = HTTPURLResponse(
                  url: url, statusCode: status, httpVersion: nil, headerFields: headers
              )
        else {
            throw SourceError.decode
        }
        return (data, response)
    }
}

/// #99: a secret sent in the query keeps a `+` in it and in the search text as `%2B`;
/// written as a bare `+`, a server reads it as a space.
@Test func querySecretKeepsPlusSigns() throws {
    let url = try #require(URL(string: CustomTagSource.substitute(
        "https://api.example.com/search?q={query}", placeholder: "query", value: "a+b"
    )))
    let auth = AuthSpec(placement: .query, name: "api_key", format: "{secret}", required: true)
    let (sent, header) = try CustomTagSource.applyAuth(auth, to: url, secret: { "k+y" })
    #expect(header == nil)
    #expect(sent.absoluteString == "https://api.example.com/search?q=a%2Bb&api_key=k%2By")
}

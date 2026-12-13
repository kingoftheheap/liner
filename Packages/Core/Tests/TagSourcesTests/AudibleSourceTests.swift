import Foundation
import MetaCore
import Testing
@testable import TagSources

private func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)"))
}

private func source(_ mock: MockHTTP) -> AudibleSource {
    AudibleSource(
        client: mock,
        audibleLimiter: RateLimiter(interval: 0),
        audnexusLimiter: RateLimiter(interval: 0)
    )
}

/// Route keys: `MockHTTP` does not preserve registration order, and
/// "/books/B000000042" is a substring of the chapters URL, so the book
/// request is matched with "/B000000042?region" instead.
private func bookRoutes() throws -> [String: (Data, Int)] {
    try [
        "/chapters": (fixture("audnexus-chapters.json"), 200),
        "/B000000042?region": (fixture("audnexus-book.json"), 200),
    ]
}

@Test func searchMapsProducts() async throws {
    let mock = try MockHTTP(routes: ["/1.0/catalog/products": (fixture("audible-search.json"), 200)])
    let results = try await source(mock).search("sample title")
    let hit = try #require(results.first)
    #expect(hit.id == "B000000042")
    #expect(hit.title == "Sample Title: A Sample Subtitle")
    #expect(hit.artist == "Sam Author")
    #expect(hit.date == "2026-01-15")
    #expect(await mock.lastUserAgent?.hasPrefix("Liner/") == true)
    #expect(await mock.lastURL?.absoluteString.contains("products_sort_by") == false)
}

@Test func searchToleratesMissingOptionalFields() async throws {
    let json = Data(#"{"products":[{"asin":"X1","title":"Bare"}]}"#.utf8)
    let results = try await source(MockHTTP(routes: ["/1.0/catalog/products": (json, 200)]))
        .search("bare")
    #expect(results == [SourceSearchResult(
        id: "X1", title: "Bare", artist: "", date: nil, trackCount: nil
    )])
}

@Test func releaseBuildsChaptersWithDurations() async throws {
    let mock = try MockHTTP(routes: bookRoutes())
    let release = try await source(mock).release("B000000042")
    #expect(release.title == "Sample Title: A Sample Subtitle")
    #expect(release.artist == "Sam Author")
    #expect(release.narrators == ["Sam Author"])
    #expect(release.date == "2026-01-15T00:00:00.000Z")
    #expect(release.isAudiobook)
    #expect(release.durationTrim == DurationTrim(introMs: 3970, outroMs: 4945))
    #expect(release.tracks.count == 27)
    #expect(release.tracks[5].title == "Introduction")
    #expect(release.tracks[5].position == 6)
    #expect(release.tracks.allSatisfy { $0.durationMs != nil && $0.discNumber == 1 })
    #expect(release.coverArtAvailable)
}

/// Live call for an ASIN Audnexus does not have returned HTTP 404 with a JSON
/// error body (`REGION_UNAVAILABLE`); the chapters fixture holds that body.
@Test func releaseWithoutChapterListHasZeroTracks() async throws {
    let mock = try MockHTTP(routes: [
        "/chapters": (fixture("audnexus-chapters-missing.json"), 404),
        "/B000000042?region": (fixture("audnexus-book.json"), 200),
    ])
    let release = try await source(mock).release("B000000042")
    #expect(release.tracks.isEmpty)
    #expect(release.durationTrim == nil)
    #expect(release.title == "Sample Title: A Sample Subtitle")
}

@Test func coverArtFetchesImageURLFromBook() async throws {
    let png = try fixture("pixel.png")
    var routes = try bookRoutes()
    routes["m.media-amazon.com"] = (png, 200)
    let mock = MockHTTP(routes: routes)
    let cover = try await source(mock).coverArt(releaseID: "B000000042")
    #expect(cover == png)
}

@Test func mapsHTTPErrors() async throws {
    let search = "/1.0/catalog/products"
    await #expect(throws: SourceError.rateLimited) {
        _ = try await source(MockHTTP(routes: [search: (Data(), 429)])).search("x")
    }
    await #expect(throws: SourceError.http(500)) {
        _ = try await source(MockHTTP(routes: [search: (Data(), 500)])).search("x")
    }
    await #expect(throws: SourceError.decode) {
        _ = try await source(MockHTTP(routes: [search: (Data("garbage".utf8), 200)])).search("x")
    }
    let bookMock = MockHTTP(routes: ["/B000000042?region": (Data(), 404)])
    await #expect(throws: SourceError.notFound) {
        _ = try await source(bookMock).release("B000000042")
    }
    // Proves the 404 came from the book route, not from an unmatched route.
    #expect(await bookMock.lastURL?.absoluteString.contains("/B000000042?region") == true)
}

@Test func undecodableChaptersBodyThrowsDecode() async throws {
    let book = try fixture("audnexus-book.json")
    await #expect(throws: SourceError.decode) {
        _ = try await source(MockHTTP(routes: [
            "/chapters": (Data("<html>oops</html>".utf8), 200), "/B000000042?region": (book, 200),
        ])).release("B000000042")
    }
    // A valid body without a chapters array is zero tracks, not an error.
    let release = try await source(MockHTTP(routes: [
        "/chapters": (Data("{}".utf8), 200), "/B000000042?region": (book, 200),
    ])).release("B000000042")
    #expect(release.tracks.isEmpty)
}

@Test func chaptersRateLimitAndServerErrorsSurface() async throws {
    let book = try fixture("audnexus-book.json")
    await #expect(throws: SourceError.rateLimited) {
        _ = try await source(MockHTTP(routes: [
            "/chapters": (Data(), 429), "/B000000042?region": (book, 200),
        ])).release("B000000042")
    }
    await #expect(throws: SourceError.http(500)) {
        _ = try await source(MockHTTP(routes: [
            "/chapters": (Data(), 500), "/B000000042?region": (book, 200),
        ])).release("B000000042")
    }
}

@Test func searchSkipsProductsWithoutAsin() async throws {
    let json = Data(#"{"products":[{"title":"No asin"},{"asin":"X2","title":"Ok"}]}"#.utf8)
    let results = try await source(MockHTTP(routes: ["/1.0/catalog/products": (json, 200)]))
        .search("x")
    #expect(results.map(\.id) == ["X2"])
}

// MARK: Untrusted chapter lengths and ids (PR #35 QA)

@Test(arguments: [Int.min, 0, -5000, 400_000_000])
func invalidChapterLengthDropsDurationsAndSkipsDurationMatching(length: Int) async throws {
    let chapters = Data(
        #"{"chapters":[{"title":"One","lengthMs":\#(length)},{"title":"Two","lengthMs":60000}]}"#.utf8
    )
    let mock = try MockHTTP(routes: [
        "/chapters": (chapters, 200),
        "/B000000042?region": (fixture("audnexus-book.json"), 200),
    ])
    let release = try await source(mock).release("B000000042")
    #expect(release.tracks.count == 2)
    #expect(release.tracks[0].durationMs == nil)
    #expect(release.tracks[1].durationMs == 60000)
    let files = [
        LoadedTrack(url: URL(fileURLWithPath: "/b/1.mp3"), tags: TrackTags(), durationMs: 1000),
        LoadedTrack(url: URL(fileURLWithPath: "/b/2.mp3"), tags: TrackTags(), durationMs: 60000),
    ]
    let plan = ReleaseMatcher.plan(release: release, files: files)
    #expect(plan.mode != .byDuration)
}

@Test func validChapterLengthIsKept() {
    #expect(AudibleResponse.validChapterLength(1) == 1)
    #expect(AudibleResponse.validChapterLength(360_000_000) == 360_000_000)
    #expect(AudibleResponse.validChapterLength(360_000_001) == nil)
}

@Test(arguments: ["../../etc", "B0?x=1", "A/chapters", "B0#f", ""])
func unsafeIdsThrowNotFoundWithoutRequests(id: String) async throws {
    let mock = try MockHTTP(routes: bookRoutes())
    let audible = source(mock)
    await #expect(throws: SourceError.notFound) { try await audible.release(id) }
    await #expect(throws: SourceError.notFound) { try await audible.coverArt(releaseID: id) }
    #expect(await mock.lastURL == nil)
}

@Test func searchSkipsProductsWithUnsafeAsin() async throws {
    let json = Data(#"{"products":[{"asin":"../x","title":"Bad"},{"asin":"B0GOOD1234","title":"Good"}]}"#.utf8)
    let results = try await source(MockHTTP(routes: ["/1.0/catalog/products": (json, 200)]))
        .search("x")
    #expect(results.map(\.id) == ["B0GOOD1234"])
}

@Test(arguments: [Int.min, Int.max, -1, 360_000_001])
func invalidBrandTrimIsDroppedAndMatchingDoesNotCrash(value: Int) async throws {
    let chapters = Data(
        #"{"brandIntroDurationMs":\#(value),"brandOutroDurationMs":\#(value),"chapters":[{"title":"One","lengthMs":60000},{"title":"Two","lengthMs":60000}]}"#.utf8
    )
    let mock = try MockHTTP(routes: [
        "/chapters": (chapters, 200),
        "/B000000042?region": (fixture("audnexus-book.json"), 200),
    ])
    let release = try await source(mock).release("B000000042")
    #expect(release.durationTrim == nil)
    let files = [
        LoadedTrack(url: URL(fileURLWithPath: "/b/1.mp3"), tags: TrackTags(), durationMs: 60000),
        LoadedTrack(url: URL(fileURLWithPath: "/b/2.mp3"), tags: TrackTags(), durationMs: 60000),
    ]
    _ = ReleaseMatcher.plan(release: release, files: files)
}

// MARK: - Hardening (#36)

private func bookJSON(
    title: String? = "T", subtitle: String? = nil, authors: [String?] = ["A"],
    narrators: [String?] = ["N"], image: String? = "https://example.com/c.jpg"
) -> Data {
    func people(_ names: [String?]) -> String {
        "[" + names.map { $0.map { #"{"name":"\#($0)"}"# } ?? "{}" }.joined(separator: ",") + "]"
    }
    var parts = [#""asin":"B000000001""#, #""authors":\#(people(authors))"#, #""narrators":\#(people(narrators))"#]
    if let title { parts.append(#""title":"\#(title)""#) }
    if let subtitle { parts.append(#""subtitle":"\#(subtitle)""#) }
    if let image { parts.append(#""image":"\#(image)""#) }
    return Data(("{" + parts.joined(separator: ",") + "}").utf8)
}

private func release(of book: Data, chapters: Data? = nil) async throws -> SourceRelease {
    let mock = MockHTTP(routes: [
        "/chapters": (chapters ?? Data(#"{"chapters":[]}"#.utf8), 200),
        "/B000000001?region": (book, 200),
    ])
    return try await source(mock).release("B000000001")
}

@Test func albumDoesNotRepeatSubtitleAlreadyInTitle() async throws {
    #expect(try await release(of: bookJSON(title: "Dune", subtitle: "Dune")).title == "Dune")
    #expect(try await release(of: bookJSON(title: "Dune: A Novel", subtitle: "A Novel")).title == "Dune: A Novel")
    #expect(try await release(of: bookJSON(title: "Dune", subtitle: "a novel")).title == "Dune: a novel")
    #expect(try await release(of: bookJSON(title: "Dune: A Novel", subtitle: "a novel")).title == "Dune: A Novel")
}

@Test func albumTrimsAndHandlesEmptyParts() async throws {
    #expect(try await release(of: bookJSON(title: "  Dune ", subtitle: " A Novel ")).title == "Dune: A Novel")
    #expect(try await release(of: bookJSON(title: "Dune", subtitle: " ")).title == "Dune")
    #expect(try await release(of: bookJSON(title: nil, subtitle: "Sub")).title == "Sub")
}

@Test func searchResultTitlesUseSameRules() async throws {
    let json = Data(#"""
    {"products":[
     {"asin":"A1","title":"A","subtitle":"A"},
     {"asin":"A2","subtitle":"S"},
     {"asin":"A3","title":" Dune ","subtitle":" "}]}
    """#.utf8)
    let results = try await source(MockHTTP(routes: ["/1.0/catalog/products": (json, 200)])).search("x")
    #expect(results.map(\.title) == ["A", "S", "Dune"])
}

@Test func authorsAndNarratorsAreTrimmedDeduplicatedAndBlanksDropped() async throws {
    let r = try await release(of: bookJSON(
        authors: ["A", "A", nil, "  ", " B "], narrators: ["N", " N", "M", ""]
    ))
    #expect(r.artist == "A, B")
    #expect(r.narrators == ["N", "M"])
}

@Test func oneMalformedChapterIsSkippedAndTheRestKept() async throws {
    let chapters = Data(#"""
    {"chapters":[{"title":"One","lengthMs":1000},
                 {"title":5,"lengthMs":"x"},
                 {"title":"Three","lengthMs":1000.5},
                 {"title":"Four","lengthMs":4000}]}
    """#.utf8)
    let r = try await release(of: bookJSON(), chapters: chapters)
    #expect(r.tracks.map(\.title) == ["One", "Four"])
    #expect(r.tracks.map(\.position) == [1, 2])
}

@Test func coverMustBeHTTPS() async throws {
    let http = try await release(of: bookJSON(image: "http://evil.example/x.png"))
    #expect(!http.coverArtAvailable)
    let empty = try await release(of: bookJSON(image: ""))
    #expect(!empty.coverArtAvailable)
    let none = try await release(of: bookJSON(image: nil))
    #expect(!none.coverArtAvailable)
    let ok = try await release(of: bookJSON(image: "https://example.com/c.jpg"))
    #expect(ok.coverArtAvailable)
}

@Test func coverArtIsNotFetchedForNonHTTPSOrEmptyImage() async throws {
    for image in ["http://evil.example/x.png", ""] {
        let mock = MockHTTP(routes: ["/B000000001?region": (bookJSON(image: image), 200)])
        let data = try await source(mock).coverArt(releaseID: "B000000001")
        #expect(data == nil)
        #expect(await mock.lastURL?.host != "evil.example")
    }
}

@Test func emptyOrBlankSearchQuerySendsNoRequest() async throws {
    for query in ["", "   ", "\n\t"] {
        let mock = MockHTTP(routes: ["/1.0/catalog/products": (Data(#"{"products":[]}"#.utf8), 200)])
        let results = try await source(mock).search(query)
        #expect(results.isEmpty)
        #expect(await mock.lastURL == nil)
    }
}

@Test func searchQueryIsTrimmedAndTruncatedTo200Characters() async throws {
    let mock = MockHTTP(routes: ["/1.0/catalog/products": (Data(#"{"products":[]}"#.utf8), 200)])
    _ = try await source(mock).search("  dune  ")
    let trimmed = try #require(await mock.lastURL)
    #expect(URLComponents(url: trimmed, resolvingAgainstBaseURL: false)?
        .queryItems?.first { $0.name == "keywords" }?.value == "dune")

    _ = try await source(mock).search(String(repeating: "x", count: 20000))
    let long = try #require(await mock.lastURL)
    let keywords = URLComponents(url: long, resolvingAgainstBaseURL: false)?
        .queryItems?.first { $0.name == "keywords" }?.value
    #expect(keywords?.count == 200)
}

@Test func cancelledLookupThrowsCancellationAndSendsNoRequest() async throws {
    let mock = MockHTTP(routes: ["/1.0/catalog/products": (Data(#"{"products":[]}"#.utf8), 200)])
    let limiter = RateLimiter(interval: 5, now: { 0 }, sleep: { try await Task.sleep(for: .seconds($0)) })
    let src = AudibleSource(client: mock, audibleLimiter: limiter, audnexusLimiter: limiter)
    _ = try await src.search("first") // takes the free slot
    let task = Task { try await src.search("second") }
    try await Task.sleep(for: .milliseconds(100))
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(await mock.lastURL?.absoluteString.contains("second") == false)
}

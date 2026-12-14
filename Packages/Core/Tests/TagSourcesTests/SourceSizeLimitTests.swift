import Foundation
import Testing
@testable import TagSources

// #44: every built-in source refuses a response or cover larger than any real one, so a
// broken or hostile server can't make Liner decode a huge body or embed a huge picture in
// every selected file. Sizes are the limit plus one byte.

private func fixture(_ name: String) throws -> Data {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)")
    return try Data(contentsOf: url)
}

/// A real fixture padded with spaces to one byte over the limit: still valid JSON, so only
/// the size check can refuse it.
private func oversized(_ name: String) throws -> Data {
    var data = try fixture(name)
    data.append(Data(repeating: UInt8(ascii: " "), count: ResponseLimit.data + 1 - data.count))
    return data
}

private let oversizedCover = Data(count: ResponseLimit.cover + 1)

@Test func musicBrainzRefusesOversizedResponses() async throws {
    let big = try MusicBrainzSource(
        client: MockHTTP(routes: ["/ws/2/release?": (oversized("mb-search.json"), 200),
                                  "coverartarchive.org": (oversizedCover, 200)]),
        rateLimiter: RateLimiter(interval: 0)
    )
    await #expect(throws: SourceError.decode) { _ = try await big.search("x") }
    await #expect(throws: SourceError.decode) { _ = try await big.coverArt(releaseID: "x") }

    // A cover at the limit is still taken.
    let atLimit = MusicBrainzSource(
        client: MockHTTP(routes: ["coverartarchive.org": (Data(count: ResponseLimit.cover), 200)]),
        rateLimiter: RateLimiter(interval: 0)
    )
    #expect(try await atLimit.coverArt(releaseID: "x")?.count == ResponseLimit.cover)
}

@Test func discogsRefusesOversizedResponses() async throws {
    let big = try DiscogsSource(
        client: MockHTTP(routes: ["/database/search": (oversized("discogs-search.json"), 200),
                                  "/releases/": (fixture("discogs-release.json"), 200),
                                  "i.discogs.com": (oversizedCover, 200)]),
        token: { nil }, rateLimiter: RateLimiter(interval: 0)
    )
    await #expect(throws: SourceError.decode) { _ = try await big.search("x") }
    await #expect(throws: SourceError.decode) { _ = try await big.coverArt(releaseID: "249504") }
}

@Test func audibleRefusesOversizedResponses() async throws {
    let routes: [String: (Data, Int)] = try [
        "/1.0/catalog/products": (oversized("audible-search.json"), 200),
        "/chapters": (oversized("audnexus-chapters.json"), 200),
        "/B000000042?region": (fixture("audnexus-book.json"), 200),
        "m.media-amazon.com": (oversizedCover, 200),
    ]
    let big = AudibleSource(
        client: MockHTTP(routes: routes),
        audibleLimiter: RateLimiter(interval: 0), audnexusLimiter: RateLimiter(interval: 0)
    )
    await #expect(throws: SourceError.decode) { _ = try await big.search("x") }
    await #expect(throws: SourceError.decode) { _ = try await big.release("B000000042") }
    await #expect(throws: SourceError.decode) { _ = try await big.coverArt(releaseID: "B000000042")
    }
}

/// The advertised length is checked too, so a server that announces a huge body is refused
/// even before its byte count is known.
@Test func advertisedLengthOverTheLimitIsRefused() throws {
    let url = try #require(URL(string: "https://example.org/x"))
    let response = try #require(HTTPURLResponse(
        url: url, statusCode: 200, httpVersion: nil,
        headerFields: ["Content-Length": String(ResponseLimit.data + 1)]
    ))
    #expect(throws: SourceError.decode) {
        try ResponseLimit.check(response, data: Data(), maxBytes: ResponseLimit.data)
    }
}

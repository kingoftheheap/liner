import Foundation
import Testing
@testable import TagSources

// #81: MusicBrainz answers 503 "busy" with `Retry-After` when overloaded. A GET retries a 503
// up to 3 times, waiting as long as asked (1 to 10 s), and a 503 that is left reads as busy.

@Test func aBusyReplyIsRetriedAfterTheWaitItAsksFor() async throws {
    let client = SequenceHTTP([(503, "2"), (200, nil)])
    let (_, response) = try await client.get(url, limiter: nil)

    #expect(response.statusCode == 200)
    #expect(await client.fetches == 2)
    #expect(await client.pauses == [2])
}

@Test func aBusyReplyIsRetriedThreeTimesAtMost() async throws {
    let client = SequenceHTTP([(503, nil), (503, nil), (503, nil), (503, nil), (200, nil)])
    let (_, response) = try await client.get(url, limiter: nil)

    #expect(response.statusCode == 503)
    #expect(await client.fetches == 4)
    #expect(await client.pauses == [1, 1, 1])
}

@Test func theWaitIsKeptBetweenOneAndTenSeconds() async throws {
    let client = SequenceHTTP([(503, "60"), (503, "0"), (503, "soon"), (200, nil)])
    _ = try await client.get(url, limiter: nil)

    #expect(await client.pauses == [10, 1, 1])
}

@Test func aWaitThatIsNotANumberIsOneSecond() async throws {
    let client = SequenceHTTP([(503, "nan"), (503, "inf"), (200, nil)])
    _ = try await client.get(url, limiter: nil)

    #expect(await client.pauses == [1, 1])
}

@Test func otherFailuresAreNotRetried() async throws {
    let client = SequenceHTTP([(500, "1"), (200, nil)])
    let (_, response) = try await client.get(url, limiter: nil)

    #expect(response.statusCode == 500)
    #expect(await client.fetches == 1)
}

@Test func aBusyReplyThatIsLeftReadsAsBusy() throws {
    let busy = try #require(HTTPURLResponse(url: url, statusCode: 503, httpVersion: nil,
                                            headerFields: nil))
    #expect(throws: SourceError.rateLimited) { try SourceError.check(busy) }
}

@Test func musicBrainzStillBusyAfterRetriesSaysBusy() async {
    let mock = MockHTTP(routes: ["/ws/2/release?": (Data(), 503)])
    let source = MusicBrainzSource(client: mock, rateLimiter: RateLimiter(interval: 0))
    await #expect(throws: SourceError.rateLimited) { _ = try await source.search("x") }
}

private let url = URL(string: "https://musicbrainz.org/ws/2/release?query=x")!

/// Answers each request with the next (status, Retry-After) in turn and records the pauses
/// asked for instead of sleeping.
private actor SequenceHTTP: HTTPClient {
    private var replies: [(Int, String?)]
    private(set) var fetches = 0
    private(set) var pauses: [TimeInterval] = []

    init(_ replies: [(Int, String?)]) {
        self.replies = replies
    }

    func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        fetches += 1
        let (status, retryAfter) = replies.removeFirst()
        let headers = retryAfter.map { ["Retry-After": $0] }
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                             headerFields: headers)
        else { throw SourceError.decode }
        return (Data(), response)
    }

    func pause(seconds: TimeInterval) async throws {
        pauses.append(seconds)
    }
}

import Foundation
import TagSources
import Testing
@testable import Liner

// Exercises `CustomSourceTestRunner.run` against a mock `HTTPClient` — no test here touches
// the network. The point is that each failure mode surfaces as itself (SRC-03 tester
// requirement) rather than collapsing into one generic error.

private actor MockRunnerHTTPClient: HTTPClient {
    enum Behavior {
        case respond(Data, Int, [String: String] = [:])
        case throwError(Error)
    }

    private let behavior: Behavior
    private(set) var callCount = 0

    init(_ behavior: Behavior) {
        self.behavior = behavior
    }

    func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        callCount += 1
        switch behavior {
        case let .respond(data, status, headers):
            let response = HTTPURLResponse(
                url: request.url ?? URL(string: "https://example.com")!,
                statusCode: status, httpVersion: nil, headerFields: headers
            )!
            return (data, response)
        case let .throwError(error):
            throw error
        }
    }
}

private func definition(auth: AuthSpec? = nil) throws -> SourceDefinition {
    try SourceDefinition(
        id: "test-source",
        displayName: "Test Source",
        search: RequestSpec(
            urlTemplate: "https://example.com/search?q={query}",
            headers: [:],
            resultsPath: ValuePath("results[]"),
            fields: [
                "id": FieldMapping(path: ValuePath("id"), transforms: []),
                "title": FieldMapping(path: ValuePath("title"), transforms: []),
            ]
        ),
        release: RequestSpec(
            urlTemplate: "https://example.com/release/{id}",
            headers: [:],
            resultsPath: nil,
            fields: [:]
        ),
        auth: auth
    )
}

/// `CustomSourceTestResult` isn't `Equatable` (it carries real trace data, not just test
/// fixtures), so failures are asserted by pattern-matching rather than `==` on the `Result`.
private func expectFailure(
    _ result: Result<CustomSourceTestResult, CustomSourceTestError>,
    _ expected: CustomSourceTestError
) {
    guard case let .failure(error) = result else {
        Issue.record("expected failure(\(expected)), got success")
        return
    }
    #expect(error == expected)
}

@Test func runnerSuccessParsesCandidates() async throws {
    let json = #"{"results":[{"id":"1","title":"Random Access Memories"}]}"#
    let client = MockRunnerHTTPClient(.respond(Data(json.utf8), 200))
    let result = try await CustomSourceTestRunner.run(
        definition: definition(), query: "daft punk", secret: nil,
        client: client, rateLimiter: RateLimiter(interval: 0),
        fieldOrder: CustomSourceEditor.searchFields
    )
    guard case let .success(value) = result else {
        Issue.record("expected success, got \(result)")
        return
    }
    #expect(value.items.count == 1)
    #expect(value.items[0].candidate?.id == "1")
}

@Test func runnerSurfacesHTTPStatusDistinctly() async throws {
    let client = MockRunnerHTTPClient(.respond(Data(), 500))
    let result = try await CustomSourceTestRunner.run(
        definition: definition(), query: "x", secret: nil,
        client: client, rateLimiter: RateLimiter(interval: 0),
        fieldOrder: CustomSourceEditor.searchFields
    )
    expectFailure(result, .http(500))
}

@Test func runnerSurfacesRateLimitDistinctlyFromOtherHTTPStatuses() async throws {
    let client = MockRunnerHTTPClient(.respond(Data(), 429))
    let result = try await CustomSourceTestRunner.run(
        definition: definition(), query: "x", secret: nil,
        client: client, rateLimiter: RateLimiter(interval: 0),
        fieldOrder: CustomSourceEditor.searchFields
    )
    expectFailure(result, .rateLimited)
}

@Test func runnerSurfacesDecodeFailureForMalformedJSON() async throws {
    let client = MockRunnerHTTPClient(.respond(Data("not json".utf8), 200))
    let result = try await CustomSourceTestRunner.run(
        definition: definition(), query: "x", secret: nil,
        client: client, rateLimiter: RateLimiter(interval: 0),
        fieldOrder: CustomSourceEditor.searchFields
    )
    expectFailure(result, .decode)
}

@Test func runnerSurfacesSizeCapDistinctlyFromDecodeFailure() async throws {
    let oversized = String(repeating: "x", count: CustomSourceTestRunner.maxResponseBytes + 1)
    let client = MockRunnerHTTPClient(.respond(Data(oversized.utf8), 200))
    let result = try await CustomSourceTestRunner.run(
        definition: definition(), query: "x", secret: nil,
        client: client, rateLimiter: RateLimiter(interval: 0),
        fieldOrder: CustomSourceEditor.searchFields
    )
    expectFailure(result, .sizeCapExceeded)
}

@Test func runnerSurfacesOffline() async throws {
    let client = MockRunnerHTTPClient(.throwError(SourceError.offline))
    let result = try await CustomSourceTestRunner.run(
        definition: definition(), query: "x", secret: nil,
        client: client, rateLimiter: RateLimiter(interval: 0),
        fieldOrder: CustomSourceEditor.searchFields
    )
    expectFailure(result, .offline)
}

@Test func runnerSurfacesTimeoutDistinctlyFromOffline() async throws {
    let client = MockRunnerHTTPClient(.throwError(URLError(.timedOut)))
    let result = try await CustomSourceTestRunner.run(
        definition: definition(), query: "x", secret: nil,
        client: client, rateLimiter: RateLimiter(interval: 0),
        fieldOrder: CustomSourceEditor.searchFields
    )
    expectFailure(result, .timeout)
}

@Test func runnerRefusesBeforeSendingWhenRequiredSecretIsMissing() async throws {
    let auth = AuthSpec(
        placement: .header,
        name: "Authorization",
        format: "Bearer {secret}",
        required: true
    )
    let client = MockRunnerHTTPClient(.respond(Data(), 200))
    let result = try await CustomSourceTestRunner.run(
        definition: definition(auth: auth), query: "x", secret: nil,
        client: client, rateLimiter: RateLimiter(interval: 0),
        fieldOrder: CustomSourceEditor.searchFields
    )
    expectFailure(result, .secretRequired)
    #expect(await client.callCount == 0) // no request sent — nothing to fail confusingly
}

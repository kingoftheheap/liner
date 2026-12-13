import Foundation
import TagSources
import Testing
@testable import Liner

// Pure, network-free tests for the M7c live tester (SRC-03): field resolution tracing,
// candidate parsing, and — the security-relevant part — that the display/redacted request
// never carries a real secret. No test in this file touches the network;
// `CustomSourceTestRunnerTests`
// exercises the async runner against a mock `HTTPClient`.

// MARK: - resolveField

@Test func resolveFieldTracesRawStepsAndFinalForAResolvedValue() throws {
    let mapping = try FieldMapping(
        path: ValuePath("title"), transforms: [.trim(characters: nil)]
    )
    let json: Any = ["title": "  Hello  "]
    let trace = CustomSourceTester.resolveField(
        key: "title",
        label: "Title",
        mapping: mapping,
        in: json
    )
    #expect(trace.rawValue == .value("  Hello  "))
    #expect(trace.steps == [TraceStep(label: "Trim", value: .value("Hello"))])
    #expect(trace.finalValue == .value("Hello"))
    #expect(trace.usedFallback == false)
}

@Test func resolveFieldDistinguishesEmptyStringFromNotResolved() throws {
    let mappingEmpty = try FieldMapping(path: ValuePath("title"), transforms: [])
    let emptyTrace = CustomSourceTester.resolveField(
        key: "title", label: "Title", mapping: mappingEmpty, in: ["title": ""]
    )
    #expect(emptyTrace.rawValue == .empty)
    #expect(emptyTrace.finalValue == .notResolved) // empty + no fallback -> absent, not ""

    let mappingMissing = try FieldMapping(path: ValuePath("title"), transforms: [])
    let missingTrace = CustomSourceTester.resolveField(
        key: "title", label: "Title", mapping: mappingMissing, in: [String: Any]()
    )
    #expect(missingTrace.rawValue == .notResolved)
    #expect(missingTrace.finalValue == .notResolved)
    #expect(emptyTrace.rawValue != missingTrace.rawValue) // the whole point: distinct states
}

@Test func resolveFieldUsesFallbackOnlyWhenResolvedValueIsAbsentOrEmpty() throws {
    let mapping = try FieldMapping(
        path: ValuePath("date"), transforms: [], fallback: "unknown"
    )
    let missing = CustomSourceTester.resolveField(
        key: "date", label: "Date", mapping: mapping, in: [String: Any]()
    )
    #expect(missing.finalValue == .value("unknown"))
    #expect(missing.usedFallback == true)
    #expect(missing.steps.isEmpty) // transforms never run against a value that never resolved

    let present = CustomSourceTester.resolveField(
        key: "date", label: "Date", mapping: mapping, in: ["date": "2020"]
    )
    #expect(present.finalValue == .value("2020"))
    #expect(present.usedFallback == false)
}

// MARK: - parseAndTrace

@Test func parseAndTraceBuildsCandidatesAndDropsItemsMissingID() throws {
    let json: Any = [
        "results": [
            ["id": "1", "title": " Random Access Memories "],
            ["title": "No id here"],
        ],
    ]
    let spec = try RequestSpec(
        urlTemplate: "https://example.com/search?q={query}",
        headers: [:],
        resultsPath: ValuePath("results[]"),
        fields: [
            "id": FieldMapping(path: ValuePath("id"), transforms: []),
            "title": FieldMapping(path: ValuePath("title"), transforms: [.trim(characters: nil)]),
        ]
    )
    let items = CustomSourceTester.parseAndTrace(
        json: json, spec: spec, fieldOrder: CustomSourceEditor.searchFields
    )
    #expect(items.count == 2)
    #expect(items[0].candidate?.id == "1")
    #expect(items[0].candidate?.title == "Random Access Memories")
    #expect(items[1].candidate == nil) // no id resolved -> dropped, matching CustomTagSource.search
}

@Test func parseAndTraceHonorsResultsFilter() throws {
    let json: Any = [
        "results": [
            ["id": "1", "kind": "album"],
            ["id": "2", "kind": "track"],
        ],
    ]
    let spec = try RequestSpec(
        urlTemplate: "https://example.com/search?q={query}",
        headers: [:],
        resultsPath: ValuePath("results[]"),
        fields: ["id": FieldMapping(path: ValuePath("id"), transforms: [])],
        resultsFilter: [FilterCondition(path: ValuePath("kind"), op: .equals, value: "album")]
    )
    let items = CustomSourceTester.parseAndTrace(
        json: json, spec: spec, fieldOrder: CustomSourceEditor.searchFields
    )
    #expect(items.count == 1)
    #expect(items[0].candidate?.id == "1")
}

// MARK: - displayRequest never carries the real secret

@Test func displayRequestRedactsHeaderPlacementSecret() throws {
    let realSecret = "SUPER-SECRET-TOKEN-123"
    var definition = try makeDefinition()
    definition.auth = AuthSpec(
        placement: .header, name: "Authorization", format: "Bearer {secret}", required: true
    )

    let display = CustomSourceTester.displayRequest(definition: definition, query: "daft punk")
    let displayHeaderValue = display.headers.first { $0.name == "Authorization" }?.value
    #expect(displayHeaderValue == "Bearer «redacted»")
    #expect(displayHeaderValue?.contains(realSecret) == false)
    #expect(display.urlText.contains(realSecret) == false)

    // Prove the real path *would* carry the secret, so the display path's omission is a
    // deliberate redaction and not just an accident of this fixture never using the secret.
    let real = try CustomTagSource.applyAuth(
        definition.auth, to: #require(URL(string: "https://example.com/search?q=x")),
        secret: { realSecret }
    )
    #expect(real.header?.value == "Bearer \(realSecret)")
}

@Test func displayRequestRedactsQueryPlacementSecret() throws {
    let realSecret = "SUPER-SECRET-TOKEN-123"
    var definition = try makeDefinition()
    definition.auth = AuthSpec(placement: .query, name: "token", format: "{secret}", required: true)

    let display = CustomSourceTester.displayRequest(definition: definition, query: "daft punk")
    // The placeholder is percent-encoded in the query string like any other value; decode
    // before asserting, matching how a reader would actually confirm the redaction.
    #expect(display.urlText.removingPercentEncoding?.contains("«redacted»") == true)
    #expect(display.urlText.contains(realSecret) == false)

    let real = try CustomTagSource.applyAuth(
        definition.auth, to: #require(URL(string: "https://example.com/search?q=x")),
        secret: { realSecret }
    )
    #expect(real.url.absoluteString.contains(realSecret))
}

@Test func displayRequestOmitsAuthEntirelyWhenDefinitionHasNone() throws {
    let definition = try makeDefinition()
    let display = CustomSourceTester.displayRequest(definition: definition, query: "x")
    #expect(display.headers.isEmpty)
    #expect(!display.urlText.contains("«redacted»"))
}

private func makeDefinition() throws -> SourceDefinition {
    try SourceDefinition(
        id: "test-source",
        displayName: "Test Source",
        search: RequestSpec(
            urlTemplate: "https://example.com/search?q={query}",
            headers: [:],
            resultsPath: ValuePath("results[]"),
            fields: ["id": FieldMapping(path: ValuePath("id"), transforms: [])]
        ),
        release: RequestSpec(
            urlTemplate: "https://example.com/release/{id}",
            headers: [:],
            resultsPath: nil,
            fields: [:]
        )
    )
}

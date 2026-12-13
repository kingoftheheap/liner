import Foundation
import Testing
@testable import TagSources

private func fixture(_ name: String) throws -> Data {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)")
    return try Data(contentsOf: url)
}

/// A fully valid definition, mirroring `Fixtures/custom-definition.json`, used as a baseline
/// that every rule test mutates to break exactly one rule.
private func validDefinition() throws -> SourceDefinition {
    let search = try RequestSpec(
        urlTemplate: "https://api.example.com/search?q={query}",
        headers: ["Accept": "application/json"],
        resultsPath: ValuePath("results[]"),
        fields: [
            "id": FieldMapping(path: ValuePath("id"), transforms: []),
            "title": FieldMapping(path: ValuePath("title"), transforms: []),
            "artist": FieldMapping(path: ValuePath("artist.name"), transforms: []),
            "date": FieldMapping(path: ValuePath("date"), transforms: []),
            "trackCount": FieldMapping(path: ValuePath("trackCount"), transforms: []),
        ]
    )
    let release = try RequestSpec(
        urlTemplate: "https://api.example.com/release/{id}",
        headers: [:],
        resultsPath: ValuePath("tracks[]"),
        fields: [
            "title": FieldMapping(path: ValuePath("title"), transforms: []),
            "artist": FieldMapping(path: ValuePath("artist.name"), transforms: []),
            "date": FieldMapping(path: ValuePath("date"), transforms: []),
            "track.position": FieldMapping(path: ValuePath("position"), transforms: []),
            "track.title": FieldMapping(path: ValuePath("title"), transforms: []),
            "track.artist": FieldMapping(path: ValuePath("artist"), transforms: []),
            "track.disc": FieldMapping(path: ValuePath("discNumber"), transforms: []),
        ]
    )
    return try SourceDefinition(
        id: "my-source",
        displayName: "My Source",
        search: search,
        release: release,
        cover: .path(CoverPathSpec(path: ValuePath("images[0].url"))),
        auth: AuthSpec(
            placement: .header,
            name: "Authorization",
            format: "Bearer {secret}",
            required: true
        ),
        minRequestInterval: 1.0
    )
}

// MARK: - valid fixture

@Test func validFixtureDecodesAndValidatesClean() throws {
    let definition = try JSONDecoder().decode(
        SourceDefinition.self,
        from: fixture("custom-definition.json")
    )
    #expect(definition.id == "my-source")
    #expect(SourceDefinitionValidator.validate(definition).isEmpty)
}

@Test func constructedBaselineValidatesClean() throws {
    let definition = try validDefinition()
    #expect(SourceDefinitionValidator.validate(definition) == [])
}

// MARK: - id / displayName

@Test func missingIDReportsMissingID() throws {
    var definition = try validDefinition()
    definition.id = ""
    #expect(SourceDefinitionValidator.validate(definition) == [.missingID])
}

@Test func missingDisplayNameReportsMissingDisplayName() throws {
    var definition = try validDefinition()
    definition.displayName = "   "
    #expect(SourceDefinitionValidator.validate(definition) == [.missingDisplayName])
}

@Test func idNotASlugReportsInvalidID() throws {
    var definition = try validDefinition()
    definition.id = "My Source!"
    #expect(SourceDefinitionValidator.validate(definition) == [.invalidID("My Source!")])
}

@Test func duplicateIDReportsDuplicateID() throws {
    let definition = try validDefinition()
    let errors = SourceDefinitionValidator.validate(definition, existingIDs: ["my-source"])
    #expect(errors == [.duplicateID("my-source")])
}

// MARK: - field vocabulary

@Test func missingSearchIDFieldReportsError() throws {
    var definition = try validDefinition()
    definition.search.fields.removeValue(forKey: "id")
    #expect(SourceDefinitionValidator.validate(definition) == [.missingSearchIDField])
}

@Test func unknownFieldKeyReportsError() throws {
    var definition = try validDefinition()
    definition.search.fields["bogus"] = try FieldMapping(path: ValuePath("bogus"), transforms: [])
    #expect(
        SourceDefinitionValidator.validate(definition) ==
            [.unknownFieldKey(section: .search, key: "bogus")]
    )
}

/// `fields` is a dictionary, so without sorting, two simultaneous field-level errors would
/// come back in whatever order the dictionary happens to iterate — non-deterministic across
/// runs. Asserting an exact array order here pins that down.
@Test func multipleUnknownFieldKeysAreReportedInSortedOrder() throws {
    var definition = try validDefinition()
    definition.search.fields["zzz"] = try FieldMapping(path: ValuePath("zzz"), transforms: [])
    definition.search.fields["aaa"] = try FieldMapping(path: ValuePath("aaa"), transforms: [])
    #expect(
        SourceDefinitionValidator.validate(definition) ==
            [
                .unknownFieldKey(section: .search, key: "aaa"),
                .unknownFieldKey(section: .search, key: "zzz"),
            ]
    )
}

// MARK: - urlTemplate

@Test func insecureURLTemplateReportsError() throws {
    var definition = try validDefinition()
    definition.search.urlTemplate = "http://api.example.com/search?q={query}"
    #expect(
        SourceDefinitionValidator.validate(definition) ==
            [.insecureURLTemplate(
                section: .search,
                urlTemplate: "http://api.example.com/search?q={query}"
            )]
    )
}

@Test func secretInURLTemplateReportsError() throws {
    var definition = try validDefinition()
    definition.search.urlTemplate = "https://api.example.com/search?q={query}&key={secret}"
    #expect(
        SourceDefinitionValidator.validate(definition) == [.secretInURLTemplate(section: .search)]
    )
}

@Test func unknownPlaceholderReportsError() throws {
    var definition = try validDefinition()
    definition.search.urlTemplate = "https://api.example.com/search?q={query}&page={page}"
    #expect(
        SourceDefinitionValidator.validate(definition) ==
            [.unknownPlaceholder(section: .search, placeholder: "page")]
    )
}

@Test func searchURLTemplateMissingQueryReportsError() throws {
    var definition = try validDefinition()
    definition.search.urlTemplate = "https://api.example.com/search"
    #expect(SourceDefinitionValidator.validate(definition) == [.missingQueryPlaceholder])
}

@Test func releaseURLTemplateMissingIDReportsError() throws {
    var definition = try validDefinition()
    definition.release.urlTemplate = "https://api.example.com/release"
    #expect(SourceDefinitionValidator.validate(definition) == [.missingIDPlaceholder])
}

// MARK: - resultsFilter

@Test func resultsFilterPathWithWildcardReportsError() throws {
    var definition = try validDefinition()
    definition.release.resultsFilter = try [
        FilterCondition(path: ValuePath("tracks[]"), op: .equals, value: "x"),
    ]
    #expect(
        SourceDefinitionValidator.validate(definition) ==
            [.resultsFilterPathHasWildcard(section: .release, path: "tracks[]")]
    )
}

@Test func resultsFilterWithoutResultsPathReportsError() throws {
    var definition = try validDefinition()
    definition.release.resultsPath = nil
    definition.release.fields = definition.release.fields.filter { !$0.key.hasPrefix("track.") }
    definition.release.resultsFilter = try [
        FilterCondition(path: ValuePath("kind"), op: .equals, value: "track"),
    ]
    #expect(
        SourceDefinitionValidator.validate(definition) ==
            [.resultsFilterWithoutResultsPath(section: .release)]
    )
}

@Test func resultsFilterOnValidDefinitionValidatesClean() throws {
    var definition = try validDefinition()
    definition.release.resultsFilter = try [
        FilterCondition(path: ValuePath("kind"), op: .equals, value: "track"),
    ]
    #expect(SourceDefinitionValidator.validate(definition) == [])
}

// MARK: - resultsFilter Codable defaults

@Test func resultsFilterAbsentFromJSONDecodesAsEmptyArray() throws {
    let definition = try JSONDecoder().decode(
        SourceDefinition.self,
        from: fixture("custom-definition.json")
    )
    #expect(definition.search.resultsFilter == [])
    #expect(definition.release.resultsFilter == [])
}

@Test func resultsFilterMemberwiseInitDefaultsToEmpty() throws {
    let spec = try RequestSpec(
        urlTemplate: "https://api.example.com/search?q={query}",
        headers: [:],
        resultsPath: nil,
        fields: [:]
    )
    #expect(spec.resultsFilter == [])
}

@Test func resultsFilterCodableRoundTrips() throws {
    var definition = try validDefinition()
    definition.release.resultsFilter = try [
        FilterCondition(path: ValuePath("kind"), op: .equals, value: "track"),
        FilterCondition(path: ValuePath("hidden"), op: .notEquals, value: "true"),
    ]
    let data = try JSONEncoder().encode(definition)
    let decoded = try JSONDecoder().decode(SourceDefinition.self, from: data)
    #expect(decoded == definition)
    #expect(decoded.release.resultsFilter.count == 2)
    #expect(decoded.release.resultsFilter[1].op == .notEquals)
}

// MARK: - CoverPathSpec transforms & backward compatibility

@Test func coverPathWithTransformsCodableRoundTrips() throws {
    var definition = try validDefinition()
    definition.cover = try .path(CoverPathSpec(
        path: ValuePath("images[0].url"),
        transforms: [.replace(find: "100x100", with: "600x600")]
    ))
    let data = try JSONEncoder().encode(definition)
    let decoded = try JSONDecoder().decode(SourceDefinition.self, from: data)
    #expect(decoded == definition)
    guard case let .path(coverPath) = decoded.cover else {
        Issue.record("expected .path cover")
        return
    }
    #expect(coverPath.transforms == [.replace(find: "100x100", with: "600x600")])
}

// MARK: - resultsPath / wildcard

@Test func wildcardOutsideResultsPathReportsError() throws {
    var definition = try validDefinition()
    definition.search.fields["title"] = try FieldMapping(
        path: ValuePath("titles[]"),
        transforms: []
    )
    #expect(
        SourceDefinitionValidator.validate(definition) ==
            [.wildcardOutsideResultsPath(section: .search, field: "title")]
    )
}

@Test func missingResultsPathForTrackFieldsReportsError() throws {
    var definition = try validDefinition()
    definition.release.resultsPath = nil
    #expect(SourceDefinitionValidator.validate(definition) == [.missingResultsPathForTrackFields])
}

// MARK: - transforms

@Test func uncompilableRegexInTransformReportsError() throws {
    var definition = try validDefinition()
    definition.search.fields["title"] = try FieldMapping(
        path: ValuePath("title"),
        transforms: [.regexReplace(pattern: "(unclosed", with: "x")]
    )
    #expect(
        SourceDefinitionValidator.validate(definition) ==
            [.invalidRegex(section: .search, field: "title", pattern: "(unclosed")]
    )
}

// MARK: - minRequestInterval

/// The validator only reports this — it has no runtime to apply a clamp to. The actual
/// `max(value, 0.2)` clamp is Task 5's responsibility, where `CustomTagSource` builds its
/// `RateLimiter` from the definition.
@Test func minRequestIntervalBelowMinimumIsReported() throws {
    var definition = try validDefinition()
    definition.minRequestInterval = 0.05
    #expect(
        SourceDefinitionValidator.validate(definition) ==
            [.minRequestIntervalTooLow(provided: 0.05, clampedTo: 0.2)]
    )
}

// MARK: - auth

@Test func authFormatMissingSecretReportsError() throws {
    var definition = try validDefinition()
    definition.auth = AuthSpec(
        placement: .header,
        name: "Authorization",
        format: "Bearer token",
        required: true
    )
    #expect(SourceDefinitionValidator.validate(definition) == [.missingSecretPlaceholder])
}

// MARK: - Codable round-trip & forward-compat

@Test func codableRoundTripsThroughJSON() throws {
    let original = try validDefinition()
    let data = try JSONEncoder().encode(original)
    let decoded = try JSONDecoder().decode(SourceDefinition.self, from: data)
    #expect(decoded == original)
}

@Test func unknownTopLevelKeyDecodesWithoutThrowing() throws {
    let json = """
    {
      "id": "my-source",
      "displayName": "My Source",
      "search": {
        "urlTemplate": "https://api.example.com/search?q={query}",
        "headers": {},
        "resultsFilter": [],
        "resultsPath": "results[]",
        "fields": { "id": { "path": "id", "transforms": [] } }
      },
      "release": {
        "urlTemplate": "https://api.example.com/release/{id}",
        "headers": {},
        "resultsFilter": [],
        "resultsPath": null,
        "fields": {}
      },
      "minRequestInterval": 1.0,
      "futureFeature": true
    }
    """
    let definition = try JSONDecoder().decode(SourceDefinition.self, from: Data(json.utf8))
    #expect(definition.id == "my-source")
}

@Test func unknownFieldKeyDecodesWithoutThrowingButFailsValidation() throws {
    let json = """
    {
      "id": "my-source",
      "displayName": "My Source",
      "search": {
        "urlTemplate": "https://api.example.com/search?q={query}",
        "headers": {},
        "resultsFilter": [],
        "resultsPath": "results[]",
        "fields": {
          "id": { "path": "id", "transforms": [] },
          "notAField": { "path": "id", "transforms": [] }
        }
      },
      "release": {
        "urlTemplate": "https://api.example.com/release/{id}",
        "headers": {},
        "resultsFilter": [],
        "resultsPath": null,
        "fields": {}
      },
      "minRequestInterval": 1.0
    }
    """
    let definition = try JSONDecoder().decode(SourceDefinition.self, from: Data(json.utf8))
    #expect(
        SourceDefinitionValidator.validate(definition) ==
            [.unknownFieldKey(section: .search, key: "notAField")]
    )
}

// MARK: - description carries the offending path/key

@Test func errorDescriptionsCarryOffendingKey() {
    #expect(SourceDefinitionError.unknownFieldKey(section: .release, key: "bogus")
        .description.contains("bogus"))
    #expect(SourceDefinitionError.invalidID("bad id!").description.contains("bad id!"))
}

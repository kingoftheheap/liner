import Foundation
import Testing
@testable import TagSources

@Test func resolvesNestedKey() throws {
    let path = try ValuePath("artist.name")
    let json: [String: Any] = ["artist": ["name": "Radiohead"]]
    #expect(path.resolve(json) as? String == "Radiohead")
}

@Test func resolvesIndexedKey() throws {
    let path = try ValuePath("images[0].url")
    let json: [String: Any] = ["images": [["url": "https://example.com/a.jpg"]]]
    #expect(path.resolve(json) as? String == "https://example.com/a.jpg")
}

@Test func resolveArrayHandlesWildcard() throws {
    let path = try ValuePath("data[]")
    let json: [String: Any] = ["data": [1, 2, 3]]
    let result = path.resolveArray(json)
    #expect(result.count == 3)
    #expect(result[0] as? Int == 1)
}

@Test func leadingDollarIsEquivalentToNoPrefix() throws {
    let withDollar = try ValuePath("$.data[]")
    let withoutDollar = try ValuePath("data[]")
    let json: [String: Any] = ["data": [1, 2]]
    #expect(withDollar.resolveArray(json).count == withoutDollar.resolveArray(json).count)
    #expect(withDollar.description == withoutDollar.description)
}

@Test func missingKeyResolvesToNil() throws {
    let path = try ValuePath("artist.name")
    let json: [String: Any] = ["artist": ["other": "value"]]
    #expect(path.resolve(json) == nil)
}

@Test func jsonNullResolvesToNil() throws {
    let path = try ValuePath("artist.name")
    let json: [String: Any] = ["artist": ["name": NSNull()]]
    #expect(path.resolve(json) == nil)
}

@Test func typeMismatchResolvesToNil() throws {
    let path = try ValuePath("a.b")
    let json: [String: Any] = ["a": "just a string"]
    #expect(path.resolve(json) == nil)
}

@Test func indexOutOfRangeResolvesToNil() throws {
    let path = try ValuePath("images[5].url")
    let json: [String: Any] = ["images": [["url": "https://example.com/a.jpg"]]]
    #expect(path.resolve(json) == nil)
}

@Test func resolveArrayOnNonArrayReturnsEmpty() throws {
    let path = try ValuePath("data[]")
    let json: [String: Any] = ["data": "not an array"]
    #expect(path.resolveArray(json).isEmpty)
}

@Test func emptyStringThrowsEmpty() {
    #expect(throws: ValuePath.ValuePathError.empty) {
        try ValuePath("")
    }
}

@Test func consecutiveDotsThrowMalformed() {
    #expect(throws: ValuePath.ValuePathError.malformed("a..b")) {
        try ValuePath("a..b")
    }
}

@Test func nonNumericIndexThrowsMalformed() {
    #expect(throws: ValuePath.ValuePathError.malformed("a[x]")) {
        try ValuePath("a[x]")
    }
}

@Test func containsArrayWildcardReflectsPresenceOfWildcard() throws {
    let wildcard = try ValuePath("data[]")
    let plain = try ValuePath("artist.name")
    #expect(wildcard.containsArrayWildcard)
    #expect(!plain.containsArrayWildcard)
}

@Test func codableRoundTripsThroughStringForm() throws {
    let original = try ValuePath("images[0].url")
    let data = try JSONEncoder().encode(original)
    let decoded = try JSONDecoder().decode(ValuePath.self, from: data)
    #expect(decoded == original)
    #expect(decoded.description == original.description)
    let decodedString = try #require(String(data: data, encoding: .utf8))
    #expect(decodedString == "\"images[0].url\"")
}

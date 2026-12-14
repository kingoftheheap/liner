import Foundation
import MetaCore
import Testing
@testable import TagSources

// MARK: - trim

@Test func trimRemovesDefaultWhitespace() {
    let result = ValueTransform.apply([.trim(characters: nil)], to: "  Radiohead  ")
    #expect(result == "Radiohead")
}

@Test func trimWithCustomCharactersLeavesUntrimmedCharactersUnchanged() {
    let result = ValueTransform.apply([.trim(characters: "-")], to: "Radiohead")
    #expect(result == "Radiohead")
}

// MARK: - collapseWhitespace

@Test func collapseWhitespaceCollapsesRuns() {
    let result = ValueTransform.apply([.collapseWhitespace], to: "Rock   &\tRoll")
    #expect(result == "Rock & Roll")
}

@Test func collapseWhitespaceOnAlreadySingleSpacedStringIsUnchanged() {
    let result = ValueTransform.apply([.collapseWhitespace], to: "Rock & Roll")
    #expect(result == "Rock & Roll")
}

// MARK: - replace

@Test func replaceSubstitutesLiteralMatch() {
    let result = ValueTransform.apply(
        [.replace(find: "Vol.", with: "Volume")],
        to: "Vol. 2"
    )
    #expect(result == "Volume 2")
}

@Test func replaceWithNoMatchLeavesStringUnchanged() {
    let result = ValueTransform.apply(
        [.replace(find: "xyz", with: "abc")],
        to: "Radiohead"
    )
    #expect(result == "Radiohead")
}

// MARK: - regexReplace

@Test func regexReplaceSubstitutesCapturedGroup() {
    let result = ValueTransform.apply(
        [.regexReplace(pattern: #"Disc (\d+)"#, with: "CD$1")], to: "Disc 2 - Side A"
    )
    #expect(result == "CD2 - Side A")
}

@Test func regexReplaceWithUncompilablePatternLeavesValueUnchanged() {
    let result = ValueTransform.apply(
        [.regexReplace(pattern: "(unclosed", with: "x")], to: "Radiohead"
    )
    #expect(result == "Radiohead")
}

/// An input over `TimeLimitedRegex`'s default 100,000-UTF-16-unit cap is rejected before
/// matching, deterministically driving the `.inputTooLong` branch. `ValueTransform` maps
/// `.timedOut` to the identical `return string` branch (ValueTransform.swift), so this also
/// covers the timeout case without a wall-clock-dependent test — an earlier version of this
/// test drove `.timedOut` directly via a many-match pattern timed against the 250ms deadline,
/// but that margin (measured at 251-262ms) was too close to zero to be reliable on a faster
/// CI runner.
@Test func regexReplaceWithOverLengthInputLeavesValueUnchanged() {
    let input = String(repeating: "a", count: 100_001)
    let result = ValueTransform.apply(
        [.regexReplace(pattern: "a", with: "b")], to: input
    )
    #expect(result == input)
}

// MARK: - regexExtract

@Test func regexExtractReturnsCapturedGroup() {
    let result = ValueTransform.apply(
        [.regexExtract(pattern: #"Disc (\d+)"#, group: 1)], to: "Disc 2 - Side A"
    )
    #expect(result == "2")
}

@Test func regexExtractWithUncompilablePatternLeavesValueUnchanged() {
    let result = ValueTransform.apply(
        [.regexExtract(pattern: "(unclosed", group: 1)], to: "Disc 2"
    )
    #expect(result == "Disc 2")
}

@Test func regexExtractWithNoMatchLeavesValueUnchanged() {
    let result = ValueTransform.apply(
        [.regexExtract(pattern: #"Disc (\d+)"#, group: 1)], to: "Side A"
    )
    #expect(result == "Side A")
}

// MARK: - split

@Test func splitReturnsComponentAtIndex() {
    let result = ValueTransform.apply(
        [.split(separator: " - ", index: 1)], to: "Artist - Album"
    )
    #expect(result == "Album")
}

@Test func splitWithOutOfRangeIndexLeavesValueUnchanged() {
    let result = ValueTransform.apply(
        [.split(separator: " - ", index: 5)], to: "Artist - Album"
    )
    #expect(result == "Artist - Album")
}

// MARK: - join

@Test func joinOnABareStringLeavesValueUnchanged() {
    let result = ValueTransform.apply([.join(separator: ", ")], to: "Rock")
    #expect(result == "Rock")
}

// MARK: - slice

@Test func sliceExtractsSubrange() {
    let result = ValueTransform.apply([.slice(offset: 0, count: 4)], to: "Radiohead")
    #expect(result == "Radi")
}

@Test func slicePastTheEndLeavesValueUnchanged() {
    let result = ValueTransform.apply([.slice(offset: 5, count: 20)], to: "Radiohead")
    #expect(result == "Radiohead")
}

// MARK: - padLeft

@Test func padLeftPadsToWidth() {
    let result = ValueTransform.apply([.padLeft(width: 3, character: "0")], to: "7")
    #expect(result == "007")
}

@Test func padLeftWhenAlreadyWideEnoughLeavesValueUnchanged() {
    let result = ValueTransform.apply([.padLeft(width: 3, character: "0")], to: "123")
    #expect(result == "123")
}

// MARK: - integer

@Test func integerExtractsFirstNumber() {
    let result = ValueTransform.apply([.integer], to: "Track 3 of 12")
    #expect(result == "3")
}

@Test func integerOnTextWithNoNumberLeavesValueUnchanged() {
    let result = ValueTransform.apply([.integer], to: "none")
    #expect(result == "none")
}

// MARK: - date

@Test func dateExtractsYearFromISO8601() {
    let result = ValueTransform.apply(
        [.date(output: "yyyy")], to: "2019-04-26T07:00:00Z"
    )
    #expect(result == "2019")
}

@Test func dateOnABareYearIsUnchanged() {
    let result = ValueTransform.apply([.date(output: "yyyy")], to: "2019")
    #expect(result == "2019")
}

@Test func dateOnUnparseableStringLeavesValueUnchanged() {
    let result = ValueTransform.apply([.date(output: "yyyy")], to: "not a date")
    #expect(result == "not a date")
}

// MARK: - changeCase

@Test func changeCaseDelegatesToTextTransform() {
    let result = ValueTransform.apply([.changeCase(.title)], to: "the bends")
    #expect(result == TextTransform.changeCase("the bends", to: .title))
}

@Test func changeCaseOnAlreadyCorrectCaseIsUnchanged() {
    let result = ValueTransform.apply([.changeCase(.upper)], to: "OK COMPUTER")
    #expect(result == "OK COMPUTER")
}

// MARK: - decodeHTMLEntities

@Test func decodeHTMLEntitiesDecodesNamedEntity() {
    let result = ValueTransform.apply([.decodeHTMLEntities], to: "Rock &amp; Roll")
    #expect(result == "Rock & Roll")
}

@Test func decodeHTMLEntitiesOnUnrecognizedEntityLeavesValueUnchanged() {
    let result = ValueTransform.apply([.decodeHTMLEntities], to: "&notanentity;")
    #expect(result == "&notanentity;")
}

@Test func decodeHTMLEntitiesDecodesNumericEntity() {
    let result = ValueTransform.apply([.decodeHTMLEntities], to: "Caf&#233;")
    #expect(result == "Café")
}

// MARK: - removeBracketed

@Test func removeBracketedRemovesRoundBracketSpan() {
    let result = ValueTransform.apply(
        [.removeBracketed(kinds: [.round])], to: "Album (Remastered 2011)"
    )
    #expect(result == "Album")
}

@Test func removeBracketedOnNestedBracketsLeavesValueUnchanged() {
    let input = "Album ((Live) Version)"
    let result = ValueTransform.apply([.removeBracketed(kinds: [.round])], to: input)
    #expect(result == input)
}

@Test func removeBracketedOnUnbalancedBracketsLeavesValueUnchanged() {
    let input = "Album (Live"
    let result = ValueTransform.apply([.removeBracketed(kinds: [.round])], to: input)
    #expect(result == input)
}

/// `kinds` can come from a decoded, user-authored source definition, and a JSON array
/// permits duplicates — this must not crash.
@Test func removeBracketedWithDuplicateKindsDoesNotCrash() {
    let result = ValueTransform.apply(
        [.removeBracketed(kinds: [.round, .round])], to: "Album (Remastered 2011)"
    )
    #expect(result == "Album")
}

// MARK: - mapValues

@Test func mapValuesSubstitutesOnExactMatch() {
    let result = ValueTransform.apply(
        [.mapValues(table: ["Rock": "Alternative Rock"])], to: "Rock"
    )
    #expect(result == "Alternative Rock")
}

@Test func mapValuesOnMissLeavesValuePassedThrough() {
    let result = ValueTransform.apply(
        [.mapValues(table: ["Rock": "Alternative Rock"])], to: "Jazz"
    )
    #expect(result == "Jazz")
}

// MARK: - resolveURL

@Test func resolveURLResolvesRelativePathAgainstBase() {
    let result = ValueTransform.apply(
        [.resolveURL(base: "https://example.com/api/")], to: "images/a.jpg"
    )
    #expect(result == "https://example.com/api/images/a.jpg")
}

@Test func resolveURLOnAlreadyAbsoluteURLLeavesValueUnchanged() {
    let result = ValueTransform.apply(
        [.resolveURL(base: "https://example.com/")], to: "https://cdn.example.com/a.jpg"
    )
    #expect(result == "https://cdn.example.com/a.jpg")
}

// MARK: - percentDecode

@Test func percentDecodeDecodesEscapedCharacters() {
    let result = ValueTransform.apply([.percentDecode], to: "The%20Bends")
    #expect(result == "The Bends")
}

@Test func percentDecodeOnPlainStringLeavesValueUnchanged() {
    let result = ValueTransform.apply([.percentDecode], to: "TheBends")
    #expect(result == "TheBends")
}

// MARK: - ordering

@Test func transformsComposeLeftToRight() {
    let transforms: [ValueTransform] = [
        .split(separator: " - ", index: 1), .trim(characters: nil), .changeCase(.title),
    ]
    let result = ValueTransform.apply(transforms, to: "Artist - the album title ")
    #expect(result == "The Album Title")
}

/// #42: numbers a hand-edited definition can hold don't crash the app or exhaust memory.
@Test func extremeNumbersInTransformsAreHandled() {
    #expect(ValueTransform
        .apply([.slice(offset: 1, count: Int.max)], to: "Radiohead") == "Radiohead")
    #expect(ValueTransform
        .apply([.slice(offset: Int.max, count: 1)], to: "Radiohead") == "Radiohead")
    #expect(ValueTransform.apply([.slice(offset: 1, count: 3)], to: "Radiohead") == "adi")
    #expect(!ValueTransform.slice(offset: 1, count: Int.max).label.isEmpty)
    #expect(ValueTransform.apply([.padLeft(width: Int.max, character: "0")], to: "7") == "7")
    #expect(ValueTransform.apply([.padLeft(width: 3, character: "0")], to: "7") == "007")
    #expect(ValueTransform.apply([.regexExtract(pattern: "(a)", group: -1)], to: "abc") == "abc")
    #expect(ValueTransform.apply([.regexExtract(pattern: "(a)", group: 5)], to: "abc") == "abc")
    #expect(ValueTransform.apply([.regexExtract(pattern: "(a)(b)", group: 2)], to: "abc") == "b")
}

/// #41: decoding stays linear on a value full of "&" with no ";" (11.5 s on 40k before),
/// and entities still decode.
@Test func htmlEntityDecodingIsLinear() {
    let hostile = String(repeating: "&", count: 40000)
    let clock = ContinuousClock()
    var result = ""
    let elapsed = clock
        .measure { result = ValueTransform.apply([.decodeHTMLEntities], to: hostile) }
    #expect(result == hostile)
    #expect(elapsed < .milliseconds(500))
    #expect(ValueTransform.apply(
        [.decodeHTMLEntities],
        to: "Rock &amp; Roll &#x1F3B8; &#233;t&eacute;"
    )
        == "Rock & Roll 🎸 ét&eacute;")
}

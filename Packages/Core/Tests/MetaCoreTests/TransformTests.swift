import Foundation
import Testing
@testable import MetaCore

// MARK: Import from filename (IMP)

@Test func importParsesTokensFromFilename() {
    let pattern = FilenameImportPattern("%track% - %artist% - %title%")
    let parsed = pattern.parse("01 - Adele - Hello")
    #expect(parsed["TRACKNUMBER"] == "01")
    #expect(parsed["ARTIST"] == "Adele")
    #expect(parsed["TITLE"] == "Hello")
}

@Test func importReturnsEmptyOnNoMatch() {
    let pattern = FilenameImportPattern("%track% - %title%")
    #expect(pattern.parse("no separators here").isEmpty)
}

@Test func importMatchesPathSegments() {
    let pattern = FilenameImportPattern("%album%/%title%")
    #expect(pattern.matchesPath)
    let parsed = pattern.parse("Greatest Hits/Hello")
    #expect(parsed["ALBUM"] == "Greatest Hits")
    #expect(parsed["TITLE"] == "Hello")
}

@Test func importTextIsFilenameOrPathTail() {
    let url = URL(fileURLWithPath: "/music/Adele/Greatest Hits/01 Hello.mp3")
    #expect(FilenameImportPattern("%track% %title%").text(for: url) == "01 Hello")
    #expect(FilenameImportPattern("%album%/%title%").text(for: url) == "Greatest Hits/01 Hello")
    #expect(FilenameImportPattern("%artist%/%album%/%title%").text(for: url)
        == "Adele/Greatest Hits/01 Hello")
}

// MARK: Case conversion (QA-02)

@Test func caseConversions() {
    #expect(TextTransform.changeCase("hello world", to: .upper) == "HELLO WORLD")
    #expect(TextTransform.changeCase("Hello World", to: .lower) == "hello world")
    #expect(TextTransform.changeCase("hello world", to: .title) == "Hello World")
    #expect(TextTransform.changeCase("hELLO. there", to: .sentence) == "Hello. there")
}

// #15: Title Case must preserve intentionally-cased words (camelCase, acronyms) instead
// of flattening them, while still capitalizing ordinary lowercase words.
@Test func titleCasePreservesIntentionalCasing() {
    #expect(TextTransform.changeCase("iTunes", to: .title) == "iTunes")
    #expect(TextTransform.changeCase("R.E.M.", to: .title) == "R.E.M.")
    #expect(TextTransform.changeCase("AC/DC", to: .title) == "AC/DC")
    #expect(TextTransform.changeCase("live at the bbc", to: .title) == "Live At The Bbc")
    #expect(TextTransform.changeCase("the McCartney years", to: .title) == "The McCartney Years")
    // garbage caps are still normalized (not treated as intentional)
    #expect(TextTransform.changeCase("hELLO", to: .title) == "Hello")
}

// #15: Sentence case preserves intentional casing (so iTunes/R.E.M. survive) but still
// lowercases ordinary words; the leading letter is capitalized unless the first word is
// intentionally cased.
@Test func sentenceCasePreservesIntentionalCasing() {
    #expect(TextTransform.changeCase("Live In Paris", to: .sentence) == "Live in paris")
    #expect(TextTransform.changeCase("iTunes rocks", to: .sentence) == "iTunes rocks")
    #expect(TextTransform.changeCase("best of R.E.M.", to: .sentence) == "Best of R.E.M.")
}

/// #15 (review): plain screaming-caps must still normalize — only *punctuated* acronyms
/// (R.E.M., AC/DC) count as intentional, not every all-caps word.
@Test func caseConversionNormalizesPlainAllCaps() {
    #expect(TextTransform.changeCase("THE BEATLES", to: .title) == "The Beatles")
    #expect(TextTransform.changeCase("HELLO WORLD", to: .sentence) == "Hello world")
    // punctuated acronyms are still preserved
    #expect(TextTransform
        .changeCase("THE BEATLES vs R.E.M.", to: .title) == "The Beatles Vs R.E.M.")
}

/// #15 (review): Title Case capitalizes subwords after hyphens/slashes/apostrophes, like
/// the prior .capitalized behavior.
@Test func titleCaseCapitalizesAfterInnerPunctuation() {
    #expect(TextTransform.changeCase("jean-luc ponty", to: .title) == "Jean-Luc Ponty")
    #expect(TextTransform.changeCase("o'brien", to: .title) == "O'Brien")
}

/// #90: a contraction's ending (one or two letters after an apostrophe) stays lowercase,
/// with a straight or a curly apostrophe; a longer run is a name part and is capitalized.
@Test func titleCaseKeepsContractionEndingsLowercase() {
    #expect(TextTransform.changeCase("don't stop me now", to: .title) == "Don't Stop Me Now")
    #expect(TextTransform
        .changeCase("it's i'm you're we've they'll he'd", to: .title)
        == "It's I'm You're We've They'll He'd")
    #expect(TextTransform.changeCase("IT\u{2019}S MY LIFE", to: .title) == "It\u{2019}s My Life")
    #expect(TextTransform.changeCase("rock 'n' roll", to: .title) == "Rock 'n' Roll")
    #expect(TextTransform.changeCase("d'angelo", to: .title) == "D'Angelo")
    // All capitals with an apostrophe is a contraction, not an acronym like R.E.M.
    #expect(TextTransform.changeCase("IT'S MY LIFE", to: .sentence) == "It's my life")
}

/// #15 (review): Sentence case must not flatten a camelCase word that owns the first
/// letter when the leading token has no letters.
@Test func sentenceCaseKeepsLeadingCamelCaseAfterSymbolToken() {
    #expect(TextTransform.changeCase("3 iTunes hits", to: .sentence) == "3 iTunes hits")
}

// MARK: Find & replace (QA-03)

/// One-shot find & replace through `TextTransform.Replacer`, the type the app uses.
private func findReplace(
    _ string: String, find: String, replace: String, regex: Bool,
    caseInsensitive: Bool = false, groupReferences: Bool = false, wholeField: Bool = false
) -> String {
    TextTransform.Replacer(
        find: find, replace: replace, regex: regex, caseInsensitive: caseInsensitive,
        groupReferences: groupReferences, wholeField: wholeField
    ).apply(string)
}

@Test func findReplaceLiteralAndRegex() {
    #expect(findReplace("a_b_c", find: "_", replace: "-", regex: false) == "a-b-c")
    #expect(findReplace("Track 01", find: #"\d+"#, replace: "", regex: true) == "Track ")
    #expect(
        findReplace(
            "FOO bar",
            find: "foo",
            replace: "x",
            regex: false,
            caseInsensitive: true
        )
            == "x bar"
    )
    // group reference in the replacement template — only when opted in (#13)
    #expect(
        findReplace(
            "Hello, World",
            find: #"(\w+), (\w+)"#,
            replace: "$2 $1",
            regex: true,
            groupReferences: true
        )
            == "World Hello"
    )
}

// #13: in regex mode, the replacement is literal by default so $ and \ are not
// treated as ICU template metacharacters (no silent data loss).
@Test func findReplaceRegexReplacementIsLiteralByDefault() {
    // literal $ must survive: 'price' → '$5.00', not '.00' (missing group $5)
    #expect(
        findReplace("price", find: "price", replace: "$5.00", regex: true) == "$5.00"
    )
    // literal backslash must survive verbatim
    #expect(
        findReplace("a", find: "a", replace: #"C:\x"#, regex: true) == #"C:\x"#
    )
    // a would-be group reference is inserted literally when refs are off
    #expect(
        findReplace("ab", find: "(a)(b)", replace: "$1", regex: true) == "$1"
    )
}

// #13: group references still work when explicitly enabled.
@Test func findReplaceRegexGroupReferencesWhenEnabled() {
    #expect(
        findReplace(
            "ab", find: "(a)(b)", replace: "$2$1", regex: true, groupReferences: true
        ) == "ba"
    )
}

// #18: a compiled import pattern reused across inputs matches one-shot parse.
@Test func compiledImportPatternReusedMatchesOneShot() {
    let pattern = FilenameImportPattern("%track% - %title%")
    let compiled = pattern.compiled()
    #expect(compiled?.parse("01 - Hello")["TITLE"] == "Hello")
    #expect(compiled?.parse("02 - World")["TITLE"] == "World")
    #expect(compiled?.parse("02 - World")["TRACKNUMBER"] == "02")
    // a token-less pattern doesn't compile
    #expect(FilenameImportPattern("no tokens").compiled() == nil)
}

// #18: a compiled Replacer reused across inputs gives the same result each time.
@Test func replacerReusedMatchesOneShot() {
    let replacer = TextTransform.Replacer(find: #"\d+"#, replace: "#", regex: true)
    #expect(replacer.apply("Track 01") == "Track #")
    #expect(replacer.apply("Disc 12") == "Disc #")
    // literal $ stays literal (group refs off by default)
    let literal = TextTransform.Replacer(find: "x", replace: "$1", regex: true)
    #expect(literal.apply("x") == "$1")
    // invalid regex is a no-op
    #expect(TextTransform.Replacer(find: "(", replace: "y", regex: true).apply("abc") == "abc")
}

@Test func findReplaceLeavesStringOnInvalidRegex() {
    #expect(findReplace("abc", find: "(", replace: "x", regex: true) == "abc")
}

/// TimeLimitedRegex's default maxInputLength is 100,000 UTF-16 units; over that, the
/// fail-soft contract (SRC-03) must return the input unchanged rather than truncating,
/// clearing, or partially applying the replacement.
@Test func findReplaceLeavesStringUnchangedOnOversizeInput() {
    let oversized = String(repeating: "a", count: 100_001)
    #expect(findReplace(oversized, find: "a", replace: "b", regex: true) == oversized)
}

@Test func wholeFieldLiteralMatchesOnlyTheEntireValue() {
    #expect(findReplace(
        "aaaaaa",
        find: "aaaaaa",
        replace: "X",
        regex: false,
        wholeField: true
    ) == "X")
    #expect(findReplace(
        "aaaaaaaa",
        find: "aaaaaa",
        replace: "X",
        regex: false,
        wholeField: true
    ) == "aaaaaaaa")
    #expect(findReplace("aaaaaaaa", find: "aaaaaa", replace: "X", regex: false) ==
        "Xaa") // unchanged default
}

@Test func wholeFieldRespectsIgnoreCase() {
    #expect(findReplace(
        "AAAAAA",
        find: "aaaaaa",
        replace: "X",
        regex: false,
        caseInsensitive: true,
        wholeField: true
    ) == "X")
    #expect(findReplace(
        "AAAAAA",
        find: "aaaaaa",
        replace: "X",
        regex: false,
        wholeField: true
    ) == "AAAAAA")
}

@Test func wholeFieldRegexMustMatchTheWholeValue() {
    #expect(findReplace(
        "ab",
        find: "a|ab",
        replace: "X",
        regex: true,
        wholeField: true
    ) == "X")
    #expect(findReplace(
        "abc",
        find: "a|ab",
        replace: "X",
        regex: true,
        wholeField: true
    ) == "abc")
    #expect(findReplace(
        "Smith, John",
        find: #"(\w+), (\w+)"#,
        replace: "$2 $1",
        regex: true,
        groupReferences: true,
        wholeField: true
    ) == "John Smith")
    #expect(findReplace(
        "Mr Smith, John",
        find: #"(\w+), (\w+)"#,
        replace: "$2 $1",
        regex: true,
        groupReferences: true,
        wholeField: true
    ) == "Mr Smith, John")
}

@Test func wholeFieldRegexDoesNotMatchBeforeATrailingNewline() {
    #expect(findReplace(
        "ab\n",
        find: "ab",
        replace: "X",
        regex: true,
        wholeField: true
    ) == "ab\n")
}

@Test func wholeFieldWithEmptyFindIsANoOp() {
    #expect(findReplace(
        "abc",
        find: "",
        replace: "X",
        regex: false,
        wholeField: true
    ) == "abc")
}

@Test func unbalancedRegexIsIgnoredWithWholeField() {
    #expect(findReplace(
        "b", find: "a)|(b", replace: "X", regex: true, wholeField: true
    ) == "b")
    #expect(findReplace(
        "ab", find: "a)|(b", replace: "X", regex: true, wholeField: true
    ) == "ab")
}

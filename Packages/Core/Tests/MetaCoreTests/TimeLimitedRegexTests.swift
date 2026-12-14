import Foundation
import Testing
@testable import MetaCore

@Test func completesNormalPattern() {
    let regex = TimeLimitedRegex(pattern: #"(\d+)"#)
    #expect(regex?.replace(in: "abc 42", template: "N") == .completed("abc N"))
}

@Test func invalidPatternReturnsNil() {
    #expect(TimeLimitedRegex(pattern: "(unclosed") == nil)
}

@Test func rejectsOversizeInputBeforeMatching() {
    let regex = TimeLimitedRegex(pattern: "a", maxInputLength: 10)
    #expect(regex?.replace(in: String(repeating: "a", count: 11), template: "b") == .inputTooLong)
}

/// Many-match case: the deadline is checked between matches, so this is the case the
/// timeout genuinely stops. The property that matters is that the synchronous call
/// terminates within a bound, not which outcome it returns.
@Test func stopsRunawayManyMatchWork() {
    let input = String(repeating: "a", count: 2_000_000)
    let regex = TimeLimitedRegex(
        pattern: "a",
        deadline: .milliseconds(20),
        maxInputLength: 5_000_000
    )
    let clock = ContinuousClock()
    var outcome: RegexOutcome<String>?
    let elapsed = clock.measure {
        outcome = regex?.replace(in: input, template: "bbbb")
    }
    #expect(outcome != nil)
    #expect(elapsed < .seconds(2))
}

/// Proves the deadline is actually enforced, not just that many-match work happens to
/// finish quickly on its own (2,000,000 'a' -> "bbbb" finishes in well under 2 seconds
/// even with no deadline at all, so the test above alone doesn't prove a timeout ever fires).
@Test func manyMatchWorkActuallyTimesOut() {
    let regex = TimeLimitedRegex(
        pattern: "a",
        deadline: .nanoseconds(1),
        maxInputLength: 5_000_000
    )
    let outcome = regex?.replace(in: String(repeating: "a", count: 2_000_000), template: "bbbb")
    #expect(outcome == .timedOut)
}

@Test func firstMatchExtractsGroup() {
    let regex = TimeLimitedRegex(pattern: #"^(\w+) - "#)
    #expect(regex?.firstMatch(in: "Artist - Album", group: 1) == .completed("Artist"))
}

/// No match anywhere in a large string: without .reportProgress the enumeration block is
/// never called for a non-matching scan, so the deadline check would be dead code. This
/// proves it's reachable.
@Test func firstMatchTimesOutOnLongNonMatchingScan() {
    let regex = TimeLimitedRegex(
        pattern: "zzz",
        deadline: .nanoseconds(1),
        maxInputLength: 20_000_000
    )
    let outcome = regex?.firstMatch(in: String(repeating: "a", count: 20_000_000), group: 0)
    #expect(outcome == .timedOut)
}

/// #35: a single catastrophically backtracking match in `replace` is stopped at the
/// deadline (it ran ~3 s before), and the same pattern then gives up at once.
@Test func replaceStopsACatastrophicMatch() throws {
    let regex = try #require(TimeLimitedRegex(pattern: "(a+)+$", deadline: .milliseconds(100)))
    let input = String(repeating: "a", count: 30) + "b"
    let clock = ContinuousClock()
    var outcome: RegexOutcome<String>?
    let first = clock.measure { outcome = regex.replace(in: input, template: "x") }
    #expect(outcome == .timedOut)
    #expect(first < .seconds(1))
    #expect(regex.hasTimedOut)

    let again = clock.measure { outcome = regex.replace(in: "aaa", template: "x") }
    #expect(outcome == .timedOut)
    #expect(again < .milliseconds(20))
}

/// #35: Find & Replace reports the timeout, and leaves the text as it was.
@Test func replacerReportsATimeout() {
    let replacer = TextTransform.Replacer(find: "(a+)+$", replace: "x", regex: true)
    let input = String(repeating: "a", count: 30) + "b"
    #expect(replacer.apply(input) == input)
    #expect(replacer.timedOut)
    #expect(!TextTransform.Replacer(find: "a", replace: "b", regex: true).timedOut)
}

/// #36: a filename-import pattern that would try every split of a long name stops at the
/// deadline (6.8 s per file before) and reports it; later files return at once.
@Test func filenameImportStopsASlowPattern() throws {
    let pattern = FilenameImportPattern("%a% %b% %c% %d% %e% %f% %g% %h%.x")
    let compiled = try #require(pattern.compiled())
    let name = Array(repeating: "word", count: 40).joined(separator: " ")
    let clock = ContinuousClock()
    var parsed: [String: String] = [:]
    let elapsed = clock.measure { parsed = compiled.parse(name) }
    #expect(parsed.isEmpty)
    #expect(elapsed < .seconds(1))
    #expect(compiled.timedOut)
    #expect(clock.measure { _ = compiled.parse(name) } < .milliseconds(20))

    // A pattern that matches is unaffected.
    #expect(FilenameImportPattern("%artist% - %title%").parse("Band - Song") == [
        "ARTIST": "Band", "TITLE": "Song",
    ])
}

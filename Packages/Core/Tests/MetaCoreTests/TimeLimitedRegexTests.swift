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

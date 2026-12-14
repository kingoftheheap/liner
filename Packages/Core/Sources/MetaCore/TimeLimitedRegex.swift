import Foundation
import Synchronization

/// The result of running a `TimeLimitedRegex` operation.
public enum RegexOutcome<T: Sendable>: Sendable {
    case completed(T)
    case timedOut
    case inputTooLong
}

extension RegexOutcome: Equatable where T: Equatable {}

/// A compiled `NSRegularExpression` bounded by an input-length cap and a deadline, so a
/// user-supplied pattern (QA-03, and later M7c custom source field extraction) can't hang
/// the caller or run away on adversarial input.
///
/// Every operation enumerates with `.reportProgress`, so the engine calls back while it is
/// still matching and the deadline stops even a single catastrophically backtracking match
/// (#35). Once one call times out, later calls on the same instance return `.timedOut`
/// at once: the pattern is too slow, and a preview over many files then costs one
/// deadline, not one per file (#35, #36).
public struct TimeLimitedRegex: Sendable {
    private let expression: NSRegularExpression
    private let deadline: Duration
    private let maxInputLength: Int
    private let tripWire = TripWire()

    /// Set once any call on this instance (or a copy) has timed out.
    public var hasTimedOut: Bool {
        tripWire.isTripped
    }

    private final class TripWire: Sendable {
        private let tripped = Mutex(false)
        var isTripped: Bool {
            tripped.withLock { $0 }
        }

        func trip() {
            tripped.withLock { $0 = true }
        }
    }

    public init?(
        pattern: String,
        options: NSRegularExpression.Options = [],
        deadline: Duration = .milliseconds(250),
        maxInputLength: Int = 100_000
    ) {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: options) else {
            return nil
        }
        self.expression = expression
        self.deadline = deadline
        self.maxInputLength = maxInputLength
    }

    public func replace(in string: String, template: String) -> RegexOutcome<String> {
        guard string.utf16.count <= maxInputLength else { return .inputTooLong }
        guard !hasTimedOut else { return .timedOut }
        let deadlineInstant = ContinuousClock.now.advanced(by: deadline)
        let fullRange = NSRange(string.startIndex..., in: string)
        var result = ""
        var lastEnd = string.startIndex
        var didTimeOut = false

        // .reportProgress: see firstMatch. Without it a match that backtracks for seconds
        // never reached the deadline check (#35).
        expression.enumerateMatches(in: string, options: [.reportProgress], range: fullRange) {
            match, _, stop in
            if let match, let matchRange = Range(match.range, in: string) {
                result += string[lastEnd ..< matchRange.lowerBound]
                result += expression.replacementString(
                    for: match, in: string, offset: 0, template: template
                )
                lastEnd = matchRange.upperBound
            }
            if ContinuousClock.now >= deadlineInstant {
                didTimeOut = true
                stop.pointee = true
            }
        }

        if didTimeOut {
            tripWire.trip()
            return .timedOut
        }
        result += string[lastEnd...]
        return .completed(result)
    }

    public func firstMatch(in string: String, group: Int) -> RegexOutcome<String?> {
        switch firstMatchGroups(in: string) {
        case let .completed(groups):
            .completed(groups.flatMap { $0.indices.contains(group) ? $0[group] : nil })
        case .timedOut:
            .timedOut
        case .inputTooLong:
            .inputTooLong
        }
    }

    /// Every capture group of the first match (index 0 is the whole match; a group that
    /// took no part is nil), or nil when nothing matches.
    public func firstMatchGroups(in string: String) -> RegexOutcome<[String?]?> {
        guard string.utf16.count <= maxInputLength else { return .inputTooLong }
        guard !hasTimedOut else { return .timedOut }
        let deadlineInstant = ContinuousClock.now.advanced(by: deadline)
        let fullRange = NSRange(string.startIndex..., in: string)
        var found: [String?]?
        var didTimeOut = false

        // .reportProgress makes the engine call the block periodically with a nil match
        // while it's still scanning, not only on an actual match — without it, a pattern
        // with no match anywhere in `string` never calls the block at all, and the deadline
        // check below would be dead code.
        expression
            .enumerateMatches(in: string, options: [.reportProgress],
                              range: fullRange)
            { match, _, stop in
                if let match {
                    found = (0 ..< match.numberOfRanges).map {
                        Range(match.range(at: $0), in: string).map { String(string[$0]) }
                    }
                    stop.pointee = true
                    return
                }
                if ContinuousClock.now >= deadlineInstant {
                    didTimeOut = true
                    stop.pointee = true
                }
            }

        if let found {
            return .completed(found)
        }
        if didTimeOut {
            tripWire.trip()
            return .timedOut
        }
        return .completed(nil)
    }
}

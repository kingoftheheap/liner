import Foundation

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
/// The deadline is checked between matches during enumeration, so many-match runaway work
/// (e.g. a trivial pattern over a huge string) is genuinely stopped. A single
/// catastrophically-backtracking match cannot be preempted this way — `NSRegularExpression`
/// gives no mid-match cancellation hook — so `maxInputLength` is what contains that case.
public struct TimeLimitedRegex: Sendable {
    private let expression: NSRegularExpression
    private let deadline: Duration
    private let maxInputLength: Int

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
        let deadlineInstant = ContinuousClock.now.advanced(by: deadline)
        let fullRange = NSRange(string.startIndex..., in: string)
        var result = ""
        var lastEnd = string.startIndex
        var didTimeOut = false

        expression.enumerateMatches(in: string, options: [], range: fullRange) { match, _, stop in
            guard let match, let matchRange = Range(match.range, in: string) else { return }
            result += string[lastEnd ..< matchRange.lowerBound]
            result += expression.replacementString(
                for: match, in: string, offset: 0, template: template
            )
            lastEnd = matchRange.upperBound
            if ContinuousClock.now >= deadlineInstant {
                didTimeOut = true
                stop.pointee = true
            }
        }

        if didTimeOut {
            return .timedOut
        }
        result += string[lastEnd...]
        return .completed(result)
    }

    public func firstMatch(in string: String, group: Int) -> RegexOutcome<String?> {
        guard string.utf16.count <= maxInputLength else { return .inputTooLong }
        let deadlineInstant = ContinuousClock.now.advanced(by: deadline)
        let fullRange = NSRange(string.startIndex..., in: string)
        var found: String??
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
                    let groupRange = match.range(at: group)
                    found = Range(groupRange, in: string).map { String(string[$0]) }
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
            return .timedOut
        }
        return .completed(nil)
    }
}

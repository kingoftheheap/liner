import Foundation

/// Case styles for the case-conversion quick action (QA-02).
public enum LetterCase: String, Sendable, CaseIterable, Identifiable, Codable {
    case upper
    case lower
    case title
    case sentence

    public var id: String {
        rawValue
    }

    public var label: String {
        switch self {
        case .upper: "UPPERCASE"
        case .lower: "lowercase"
        case .title: "Title Case"
        case .sentence: "Sentence case"
        }
    }
}

/// One-off text transforms for quick actions (QA): case conversion (QA-02) and
/// find & replace, literal or regex (QA-03). Pure and portable.
public enum TextTransform {
    public static func changeCase(_ string: String, to letterCase: LetterCase) -> String {
        switch letterCase {
        case .upper:
            return string.uppercased()
        case .lower:
            return string.lowercased()
        case .title:
            // Capitalize ordinary words but leave intentionally-cased ones alone (#15).
            return mapWords(string) { word in
                intentionallyCased(word) ? String(word) : capitalizeWord(word)
            }
        case .sentence:
            // Lowercase ordinary words (preserving intentional casing), then capitalize
            // the leading letter unless the first word is itself intentionally cased (#15).
            let words = splitWords(string)
            var cased = words.map { intentionallyCased($0) ? String($0) : $0.lowercased() }
            // Capitalize the leading letter of the first letter-bearing word — unless that
            // word is itself intentionally cased (so "3 iTunes hits" keeps iTunes intact).
            if let wordIndex = words.firstIndex(where: { $0.contains(where: \.isLetter) }),
               !intentionallyCased(words[wordIndex]),
               let letterIndex = cased[wordIndex].firstIndex(where: { $0.isLetter })
            {
                cased[wordIndex].replaceSubrange(
                    letterIndex ... letterIndex, with: cased[wordIndex][letterIndex].uppercased()
                )
            }
            return cased.joined()
        }
    }

    /// A word "looks intentionally cased" and should be left untouched: camel/Pascal case
    /// (an uppercase letter past the first, followed by a lowercase — iTunes, McCartney) or
    /// a punctuated all-caps acronym (R.E.M., AC/DC). Plain screaming-caps (THE, HELLO) is
    /// NOT preserved — it normalizes like the previous `.capitalized` (#15).
    private static func intentionallyCased(_ word: Substring) -> Bool {
        let chars = Array(word)
        guard chars.count >= 2 else { return false }
        for i in 1 ..< (chars.count - 1) where chars[i].isUppercase && chars[i + 1].isLowercase {
            return true
        }
        let letters = chars.filter(\.isLetter)
        // An apostrophe makes a contraction (IT'S), not an acronym (#90).
        let hasInnerPunctuation = chars.contains {
            !$0.isLetter && !$0.isWhitespace && !apostrophes.contains($0)
        }
        return letters.count >= 2 && letters.allSatisfy(\.isUppercase) && hasInnerPunctuation
    }

    /// Title-cases a word: capitalizes the first letter of each run of letters — so
    /// subwords after hyphens/slashes/apostrophes get capitalized (Jean-Luc, O'Brien) —
    /// and lowercases the rest. A run of one or two letters after an apostrophe is a
    /// contraction's ending (it's, don't, you're, 'n') and stays lowercase (#90).
    private static func capitalizeWord(_ word: Substring) -> String {
        let chars = Array(word)
        var result = ""
        var index = 0
        while index < chars.count {
            guard chars[index].isLetter else {
                result.append(chars[index])
                index += 1
                continue
            }
            var end = index
            while end < chars.count, chars[end].isLetter {
                end += 1
            }
            let run = String(chars[index ..< end]).lowercased()
            let afterApostrophe = index > 0 && apostrophes.contains(chars[index - 1])
            if afterApostrophe, end - index <= 2 {
                result += run
            } else {
                result += run.prefix(1).uppercased() + run.dropFirst()
            }
            index = end
        }
        return result
    }

    private static let apostrophes: Set<Character> = ["'", "\u{2019}"]

    /// Splits on single spaces, keeping the separators (as empty strings between runs)
    /// so `joined()` reconstructs the original spacing.
    private static func splitWords(_ string: String) -> [Substring] {
        let parts = string.split(separator: " ", omittingEmptySubsequences: false)
        return Array(parts.flatMap { [$0, Substring(" ")] }.dropLast())
    }

    private static func mapWords(_ string: String, _ transform: (Substring) -> String) -> String {
        splitWords(string).map { $0 == " " ? " " : transform($0) }.joined()
    }

    /// Replaces occurrences of `find` with `replace`. When `regex` is true, `find` is
    /// an ICU regular expression. The replacement is treated as **literal** by default
    /// (so `$` and `\` insert as typed); set `groupReferences` to true to interpret it
    /// as an ICU template where `$1` inserts capture group 1 (#13). An invalid regex
    /// leaves the string unchanged. The regex (if any) is compiled once, so applying it
    /// to many strings — e.g. every value across a selection — doesn't recompile per
    /// call (#18).
    public struct Replacer: Sendable {
        private enum Kind {
            case identity
            case literal(find: String, replace: String, options: String.CompareOptions)
            case literalWhole(find: String, replace: String, options: String.CompareOptions)
            case regex(TimeLimitedRegex, template: String)
        }

        private let kind: Kind

        /// True once a regex replacement ran out of time (and left its text unchanged).
        public var timedOut: Bool {
            if case let .regex(timeLimited, _) = kind { return timeLimited.hasTimedOut }
            return false
        }

        public init(
            find: String, replace: String, regex: Bool,
            caseInsensitive: Bool = false, groupReferences: Bool = false,
            wholeField: Bool = false
        ) {
            guard !find.isEmpty else { kind = .identity; return }
            if regex {
                let options: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
                // The pattern must be valid on its own: `a)|(b` only compiles once wrapped, and
                // then escapes the whole-field anchors.
                if wholeField, TimeLimitedRegex(pattern: find, options: options) == nil {
                    kind = .identity
                    return
                }
                guard let timeLimited = TimeLimitedRegex(
                    pattern: wholeField ? "\\A(?:" + find + ")\\z" : find, options: options
                )
                else { kind = .identity; return } // invalid regex leaves strings unchanged
                let template = groupReferences
                    ? replace
                    : NSRegularExpression.escapedTemplate(for: replace)
                kind = .regex(timeLimited, template: template)
            } else {
                let options: String.CompareOptions = caseInsensitive ? [.caseInsensitive] : []
                kind = wholeField
                    ? .literalWhole(find: find, replace: replace, options: options)
                    : .literal(find: find, replace: replace, options: options)
            }
        }

        public func apply(_ string: String) -> String {
            switch kind {
            case .identity:
                string
            case let .literal(find, replace, options):
                string.replacingOccurrences(of: find, with: replace, options: options)
            case let .literalWhole(find, replace, options):
                string.compare(find, options: options) == .orderedSame ? replace : string
            case let .regex(timeLimited, template):
                switch timeLimited.replace(in: string, template: template) {
                case let .completed(result):
                    result
                case .timedOut, .inputTooLong:
                    string // consistent with "invalid regex leaves the string unchanged"
                }
            }
        }
    }
}

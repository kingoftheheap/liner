import Foundation

/// Parses tag values out of a filename or path using a `%token%` pattern — the
/// inverse of `RenamePattern` (IMP-01). Literal text between tokens is matched
/// verbatim; each token captures the text in its position. A pattern containing `/`
/// can match parent-folder segments too (IMP-03) when given a path tail.
public struct FilenameImportPattern: Sendable, Equatable {
    public let pattern: String

    public init(_ pattern: String) {
        self.pattern = pattern
    }

    /// Returns true if the pattern references parent folders (contains a `/`).
    public var matchesPath: Bool {
        pattern.contains("/")
    }

    /// The text to parse for `url`: the filename without extension, or, when the
    /// pattern contains `/`, the path tail with one component per `/` plus one.
    public func text(for url: URL) -> String {
        let path = url.deletingPathExtension()
        guard matchesPath else { return path.lastPathComponent }
        return path.pathComponents.suffix(pattern.count(where: { $0 == "/" }) + 1)
            .joined(separator: "/")
    }

    /// Parses `text` and returns the detected uppercase tag key → value for each
    /// token. Returns an empty dictionary when the pattern doesn't match. Convenience
    /// over `compiled(keyMap:)`; when parsing many texts with one pattern (e.g. a
    /// selection), compile once and reuse to avoid recompiling the regex (#18).
    public func parse(
        _ text: String,
        keyMap: [String: String] = RenamePattern.defaultKeyMap
    ) -> [String: String] {
        compiled(keyMap: keyMap)?.parse(text) ?? [:]
    }

    /// Builds the regex and key list once so the same pattern can parse many texts
    /// without recompiling. Returns nil if the pattern has no tokens or won't compile.
    public func compiled(keyMap: [String: String] = RenamePattern.defaultKeyMap) -> Compiled? {
        var fragments: [String] = []
        var keys: [String] = []
        var tokenFragmentIndices: [Int] = []

        var index = pattern.startIndex
        while index < pattern.endIndex {
            let char = pattern[index]
            if char == "%",
               let close = pattern[pattern.index(after: index)...].firstIndex(of: "%")
            {
                let token = pattern[pattern.index(after: index) ..< close].lowercased()
                keys.append(keyMap[token] ?? TagKey.normalized(token))
                fragments.append("(.+?)")
                tokenFragmentIndices.append(fragments.count - 1)
                index = pattern.index(after: close)
            } else {
                fragments.append(NSRegularExpression.escapedPattern(for: String(char)))
                index = pattern.index(after: index)
            }
        }

        guard !keys.isEmpty, let lastToken = tokenFragmentIndices.last else { return nil }
        fragments[lastToken] = "(.+)" // the final token matches greedily to the end

        let regexString = "^" + fragments.joined() + "$"
        // Time-limited: several `(.+?)` against a long name that doesn't match try every
        // split, which took seconds per file (#36).
        guard let regex = TimeLimitedRegex(pattern: regexString, options: [.caseInsensitive])
        else { return nil }
        return Compiled(regex: regex, keys: keys)
    }

    /// A pattern whose regex has already been compiled, so `parse` just matches.
    public struct Compiled: Sendable {
        let regex: TimeLimitedRegex
        let keys: [String]

        /// True once a parse ran out of time; later parses then return nothing at once.
        public var timedOut: Bool {
            regex.hasTimedOut
        }

        public func parse(_ text: String) -> [String: String] {
            guard case let .completed(groups?) = regex.firstMatchGroups(in: text),
                  groups.count == keys.count + 1 else { return [:] }

            var result: [String: String] = [:]
            for (position, key) in keys.enumerated() {
                guard let value = groups[position + 1]?.trimmingCharacters(in: .whitespaces)
                else { continue }
                if !value.isEmpty, result[key] == nil { result[key] = value }
            }
            return result
        }
    }
}

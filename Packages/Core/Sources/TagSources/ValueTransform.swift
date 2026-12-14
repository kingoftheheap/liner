import Foundation
import MetaCore

/// One kind per `ValueTransform` case, with no associated values — used by the editor's
/// chip picker to enumerate the closed set (M7c). `.join` is a real case here (and still
/// decodes/encodes normally) but the picker excludes it: no field path can produce a list
/// for it to collapse, since the validator rejects the `[]` wildcard that would create one,
/// so on a string it leaves the value unchanged.
public enum TransformKind: String, Codable, Sendable, CaseIterable {
    case trim, collapseWhitespace, replace, regexReplace, regexExtract, split, join, slice,
         padLeft, integer, date, changeCase, decodeHTMLEntities, removeBracketed, mapValues,
         resolveURL, percentDecode
}

/// The four bracket pairs `removeBracketed` recognizes.
public enum BracketKind: String, Codable, Sendable, CaseIterable {
    case round, square, curly, angle

    var open: Character {
        switch self {
        case .round: "("
        case .square: "["
        case .curly: "{"
        case .angle: "<"
        }
    }

    var close: Character {
        switch self {
        case .round: ")"
        case .square: "]"
        case .curly: "}"
        case .angle: ">"
        }
    }
}

/// A closed, finite set of value-cleanup transforms applied in order to a field extracted
/// from a custom online tag source's response (M7c, SRC-03). Deliberately not an evaluator
/// or a scripting hook — every transform is a named, fixed operation.
///
/// Every case fails soft: a transform that cannot do its job (uncompilable regex, timed-out
/// or over-length match, out-of-range index, unparseable date, ...) leaves the value
/// unchanged rather than returning empty or truncated output. Liner had P0 data-loss bugs in
/// M5 where transforms cleared tags instead of leaving them alone; a blank value reaching the
/// tag writer erases user metadata.
public enum ValueTransform: Codable, Sendable, Equatable {
    case trim(characters: String?)
    case collapseWhitespace
    case replace(find: String, with: String)
    case regexReplace(pattern: String, with: String)
    case regexExtract(pattern: String, group: Int)
    case split(separator: String, index: Int)
    case join(separator: String)
    case slice(offset: Int, count: Int?)
    case padLeft(width: Int, character: String)
    case integer
    case date(output: String)
    case changeCase(LetterCase)
    case decodeHTMLEntities
    case removeBracketed(kinds: [BracketKind])
    case mapValues(table: [String: String])
    case resolveURL(base: String)
    case percentDecode

    public var kind: TransformKind {
        switch self {
        case .trim: .trim
        case .collapseWhitespace: .collapseWhitespace
        case .replace: .replace
        case .regexReplace: .regexReplace
        case .regexExtract: .regexExtract
        case .split: .split
        case .join: .join
        case .slice: .slice
        case .padLeft: .padLeft
        case .integer: .integer
        case .date: .date
        case .changeCase: .changeCase
        case .decodeHTMLEntities: .decodeHTMLEntities
        case .removeBracketed: .removeBracketed
        case .mapValues: .mapValues
        case .resolveURL: .resolveURL
        case .percentDecode: .percentDecode
        }
    }

    public var label: String {
        switch self {
        case .trim: "Trim"
        case .collapseWhitespace: "Collapse Whitespace"
        case let .replace(find, _): "Replace \"\(find)\""
        case let .regexReplace(pattern, _): "Regex Replace /\(pattern)/"
        case let .regexExtract(pattern, _): "Regex Extract /\(pattern)/"
        case let .split(separator, index): "Split \"\(separator)\" [\(index)]"
        case let .join(separator): "Join \"\(separator)\""
        case let .slice(offset, count):
            // Overflow-safe: a hand-edited definition can hold any Int (#42).
            "Slice \(offset)\(count.map { "..<\(offset.addingReportingOverflow($0).partialValue)" } ?? "...")"
        case let .padLeft(width, _): "Pad Left to \(width)"
        case .integer: "Extract Integer"
        case let .date(output): "Date (\(output))"
        case let .changeCase(letterCase): "Change Case (\(letterCase.label))"
        case .decodeHTMLEntities: "Decode HTML Entities"
        case let .removeBracketed(kinds):
            "Remove Bracketed (\(kinds.map(\.rawValue).joined(separator: ", ")))"
        case .mapValues: "Map Values"
        case let .resolveURL(base): "Resolve URL (\(base))"
        case .percentDecode: "Percent Decode"
        }
    }

    /// Applies `transforms` in order, left to right — each transform sees the previous
    /// one's output.
    public static func apply(_ transforms: [ValueTransform], to value: String) -> String {
        transforms.reduce(value) { $1.applyToString($0) }
    }

    private func applyToString(_ string: String) -> String {
        switch self {
        case let .trim(characters):
            let set = characters.map(CharacterSet.init(charactersIn:)) ?? .whitespacesAndNewlines
            return string.trimmingCharacters(in: set)

        case .collapseWhitespace:
            return string.components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")

        case let .replace(find, with):
            guard !find.isEmpty else { return string }
            return string.replacingOccurrences(of: find, with: with)

        case let .regexReplace(pattern, with):
            guard let regex = TimeLimitedRegex(pattern: pattern) else { return string }
            switch regex.replace(in: string, template: with) {
            case let .completed(result): return result
            case .timedOut, .inputTooLong: return string
            }

        case let .regexExtract(pattern, group):
            guard let regex = TimeLimitedRegex(pattern: pattern) else { return string }
            switch regex.firstMatch(in: string, group: group) {
            case let .completed(match): return match ?? string
            case .timedOut, .inputTooLong: return string
            }

        case let .split(separator, index):
            guard !separator.isEmpty, index >= 0 else { return string }
            let parts = string.components(separatedBy: separator)
            guard parts.indices.contains(index) else { return string }
            return parts[index]

        case .join:
            // A string has nothing to join; no field path produces a list.
            return string

        case let .slice(offset, count):
            guard offset >= 0, offset <= string.count else { return string }
            let start = string.index(string.startIndex, offsetBy: offset)
            guard let count else { return String(string[start...]) }
            // `count <= remaining`, not `offset + count <= string.count`: the sum traps on
            // overflow for a huge count (#42).
            guard count >= 0, count <= string.count - offset else { return string }
            let end = string.index(start, offsetBy: count)
            return String(string[start ..< end])

        case let .padLeft(width, character):
            // A pad is for numbers like track 7 → 007; a huge width would build a string that
            // size and run out of memory (#42).
            guard let padCharacter = character.first, string.count < width, width <= 1000
            else { return string }
            return String(repeating: String(padCharacter), count: width - string.count) + string

        case .integer:
            guard let range = string.range(of: #"-?\d+"#, options: .regularExpression) else {
                return string
            }
            return String(string[range])

        case let .date(output):
            guard let date = Self.parseDate(string) else { return string }
            return Self.formatDate(date, output: output)

        case let .changeCase(letterCase):
            return TextTransform.changeCase(string, to: letterCase)

        case .decodeHTMLEntities:
            return Self.decodeHTMLEntities(string)

        case let .removeBracketed(kinds):
            return Self.removeBracketed(string, kinds: kinds)

        case let .mapValues(table):
            return table[string] ?? string

        case let .resolveURL(base):
            return Self.resolveURL(string, base: base)

        case .percentDecode:
            return string.removingPercentEncoding ?? string
        }
    }

    // MARK: - date

    private static let fallbackDateFormats = ["yyyy-MM-dd", "yyyy/MM/dd", "MM/dd/yyyy", "yyyy"]

    private static func parseDate(_ string: String) -> Date? {
        let fractionalISO = ISO8601DateFormatter()
        fractionalISO.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractionalISO.date(from: string) {
            return date
        }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: string) {
            return date
        }

        for format in fallbackDateFormats {
            let formatter = fixedFormatter(format)
            if let date = formatter.date(from: string) {
                return date
            }
        }
        return nil
    }

    private static func formatDate(_ date: Date, output: String) -> String {
        fixedFormatter(output).string(from: date)
    }

    /// A `DateFormatter` pinned to a fixed locale and time zone so the same custom-source
    /// definition produces the same tag value on every machine, regardless of the user's
    /// region settings.
    private static func fixedFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.isLenient = false
        formatter.dateFormat = format
        return formatter
    }

    // MARK: - decodeHTMLEntities

    private static let namedEntities: [Substring: Character] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
    ]

    private static func decodeHTMLEntities(_ string: String) -> String {
        guard string.contains("&") else { return string }
        var result = ""
        var index = string.startIndex
        while index < string.endIndex {
            let character = string[index]
            // Look for the ";" only within an entity's length (the longest, "&#x10FFFF;", is
            // 10): searching to the end for every "&" took quadratic time (#41).
            if character == "&", let semicolon = string[index...].prefix(12).firstIndex(of: ";"),
               let decoded = decodedEntity(string[string.index(after: index) ..< semicolon])
            {
                result.append(decoded)
                index = string.index(after: semicolon)
                continue
            }
            result.append(character)
            index = string.index(after: index)
        }
        return result
    }

    private static func decodedEntity(_ entity: Substring) -> Character? {
        if let named = namedEntities[entity] {
            return named
        }
        if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
            guard let code = UInt32(entity.dropFirst(2), radix: 16),
                  let scalar = Unicode.Scalar(code)
            else { return nil }
            return Character(scalar)
        }
        if entity.hasPrefix("#") {
            guard let code = UInt32(entity.dropFirst(1)), let scalar = Unicode.Scalar(code)
            else { return nil }
            return Character(scalar)
        }
        return nil
    }

    // MARK: - removeBracketed

    /// Removes balanced, non-nested bracketed spans of the given kinds and collapses the
    /// resulting whitespace. Nesting (even of the same kind) and unbalanced brackets leave
    /// the value unchanged rather than risk mangled output.
    private static func removeBracketed(_ string: String, kinds: [BracketKind]) -> String {
        guard !kinds.isEmpty else { return string }
        // Built with plain assignment, not Dictionary(uniqueKeysWithValues:), because
        // `kinds` is caller-supplied (e.g. decoded from a user's source definition) and may
        // contain duplicates — uniqueKeysWithValues would trap on that.
        var openToKind: [Character: BracketKind] = [:]
        var closeToOpen: [Character: Character] = [:]
        for kind in kinds {
            openToKind[kind.open] = kind
            closeToOpen[kind.close] = kind.open
        }

        var result = ""
        var openCharacter: Character?
        for character in string {
            if let open = openCharacter {
                if openToKind[character] != nil {
                    return string // nested bracket span: bail rather than mangle
                }
                if let matchingOpen = closeToOpen[character] {
                    guard matchingOpen == open else { return string } // mismatched kind
                    openCharacter = nil
                }
            } else if openToKind[character] != nil {
                openCharacter = character
            } else {
                result.append(character)
            }
        }
        guard openCharacter == nil else { return string } // unclosed bracket
        return result.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    }

    // MARK: - resolveURL

    private static func resolveURL(_ string: String, base: String) -> String {
        if let existing = URL(string: string), existing.scheme != nil {
            return string
        }
        guard let baseURL = URL(string: base), let resolved = URL(
            string: string,
            relativeTo: baseURL
        )
        else { return string }
        return resolved.absoluteURL.absoluteString
    }
}

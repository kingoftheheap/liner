import Foundation

/// A small key path into a JSON value tree (as produced by `JSONSerialization`), used by
/// `CustomTagSource` (M7c) to pull a value out of a declarative, user-defined source's
/// response. Deliberately not JSONPath: dot-separated keys, `[n]` for a fixed index, and
/// `[]` for "the array at this key" (only meaningful via `resolveArray`, for `resultsPath`).
/// An optional leading `$.` is accepted and ignored.
///
/// Resolution is total: a missing key, a JSON `null`, a type mismatch, or an out-of-range
/// index all yield no value rather than an error. Only parsing a malformed path string can
/// fail — that's what lets a partly-wrong user definition still return the fields that do
/// resolve instead of failing wholesale.
public struct ValuePath: Codable, Sendable, Equatable, CustomStringConvertible {
    public enum ValuePathError: Error, Equatable {
        case empty
        case malformed(String)
    }

    private enum Component: Sendable, Equatable {
        case key(String)
        case index(Int)
        case wildcard
    }

    private let components: [Component]
    public let description: String

    public init(_ text: String) throws {
        guard !text.isEmpty else { throw ValuePathError.empty }
        var text = text
        if text.hasPrefix("$.") {
            text.removeFirst(2)
        }
        guard !text.isEmpty else { throw ValuePathError.empty }
        components = try Self.parse(text)
        description = text
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        try self.init(text)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }

    public var containsArrayWildcard: Bool {
        components.contains { component in
            if case .wildcard = component {
                return true
            }
            return false
        }
    }

    public func resolve(_ json: Any) -> Any? {
        var current: Any? = json
        for component in components {
            guard let value = current else { return nil }
            current = Self.step(value, component)
        }
        if current is NSNull {
            return nil
        }
        return current
    }

    public func resolveArray(_ json: Any) -> [Any] {
        resolve(json) as? [Any] ?? []
    }

    private static func step(_ value: Any, _ component: Component) -> Any? {
        switch component {
        case let .key(key):
            // A `null` here needs no check: the next step can't step into it, and
            // `resolve` drops a terminal one.
            return (value as? [String: Any])?[key]
        case let .index(index):
            guard let array = value as? [Any], array.indices.contains(index) else { return nil }
            return array[index]
        case .wildcard:
            return value as? [Any]
        }
    }

    private static func parse(_ text: String) throws -> [Component] {
        var components: [Component] = []
        for segment in text.split(separator: ".", omittingEmptySubsequences: false) {
            guard !segment.isEmpty else {
                throw ValuePathError.malformed(text)
            }
            var remainder = Substring(segment)
            let key = remainder.prefix { $0 != "[" }
            guard !key.isEmpty else {
                throw ValuePathError.malformed(text)
            }
            components.append(.key(String(key)))
            remainder = remainder.dropFirst(key.count)
            while !remainder.isEmpty {
                guard remainder.first == "[", let closeIndex = remainder.firstIndex(of: "]") else {
                    throw ValuePathError.malformed(text)
                }
                let inside = remainder[remainder.index(after: remainder.startIndex) ..< closeIndex]
                if inside.isEmpty {
                    components.append(.wildcard)
                } else if let index = Int(inside), index >= 0 {
                    components.append(.index(index))
                } else {
                    throw ValuePathError.malformed(text)
                }
                remainder = remainder[remainder.index(after: closeIndex)...]
            }
        }
        return components
    }
}

import Foundation

/// Renders a path from a track's tags using `%token%` placeholders, e.g.
/// `"%albumartist%/%album%/%track% - %title%"`. This is the shared pattern engine
/// (REN-01); filename import (IMP) and tag→tag copy (CPY) will reuse the tokenizer.
///
/// Substituted tag values are sanitized so they can't inject path separators, while
/// literal `/` in the pattern is preserved to create subfolders (REN-02). Unknown or
/// missing tokens resolve to an empty string. A `%` that doesn't start a `%name%`
/// token is literal text.
public struct RenamePattern: Sendable, Equatable {
    public let pattern: String

    public init(_ pattern: String) {
        self.pattern = pattern
    }

    /// Named patterns offered in the Rename sheet's Presets menu, in menu order.
    public static let presets: [(name: String, pattern: String)] = [
        ("Track. Title", "%track%. %title%"),
        ("Audiobook", "%track%. %chaptertitle%"),
        ("Artist - Title", "%artist% - %title%"),
    ]

    /// Maps lowercase pattern tokens to standardized (uppercase) tag keys.
    public static let defaultKeyMap: [String: String] = [
        "title": TagKey.title,
        "artist": TagKey.artist,
        "album": TagKey.album,
        "albumartist": TagKey.albumArtist,
        "album_artist": TagKey.albumArtist,
        "date": TagKey.date,
        "year": TagKey.date,
        "track": TagKey.track,
        "tracknumber": TagKey.track,
        "disc": TagKey.disc,
        "discnumber": TagKey.disc,
        "genre": TagKey.genre,
        "composer": TagKey.composer,
        "comment": TagKey.comment,
    ]

    /// Resolves the pattern against `tags`, returning a relative path without an
    /// extension. `/` characters originating in the pattern remain as folder
    /// separators; `/` inside a tag value is replaced.
    public func render(tags: TrackTags,
                       keyMap: [String: String] = RenamePattern.defaultKeyMap,
                       trackWidth: Int = 0) -> String
    {
        var output = ""
        var index = pattern.startIndex
        while index < pattern.endIndex {
            if let close = tokenClose(at: index) {
                let token = pattern[pattern.index(after: index) ..< close].lowercased()
                let value = Self.value(
                    for: token,
                    tags: tags,
                    keyMap: keyMap,
                    trackWidth: trackWidth
                )
                output += sanitizeFilename(value.replacingOccurrences(of: ": ", with: " - "))
                index = pattern.index(after: close)
            } else {
                output.append(pattern[index])
                index = pattern.index(after: index)
            }
        }
        return output
    }

    /// The pattern as a tag value (CPY-02, AG-02): each `%token%` becomes the field's first
    /// value, with no filename cleanup. A token outside the rename map names any field by
    /// its key (`%narrator%` reads NARRATOR). Nil when the pattern has tokens and every
    /// one of them is empty, so a file with none of the source fields keeps its value
    /// instead of getting only the literal text (#11). A pattern with no tokens is returned
    /// as is.
    public func renderValue(tags: TrackTags) -> String? {
        var output = ""
        var anyToken = false
        var anyValue = false
        var index = pattern.startIndex
        while index < pattern.endIndex {
            if let close = tokenClose(at: index) {
                let token = pattern[pattern.index(after: index) ..< close].lowercased()
                var value = Self.value(
                    for: token, tags: tags, keyMap: Self.defaultKeyMap, trackWidth: 0
                )
                if value.isEmpty, Self.defaultKeyMap[token] == nil, token != "chaptertitle" {
                    value = tags.first(token.uppercased()) ?? ""
                }
                anyToken = true
                anyValue = anyValue || !value.isEmpty
                output += value
                index = pattern.index(after: close)
            } else {
                output.append(pattern[index])
                index = pattern.index(after: index)
            }
        }
        return anyToken && !anyValue ? nil : output
    }

    /// If a token `%name%` (name of ASCII letters or `_`) starts at `index`, the index of
    /// its closing `%`. Any other `%` is literal text, so `"50% off %title%"` keeps its `%`.
    private func tokenClose(at index: String.Index) -> String.Index? {
        guard pattern[index] == "%" else { return nil }
        var cursor = pattern.index(after: index)
        while cursor < pattern.endIndex {
            let char = pattern[cursor]
            if char == "%" {
                return cursor > pattern.index(after: index) ? cursor : nil
            }
            guard char.isASCII, char.isLetter || char == "_" else { return nil }
            cursor = pattern.index(after: cursor)
        }
        return nil
    }

    private static func value(for token: String, tags: TrackTags,
                              keyMap: [String: String], trackWidth: Int) -> String
    {
        if token == "chaptertitle" {
            let title = tags.first(TagKey.title) ?? ""
            return chapterTitle(title)
        }
        let raw = keyMap[token].flatMap { tags.first($0) } ?? ""
        if token == "track" || token == "tracknumber" {
            let number = raw.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
                .first.map(String.init) ?? raw
            let trimmed = number.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty, trimmed.allSatisfy(\.isASCII), trimmed.allSatisfy(\.isNumber) {
                guard trackWidth > 0 else { return trimmed }
                // Pad by numeric value, so "001" in a small folder renders as "01".
                let digits = String(trimmed.drop(while: { $0 == "0" }))
                let value = digits.isEmpty ? "0" : digits
                return String(repeating: "0", count: max(0, trackWidth - value.count)) + value
            }
        }
        return raw
    }

    /// `"1. The First Day"`, `"1.The First Day"` and `"01. The First Day"` become
    /// `"Chapter 1 - The First Day"`; a digit right after the dot (`"1.5 Foo"`) and anything
    /// else is unchanged.
    private static func chapterTitle(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        guard let match = trimmed.wholeMatch(of: #/0*([0-9]+)\.(?![0-9])\s*(\S.*)/#) else {
            return title
        }
        return "Chapter \(match.1) - \(match.2)"
    }

    /// The pattern once per token with that token removed, together with the literal text
    /// after it (before it, for the last token), so `"%track%. %album% - %title%"` gives
    /// `"%track%. %title%"` for Album. Empty when there is at most one token.
    public var withEachTokenRemoved: [String] {
        var parts: [(text: String, isToken: Bool)] = []
        var literal = ""
        var index = pattern.startIndex
        while index < pattern.endIndex {
            if let close = tokenClose(at: index) {
                if !literal.isEmpty {
                    parts.append((literal, false)); literal = ""
                }
                let next = pattern.index(after: close)
                parts.append((String(pattern[index ..< next]), true))
                index = next
            } else {
                literal.append(pattern[index])
                index = pattern.index(after: index)
            }
        }
        if !literal.isEmpty {
            parts.append((literal, false))
        }
        let tokens = parts.indices.filter { parts[$0].isToken }
        guard tokens.count > 1, let lastToken = tokens.last else { return [] }
        return tokens.map { token in
            var dropped: Set<Int> = [token]
            if token != lastToken, token + 1 < parts.count, !parts[token + 1].isToken {
                dropped.insert(token + 1)
            } else if token > 0, !parts[token - 1].isToken {
                dropped.insert(token - 1)
            }
            return parts.indices.filter { !dropped.contains($0) }.map { parts[$0].text }.joined()
        }
    }

    /// True if the pattern contains at least one well-formed `%name%` token.
    public var hasToken: Bool {
        pattern.indices.contains { tokenClose(at: $0) != nil }
    }
}

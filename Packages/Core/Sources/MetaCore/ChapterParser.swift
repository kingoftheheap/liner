import Foundation

/// A chapter-like marker detected in a filename or tag title. Used to label and
/// (optionally) reorder tracks before numbering — the number itself is always
/// assigned sequentially, so detection never sets it directly.
public struct ChapterMarker: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case frontMatter // intro, prologue, preface, foreword, dedication
        case numbered(Int) // "Chapter 3", "Part 2"
        case backMatter // epilogue, afterword, credits
    }

    public let kind: Kind
    public let label: String

    /// Sort key so front matter precedes numbered chapters precedes back matter,
    /// numbered chapters ascending. Undetected tracks sort between numbered and back.
    public var sortKey: (Int, Int) {
        switch kind {
        case .frontMatter: (0, 0)
        case let .numbered(n): (1, n)
        case .backMatter: (3, 0)
        }
    }
}

/// Detects chapter / front-matter / back-matter markers in free text (a filename
/// stem or a title tag). Deterministic and pure — no audio.
public enum ChapterParser {
    private static let frontMatter = [
        "introduction", "intro", "prologue", "preface", "foreword", "dedication",
    ]
    private static let backMatter = [
        "epilogue", "afterword", "about the author", "credits", "acknowledg" /* -ments/-ements */,
    ]
    private static let numberKeywords = ["chapter", "part", "section", "book", "track", "disc"]
    private static let numberWords: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
        "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12,
        "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17,
        "eighteen": 18, "nineteen": 19, "twenty": 20,
    ]

    public static func detect(in text: String) -> ChapterMarker? {
        let lower = text.lowercased()

        for keyword in frontMatter where lower.contains(keyword) {
            return ChapterMarker(kind: .frontMatter, label: keyword.capitalized)
        }
        for keyword in backMatter where lower.contains(keyword) {
            return ChapterMarker(kind: .backMatter, label: keyword.capitalized)
        }

        for keyword in numberKeywords {
            // "chapter 12", "part #3", "section 4."
            if let n = firstNumber(after: keyword, in: lower, digits: true) {
                return ChapterMarker(kind: .numbered(n), label: "\(keyword.capitalized) \(n)")
            }
            // "chapter twelve"
            if let n = firstNumber(after: keyword, in: lower, digits: false) {
                return ChapterMarker(kind: .numbered(n), label: "\(keyword.capitalized) \(n)")
            }
        }
        return nil
    }

    /// Finds the number immediately following `keyword`. When `digits` is true it
    /// reads Arabic digits; otherwise it maps a following spelled number word.
    private static func firstNumber(after keyword: String, in lower: String, digits: Bool) -> Int? {
        var searchStart = lower.startIndex
        while let range = lower.range(of: keyword, range: searchStart ..< lower.endIndex) {
            var index = range.upperBound
            // skip separators: spaces, '#', '.', '-', ':'
            while index < lower.endIndex, " #.-:".contains(lower[index]) {
                index = lower.index(after: index)
            }
            if digits {
                var end = index
                while end < lower.endIndex, lower[end].isNumber {
                    end = lower.index(after: end)
                }
                if end > index, let n = Int(lower[index ..< end]) { return n }
            } else {
                var end = index
                while end < lower.endIndex, lower[end].isLetter {
                    end = lower.index(after: end)
                }
                if end > index, let n = numberWords[String(lower[index ..< end])] { return n }
            }
            searchStart = range.upperBound
        }
        return nil
    }
}

import Foundation

/// Hints derived from filenames: a trailing count ("book-03.mp3" -> 3) and a
/// search query ("some-book-03.mp3" -> "some book"). Fixed patterns only.
public enum FilenameHints {
    /// Digits at the end of the stem after a `-`, `_` or space.
    private static let separatedPattern = "[-_ ](\\d+)$"
    /// Digits at the end of the stem after a `-`, `_` or space, or directly after a letter.
    private static let gluedPattern = "(?:[-_ ]|(?<=\\p{L}))(\\d+)$"

    /// The number at the end of the filename stem, after a final `-`, `_` or space
    /// ("book-03") or directly after a letter ("Chapter12"), if any. A bare number
    /// ("2001.mp3") has no separator or letter before it and is not treated as a count.
    public static func trailingNumber(_ url: URL) -> Int? {
        trailingDigits(url, allowGlued: true).flatMap { Int($0) }
    }

    /// Filename numbers for ordering/numbering, only when usable: every URL has a
    /// trailing number and no two are equal (e.g. `Disc 1/Track 01` and
    /// `Disc 2/Track 01` make them unusable). A 4-digit year (1900–2099) on a file
    /// that is alone in its folder ("Dune - 1965.mp3"), or on every file
    /// ("Orwell-1949", "Orwell-1984"), is not a count. Nil otherwise.
    public static func uniqueTrailingNumbers(_ urls: [URL]) -> [URL: Int]? {
        var filesPerFolder: [URL: Int] = [:]
        for url in urls {
            filesPerFolder[url.deletingLastPathComponent(), default: 0] += 1
        }
        var numbers: [URL: Int] = [:]
        // A letter-glued number ("Chapter12") counts only across several files; on a lone
        // file it is more likely part of the title ("Catch22").
        let allowGlued = urls.count >= 2
        var allYears = true
        for url in urls {
            guard let digits = trailingDigits(url, allowGlued: allowGlued), let number = Int(digits) else { return nil }
            let aloneInFolder = filesPerFolder[url.deletingLastPathComponent()] == 1
            if aloneInFolder, digits.count == 4, (1900 ... 2099).contains(number) { return nil }
            numbers[url] = number
            if !(digits.count == 4 && (1900 ... 2099).contains(number)) { allYears = false }
        }
        // Every number looks like a year ("Orwell-1949", "Orwell-1984"): titles, not counts.
        if allYears { return nil }
        guard numbers.count == urls.count, Set(numbers.values).count == urls.count else { return nil }
        return numbers
    }

    /// True if the names number the files 1 by 1 in the given order ("book-01", "book-02";
    /// "CD1/Track 9", "CD2/Track 1"), so the order is the names' and not chance.
    public static func namesCountUp(_ urls: [URL]) -> Bool {
        numberSteps(urls).allSatisfy { $0 == 1 }
    }

    /// Like `namesCountUp`, but allows for missing and extra files: at least two thirds of the
    /// steps go up, by 10 at most.
    public static func namesMostlyCountUp(_ urls: [URL]) -> Bool {
        let steps = numberSteps(urls)
        return steps.count(where: { $0.map((1 ... 10).contains) ?? false }) * 3 >= steps.count * 2
    }

    /// For each file after the first, how far the first number that differs from the previous
    /// file's goes up; nil when no number differs.
    private static func numberSteps(_ urls: [URL]) -> [Int?] {
        let numbers = urls.map { url in
            url.deletingPathExtension().path.split(whereSeparator: { !("0" ... "9").contains($0) })
                .map { Int($0) }
        }
        return zip(numbers, numbers.dropFirst()).map { a, b in
            guard let (old, new) = zip(a, b).first(where: { $0 != $1 }), let old, let new else {
                return nil
            }
            return new - old
        }
    }

    /// A search query for the files: the text their names share (see `sharedQuery`), or, when
    /// they share nothing or only generic words and numbers (`track 01`, `Chapter12`, `01`),
    /// the name of the folder they're in (see `folderQuery`). If that says nothing either,
    /// the shared text, else the first file's name. Nil if none of them gives anything.
    public static func searchQuery(from urls: [URL]) -> String? {
        guard let first = urls.first else { return nil }
        let shared = sharedQuery(urls)
        // Under 3 characters is chance, not a title, unless it is one file's whole name ("It").
        let namesAgree = urls.count == 1 || shared.count >= 3
        if namesAgree, !isGeneric(shared) { return shared }
        if let folder = folderQuery(urls) { return folder }
        let query = namesAgree ? shared : cleanedQuery(first.deletingPathExtension().lastPathComponent)
        return query.isEmpty ? nil : query
    }

    /// The longest common prefix of the URLs' stems, with trailing separators and a
    /// `-NN`/`_NN`/` NN` suffix removed, `-`/`_` turned into spaces and whitespace
    /// collapsed. Empty if nothing is left.
    private static func sharedQuery(_ urls: [URL]) -> String {
        let stems = urls.map { $0.deletingPathExtension().lastPathComponent }
        guard var common = stems.first else { return "" }
        for stem in stems.dropFirst() { common = commonPrefix(common, stem) }
        return cleanedQuery(common)
    }

    /// Words that say nothing about which book or album the files are.
    private static let genericWords: Set<String> = [
        "track", "tracks", "chapter", "chapters", "ch", "chap", "part", "pt", "disc", "disk",
        "cd", "side", "vol", "volume", "audio", "audiobook", "audiobooks", "file", "files",
        "untitled", "unknown", "mp3", "m4a", "m4b", "new", "folder", "downloads", "desktop",
        "documents", "music", "books",
    ]

    /// Folder words that mark one disc or part of a book, so the folder above is the book.
    private static let discWords: Set<String> = ["cd", "disc", "disk", "part", "pt", "side", "vol", "volume"]

    /// The lowercased letter runs of `text` (`"Chapter12"` → `["chapter"]`).
    private static func words(_ text: String) -> [String] {
        text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
    }

    /// True if `text` is only generic words and numbers.
    private static func isGeneric(_ text: String) -> Bool {
        words(text).allSatisfy(genericWords.contains)
    }

    /// The name of the folder holding all the files, without `(...)`/`[...]`/`{...}` groups
    /// and with `-`/`_` turned into spaces. A disc folder (`CD1`, `Disc 2`) gives way to the
    /// folder above it. Nil if the name is generic (`Downloads`) or under 3 characters.
    private static func folderQuery(_ urls: [URL]) -> String? {
        let parents = urls.map { $0.deletingLastPathComponent().standardizedFileURL.pathComponents }
        guard var common = parents.first else { return nil }
        for components in parents.dropFirst() {
            common = Array(zip(common, components).prefix(while: { $0 == $1 }).map(\.0))
        }
        var name = folderName(common.last ?? "")
        let nameWords = words(name)
        if !nameWords.isEmpty, nameWords.allSatisfy(discWords.contains), common.count > 2 {
            name = folderName(common[common.count - 2])
        }
        guard name.count >= 3, !isGeneric(name) else { return nil }
        return name
    }

    private static func folderName(_ component: String) -> String {
        normalized(component.replacingOccurrences(
            of: "\\s*[\\(\\[\\{][^\\)\\]\\}]*[\\)\\]\\}]", with: " ", options: .regularExpression
        ))
    }

    /// The longest common prefix of two stems. A cut that falls inside a word (a letter on
    /// both sides of it in at least one stem: "The H|obbit" vs "The H|unger") backs up to the
    /// last `-`, `_` or space; a cut next to a digit ("Chapter|1") or at the end of the
    /// shorter stem followed by a separator ("my-book|-01") stays.
    private static func commonPrefix(_ a: String, _ b: String) -> String {
        let left = Array(a), right = Array(b)
        var count = 0
        while count < left.count, count < right.count, left[count] == right[count] { count += 1 }
        guard count > 0 else { return "" }
        let midWord = left[count - 1].isLetter
            && ((count < left.count && left[count].isLetter) || (count < right.count && right[count].isLetter))
        var end = count
        if midWord {
            while end > 0, !"-_ ".contains(left[end - 1]) { end -= 1 }
        }
        return String(left[..<end])
    }

    private static func cleanedQuery(_ text: String) -> String {
        var stem = text
        while let last = stem.last, "-_ ".contains(last) { stem.removeLast() }
        if let range = stem.range(of: separatedPattern, options: .regularExpression) {
            stem.removeSubrange(range)
        }
        return normalized(stem)
    }

    /// `-`/`_` turned into spaces, whitespace collapsed and trimmed.
    private static func normalized(_ text: String) -> String {
        text
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    /// The trailing digit run of the stem (without any separator), if it matches.
    private static func trailingDigits(_ url: URL, allowGlued: Bool) -> Substring? {
        let stem = url.deletingPathExtension().lastPathComponent
        guard let range = stem.range(of: allowGlued ? gluedPattern : separatedPattern, options: .regularExpression) else { return nil }
        let match = stem[range]
        if let first = match.first, "-_ ".contains(first) { return match.dropFirst() }
        return match
    }
}

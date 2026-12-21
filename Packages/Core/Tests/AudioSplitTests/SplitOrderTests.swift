import Foundation
import Testing
@testable import AudioSplit

/// The generated "book" in Fixtures/split, as in ChapterSplitterTests.
private enum Book {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // AudioSplitTests
        .appendingPathComponent("../../../../Fixtures/split").standardizedFileURL
    static let chapters = zip(["Opening", "One", "Two", "Three"], [3000, 14000, 5000, 8000])
        .map { SplitChapter(title: $0, lengthMs: $1) }

    static func files(_ kind: String) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(
            at: directory.appendingPathComponent(kind), includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix("Part") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

@Test(arguments: ["mono", "stereo", "stereo-vbr"])
func scrambledPartsGiveBackTheirOrder(kind: String) throws {
    let files = try Book.files(kind)
    for order in [[3, 1, 0, 2], [1, 0, 3, 2], [2, 3, 1, 0]] {
        #expect(try SplitOrder.suggest(files: order.map { files[$0] },
                                       chapters: Book.chapters)?.files == files)
    }
}

private func permutations(_ items: [Int]) -> [[Int]] {
    guard items.count > 1 else { return [items] }
    return items.flatMap { item in
        permutations(items.filter { $0 != item }).map { [item] + $0 }
    }
}

/// An order's cuts, measured without the search.
private struct Measured {
    let order: [Int]
    let moves: [Double]
    let missing: Int

    /// Largest minus smallest move; nil when a cut finds no pause.
    var spread: Double? {
        guard missing == 0, let high = moves.max(), let low = moves.min() else { return nil }
        return high - low
    }

    /// The smallest spread with one cut left out, which has to be the one with no pause.
    var looseSpread: Double? {
        guard missing <= 1, moves.count + missing > 3 else { return nil }
        let sorted = moves.sorted()
        if missing == 1 { return sorted[sorted.count - 1] - sorted[0] }
        return min(sorted[sorted.count - 2] - sorted[0], sorted[sorted.count - 1] - sorted[1])
    }
}

private func everyOrder(_ files: [URL], chapters: [SplitChapter]) throws -> [Measured] {
    let sources = try files.map(SplitSource.init)
    let schedule = try SplitSchedule(
        chapters: chapters, totalSeconds: sources.reduce(0) { $0 + $1.seconds },
        introMs: 0, outroMs: 0
    )
    var known: [String: Double?] = [:]
    return try permutations(Array(files.indices)).map { order in
        var moves: [Double] = []
        for window in 1 ..< chapters.count {
            let range = schedule.window(window)
            var pieces: [(file: Int, from: Double, to: Double)] = []
            var begin = 0.0
            for index in order {
                let end = begin + sources[index].seconds
                if range.lowerBound < end, range.upperBound > begin {
                    pieces.append((index, max(range.lowerBound, begin) - begin,
                                   min(range.upperBound, end) - begin))
                }
                begin = end
            }
            let key = "\(window) " + pieces
                .map { "\($0.file):\(Int(($0.from * 1000).rounded()))" }.joined(separator: " ")
            if known[key] == nil {
                let levels = try pieces.flatMap {
                    try PauseFinder.levels(sources[$0.file], from: $0.from, to: $0.to)
                }
                known[key] = .some(PauseFinder.find(levels).map {
                    range.lowerBound + $0.offset - schedule.boundaries[window]
                })
            }
            if let move = known[key] ?? nil { moves.append(move) }
        }
        return Measured(order: order, moves: moves, missing: chapters.count - 1 - moves.count)
    }
}

/// What `suggest` should give, worked out from every order.
private func expected(_ all: [Measured]) -> (order: [Int], spread: Double, next: Double)? {
    let complete = all.compactMap { one in one.spread.map { (one.order, $0) } }
        .sorted { $0.1 < $1.1 }
    guard complete.count > 1 else { return nil }
    let best = complete[0], next = complete[1].1
    let rival = all.filter { $0.order != best.0 }.compactMap(\.looseSpread).min()
    guard best.1 <= 1.5, next - best.1 >= 0.5, (rival ?? .infinity) > best.1 else { return nil }
    return (best.0, best.1, next)
}

@Test func theSearchFindsWhatTryingEveryOrderFinds() throws {
    let files = try Book.files("mono")
    let all = try everyOrder(files, chapters: Book.chapters)
    let right = try #require(expected(all))
    #expect(right.order == [0, 1, 2, 3])
    #expect(right.spread < 0.2)
    #expect(right.next > 1.5)

    let scrambled = [2, 0, 3, 1].map { files[$0] }
    let suggestion = try #require(try SplitOrder.suggest(files: scrambled,
                                                         chapters: Book.chapters))
    #expect(suggestion.files == files)
    // The evidence shown on the split screen is the search's own best and next spreads.
    #expect(abs(suggestion.spread - right.spread) < 0.02)
    #expect(abs(suggestion.nextSpread - right.next) < 0.02)
}

/// With six parts the search skips most orders; it must still agree with trying all 720.
@Test(arguments: [(UInt64(16), Int?.none), (18, nil), (1, nil), (2, nil), (4, 4), (37, 4)])
func theSearchAgreesOnSixParts(seed: UInt64, runsOn: Int?) throws {
    let book = try MadeUpBook(seed: seed, chapters: 8, parts: 6, runsOn: runsOn)
    defer { book.remove() }
    let right = try expected(everyOrder(book.parts, chapters: book.chapters))
    let suggestion = try SplitOrder.suggest(files: book.parts.reversed(), chapters: book.chapters)
    #expect(suggestion?.files == right?.order.map { book.parts[$0] })
    if let suggestion, let right {
        #expect(abs(suggestion.spread - right.spread) < 0.02)
        #expect(abs(suggestion.nextSpread - right.next) < 0.02)
    }
}

/// When a chapter starts with no pause before it, its cut finds nothing or a pause between
/// two sentences. The right order then looks wrong, and a wrong one must not take its place.
@Test(arguments: [(UInt64(149), 7, 5, 3), (84, 6, 4, 3), (309, 6, 4, 3), // finds nothing
                  (207, 7, 5, 3), (88, 8, 5, 4), (214, 6, 4, 3)]) // finds another pause
func aChapterThatRunsOnGivesNoWrongOrder(seed: UInt64, chapters: Int, parts: Int,
                                         runsOn: Int) throws
{
    let book = try MadeUpBook(seed: seed, chapters: chapters, parts: parts, runsOn: runsOn)
    defer { book.remove() }
    let suggestion = try SplitOrder.suggest(files: book.parts.reversed(), chapters: book.chapters)
    #expect(suggestion == nil || suggestion?.files == book.parts)
}

@Test func onlyAClearWinnerIsSuggested() {
    #expect(SplitOrder.isClear(best: 0.11, next: 1.91))
    #expect(!SplitOrder.isClear(best: 0.4, next: nil)) // only one valid order
    #expect(!SplitOrder.isClear(best: 1.6, next: 4)) // too uneven
    #expect(!SplitOrder.isClear(best: 0.5, next: 0.9)) // two close orders
    #expect(SplitOrder.isClear(best: 1.5, next: 2.0)) // limits included
}

@Test func tooFewOrTooManyFilesGiveNoSuggestion() throws {
    let files = try Book.files("mono")
    #expect(try SplitOrder.suggest(files: [files[0]], chapters: Book.chapters) == nil)
    let missing = (0 ..< 9).map { URL(fileURLWithPath: "/nonexistent/Part \($0).mp3") }
    #expect(try SplitOrder.suggest(files: missing, chapters: Book.chapters) == nil)
}

@Test func fewerThanThreeCutsGiveNoSuggestion() throws {
    let files = try Book.files("mono")
    let pair = Array(files.prefix(2))
    let total = try pair.map(SplitSource.init).reduce(0) { $0 + $1.seconds }
    let half = Int(total * 500)
    let chapters = [SplitChapter(title: "A", lengthMs: half),
                    SplitChapter(title: "B", lengthMs: half)]
    #expect(try SplitOrder.suggest(files: pair, chapters: chapters) == nil)
}

@Test func filesThatCannotBeSplitAreRefusedTheSameWay() throws {
    let mono = try Book.files("mono"), stereo = try Book.files("stereo")
    #expect(throws: SplitError.mixedFormats) {
        try SplitOrder.suggest(files: [mono[0], stereo[1], mono[2], mono[3]],
                               chapters: Book.chapters)
    }
    #expect {
        try SplitOrder.suggest(files: Array(mono.prefix(3)), chapters: Book.chapters)
    } throws: { error in
        if case .lengthMismatch = error as? SplitError { return true }
        return false
    }
}

@Test func aCancelledSearchStops() async throws {
    let files = try Book.files("mono").reversed().map(\.self)
    let task = Task { try SplitOrder.suggest(files: files, chapters: Book.chapters) }
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
}

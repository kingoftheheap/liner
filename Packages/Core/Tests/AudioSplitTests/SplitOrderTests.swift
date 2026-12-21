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

@Test func theSearchFindsWhatTryingEveryOrderFinds() throws {
    let files = try Book.files("mono")
    let sources = try files.map(SplitSource.init)
    let schedule = try SplitSchedule(
        chapters: Book.chapters, totalSeconds: sources.reduce(0) { $0 + $1.seconds },
        introMs: 0, outroMs: 0
    )
    var spreads: [(order: [Int], spread: Double)] = []
    for order in permutations([0, 1, 2, 3]) {
        var moves: [Double] = []
        for window in 1 ..< Book.chapters.count {
            let range = schedule.window(window)
            var levels: [Double] = []
            var begin = 0.0
            for index in order {
                let end = begin + sources[index].seconds
                if range.lowerBound < end, range.upperBound > begin {
                    levels += try PauseFinder.levels(
                        sources[index], from: max(range.lowerBound, begin) - begin,
                        to: min(range.upperBound, end) - begin
                    )
                }
                begin = end
            }
            if let found = PauseFinder.find(levels) {
                moves.append(range.lowerBound + found.offset - schedule.boundaries[window])
            }
        }
        // A cut that finds no pause rules the order out.
        guard moves.count == Book.chapters.count - 1,
              let high = moves.max(), let low = moves.min() else { continue }
        spreads.append((order, high - low))
    }
    spreads.sort { $0.spread < $1.spread }
    #expect(spreads.first?.order == [0, 1, 2, 3])
    #expect((spreads.first?.spread ?? 9) < 0.2)
    #expect((spreads.dropFirst().first?.spread ?? 0) > 1.5)

    let scrambled = [2, 0, 3, 1].map { files[$0] }
    let suggestion = try #require(try SplitOrder.suggest(files: scrambled,
                                                         chapters: Book.chapters))
    #expect(suggestion.files == files)
    // The evidence shown on the split screen is the search's own best and next spreads.
    #expect(abs(suggestion.spread - (spreads.first?.spread ?? 0)) < 0.02)
    #expect(abs(suggestion.nextSpread - (spreads.dropFirst().first?.spread ?? 0)) < 0.02)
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

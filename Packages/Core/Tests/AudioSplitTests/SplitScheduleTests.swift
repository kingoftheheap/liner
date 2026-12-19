import Foundation
import Testing
@testable import AudioSplit

private func chapters(_ lengths: [Int]) -> [SplitChapter] {
    lengths.map { SplitChapter(title: "", lengthMs: $0) }
}

@Test func startsAddUpTheChapterLengths() throws {
    // The case from #61: 6 files against an opening title and 7 chapters.
    let lengths = [23000, 3_170_000, 3_746_000, 4_020_000, 3_620_000, 4_224_000, 4_285_000,
                   3_000_000]
    let total = Double(lengths.reduce(0, +)) / 1000
    let schedule = try SplitSchedule(chapters: chapters(lengths), totalSeconds: total,
                                     introMs: 0, outroMs: 0)
    #expect(schedule.boundaries == [0, 23, 3193, 6939, 10959, 14579, 18803, 23088, 26088])
    #expect(schedule.difference == 0)
}

/// The files may hold the publisher's opening, its closing, both or neither.
@Test(arguments: [(60.0, 20.0), (58.0, 18.0), (55.0, 20.0), (53.0, 18.0)])
func publisherOpeningAndClosingAreFoundByLength(total: Double, secondStart: Double) throws {
    let schedule = try SplitSchedule(chapters: chapters([20000, 40000]), totalSeconds: total,
                                     introMs: 2000, outroMs: 5000)
    #expect(schedule.boundaries == [0, secondStart, total])
    #expect(schedule.difference == 0)
}

@Test func aDifferentTotalLengthIsRefused() {
    #expect(throws: SplitError.lengthMismatch(differenceMs: 252_000)) {
        try SplitSchedule(chapters: chapters([60000, 60000]), totalSeconds: 372,
                          introMs: 0, outroMs: 0)
    }
    #expect(throws: SplitError.lengthMismatch(differenceMs: -5100)) {
        try SplitSchedule(chapters: chapters([60000, 60000]), totalSeconds: 114.9,
                          introMs: 0, outroMs: 0)
    }
}

@Test func unusableChapterListsAreRefused() {
    for lengths in [[], [60000, 0], [60000, -5]] {
        #expect(throws: SplitError.noChapterLengths) {
            try SplitSchedule(chapters: chapters(lengths), totalSeconds: 60,
                              introMs: 0, outroMs: 0)
        }
    }
    // The opening is longer than the first chapter, so the second would start before 0.
    #expect(throws: SplitError.noChapterLengths) {
        try SplitSchedule(chapters: chapters([1000, 60000]), totalSeconds: 58,
                          introMs: 3000, outroMs: 0)
    }
}

/// Short chapters: windows stay apart, so cuts can't swap or meet.
@Test func searchWindowsNeverOverlap() throws {
    let schedule = try SplitSchedule(chapters: chapters([4000, 2000, 1000, 30000]),
                                     totalSeconds: 39, introMs: 0, outroMs: 0)
    #expect(schedule.window(1) == 2 ... 5)
    #expect(schedule.window(2) == 5 ... 6.5)
    #expect(schedule.window(3) == 6.5 ... 12)
}

@Test func fileNamesAreNumberedCleanedAndShortened() {
    #expect(SplitSchedule.fileName(1, of: 8, title: "Opening: A/B", ext: "mp3")
        == "01 Opening_ A_B.mp3")
    #expect(SplitSchedule.fileName(7, of: 120, title: "", ext: "m4b") == "007.m4b")
    let long = SplitSchedule.fileName(3, of: 8, title: String(repeating: "é", count: 300),
                                      ext: "mp3")
    #expect(long.decomposedStringWithCanonicalMapping.utf16.count <= 255)
    #expect(long.hasSuffix("é.mp3"))
}

// MARK: Pauses

/// Loudness values: speech at -20 dB with quiet stretches at -60 dB, given in 10 ms steps.
private func levels(_ pattern: [(Int, Bool)]) -> [Double] {
    pattern.flatMap { count, speaking in [Double](repeating: speaking ? -20 : -60, count: count) }
}

@Test func theLongestPauseIsUsed() throws {
    let found = try #require(PauseFinder.find(levels([(100, true), (55, false), (100, true),
                                                      (120, false), (200, true)])))
    #expect(found.result == .clear)
    #expect(abs(found.offset - 3.15) < 0.02)
}

@Test func aPauseLikeTheOthersIsNotClear() throws {
    let found = try #require(PauseFinder.find(levels([(100, true), (60, false), (100, true),
                                                      (70, false), (100, true)])))
    #expect(found.result == .unclear)
}

@Test func noPauseIsReportedAsNone() {
    // Only short gaps between words, then speech without any gap.
    #expect(PauseFinder.find(levels([(100, true), (20, false), (100, true), (25, false)])) == nil)
    #expect(PauseFinder.find(levels([(600, true)])) == nil)
    #expect(PauseFinder.find([]) == nil)
}

@Test func aClickDoesNotEndAPause() throws {
    let found = try #require(PauseFinder.find(levels([(200, true), (40, false), (2, true),
                                                      (40, false), (200, true)])))
    #expect(found.result == .clear)
    #expect(abs(found.offset - 2.41) < 0.02)
}

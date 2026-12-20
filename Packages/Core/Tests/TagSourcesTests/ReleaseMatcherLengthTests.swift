import Foundation
import MetaCore
import Testing
@testable import TagSources

// One file per chapter with names that give no order. The lengths are those of a real
// 18-chapter audiobook and its chapter list, with the publisher's opening and closing.

private let fileSeconds = [
    15.4, 6.9, 11.1, 1845.8, 1852.7, 1268.8, 2401.1, 1419.4, 1680.2, 2019.4, 1140.4, 1577.1,
    1611.4, 1236.1, 2134.8, 1948.6, 581.1, 34.5,
]
private let chapterSeconds = [
    19.4, 7.0, 11.2, 1845.8, 1852.8, 1268.8, 2401.2, 1419.4, 1680.2, 2019.5, 1140.4, 1577.1,
    1611.4, 1236.2, 2134.9, 1948.6, 581.1, 39.5,
]

private func release(_ seconds: [Double] = chapterSeconds, trimmed: Bool = true) -> SourceRelease {
    SourceRelease(
        id: "x", title: "Sample Book", artist: "Author", date: nil,
        tracks: seconds.enumerated().map {
            SourceTrack(position: $0.offset + 1, title: "Chapter \($0.offset + 1)", artist: nil,
                        discNumber: 1, durationMs: Int($0.element * 1000))
        },
        coverArtAvailable: false, isAudiobook: true,
        durationTrim: trimmed ? DurationTrim(introMs: 3970, outroMs: 4945) : nil
    )
}

/// Same shuffles on every run.
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 31)
    }
}

/// Files with random-looking names whose name order is a shuffle of `seconds`, and the
/// chapter number (1-based index into `seconds`) each really holds.
private func scrambled(_ seconds: [Double],
                       seed: UInt64) -> (files: [LoadedTrack], truth: [URL: Int])
{
    var generator = SeededGenerator(state: seed)
    var files: [LoadedTrack] = [], truth: [URL: Int] = [:]
    for (place, index) in seconds.indices.shuffled(using: &generator).enumerated() {
        let letters = [place / 26, place % 26].map { String(UnicodeScalar(UInt8(97 + $0))) }
        let url = URL(fileURLWithPath: "/book/\(letters.joined())qzx.mp3")
        files.append(LoadedTrack(
            url: url,
            tags: TrackTags(),
            durationMs: Int(seconds[index] * 1000)
        ))
        truth[url] = index + 1
    }
    return (files, truth)
}

@Test(arguments: 1 ... 40) func scrambledFilesAreMatchedByLength(seed: UInt64) {
    let (files, truth) = scrambled(fileSeconds, seed: seed)
    let plan = ReleaseMatcher.plan(release: release(), files: files)
    #expect(plan.mode == .byLength)
    #expect(plan.pairs.map(\.track.position) == Array(1 ... 18))
    #expect(plan.pairs.allSatisfy { truth[$0.fileURL] == $0.track.position })
    #expect(plan.pairs.allSatisfy { $0.fits == true && !$0.isAmbiguous })
    #expect(plan.unmatchedFiles.isEmpty && plan.unmatchedTracks.isEmpty)
    #expect(plan.orderedFiles == plan.pairs.map(\.fileURL))
}

@Test(arguments: 1 ... 10) func aMissingAndAnExtraFileDontShiftTheRest(seed: UInt64) {
    var seconds = fileSeconds
    seconds[9] = 1000 // chapter 10 is missing; this file is in no chapter
    let (files, truth) = scrambled(seconds, seed: seed)
    let plan = ReleaseMatcher.plan(release: release(), files: files)
    #expect(plan.mode == .byLength)
    #expect(plan.unmatchedTracks.map(\.position) == [10])
    #expect(plan.unmatchedFiles.map { truth[$0] } == [10])
    #expect(plan.pairs.count == 17)
    #expect(plan.pairs.allSatisfy { truth[$0.fileURL] == $0.track.position })
}

@Test(arguments: 1 ... 40) func nearlyEqualChaptersAreFlagged(seed: UInt64) {
    let chapters = [600.0, 1200, 1201, 1800, 2400, 2400]
    let (files, truth) = scrambled(chapters, seed: seed)
    let plan = ReleaseMatcher.plan(release: release(chapters, trimmed: false), files: files)
    #expect(plan.mode == .byLength)
    #expect(plan.pairs.filter(\.isAmbiguous).map(\.track.position) == [2, 3, 5, 6])
    #expect(plan.pairs.filter { !$0.isAmbiguous }
        .allSatisfy { truth[$0.fileURL] == $0.track.position })
}

@Test func aCopyOfAFileIsFlagged() {
    let names = ["qzx", "wvu", "abc"]
    let files = zip(names, [600, 1200, 1200]).map {
        LoadedTrack(
            url: URL(fileURLWithPath: "/b/\($0).mp3"),
            tags: TrackTags(),
            durationMs: $1 * 1000
        )
    }
    let plan = ReleaseMatcher.plan(release: release([1200, 600], trimmed: false), files: files)
    #expect(plan.mode == .byLength)
    #expect(plan.pairs.map(\.isAmbiguous) == [true, false])
    #expect(plan.unmatchedFiles.count == 1)
}

@Test func shortPartsThatCutAcrossChaptersAreNotMatched() {
    // Each part is within a few seconds of some chapter, but that is chance.
    let files = scrambled([10, 5, 9, 6], seed: 3).files
    let plan = ReleaseMatcher.plan(release: release([3, 14, 5, 8], trimmed: false), files: files)
    #expect(plan.mode != .byLength)
}

@Test func lengthsAreNotUsedWhenAnOrderIsKnownOrNothingFits() {
    // Numbered names, with a file missing: aligned in order, as before.
    let numbered = fileSeconds.enumerated().filter { $0.offset != 4 }.map {
        LoadedTrack(url: URL(fileURLWithPath: "/b/\(String(format: "%02d", $0.offset + 1)). x.mp3"),
                    tags: TrackTags(), durationMs: Int($0.element * 1000))
    }
    #expect(ReleaseMatcher.plan(release: release(), files: numbered).mode == .byDuration)
    // Track tags in an order the lengths contradict: the tags are kept.
    let tagged = scrambled(fileSeconds, seed: 1).files.enumerated().map { index, file in
        var tags = TrackTags()
        tags.setValues([String(index + 1)], forKey: TagKey.track)
        return LoadedTrack(url: file.url, tags: tags, durationMs: file.durationMs)
    }
    #expect(ReleaseMatcher.plan(release: release(), files: tagged).mode != .byLength)
    // Long parts that end in the middle of chapters.
    let parts = scrambled([4267, 4316, 4247, 4302, 4352], seed: 2).files
    #expect(ReleaseMatcher.plan(release: release(), files: parts).mode
        == .bookLevelOnly(.chaptersDoNotFit))
}

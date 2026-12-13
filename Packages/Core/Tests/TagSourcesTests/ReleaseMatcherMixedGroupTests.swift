import Foundation
import MetaCore
import Testing
@testable import TagSources

// #39: a folder where most files hold one chapter but a few files each hold a
// run of consecutive chapters. The merged file is titled "First – Last" in the
// duration-aware mode; every other file keeps its single chapter.

@Test func oneMergedFileAmongSingleChapterFilesGetsGroupTitle() {
    // 28 chapters, 27 files: Chapter 4 and Chapter 5 share one file.
    let seconds = mixedLengths(28)
    let files = mixedFiles(seconds, merging: [3 ..< 5])
    #expect(files.count == 27)
    let plan = ReleaseMatcher.plan(release: chapterBook(seconds), files: files)
    #expect(plan.mode == .byDuration)
    #expect(plan.pairs.count == 27)
    #expect(plan.unmatchedFiles.isEmpty && plan.unmatchedTracks.isEmpty)
    #expect(plan.pairs.allSatisfy { $0.fits == true && $0.confidence == 1.0 })
    #expect(title(of: "file-04.mp3", in: plan) == "Chapter 4 – Chapter 5")
    #expect(title(of: "file-03.mp3", in: plan) == "Chapter 3")
    #expect(title(of: "file-05.mp3", in: plan) == "Chapter 6")
    #expect(title(of: "file-27.mp3", in: plan) == "Chapter 28")
    let merged = plan.pairs.first { $0.fileURL.lastPathComponent == "file-04.mp3" }
    #expect(merged?.track.durationMs == (seconds[3] + seconds[4]) * 1000)
    #expect(merged?.track.position == 4)
    #expect(plan.pairs.map(\.fileURL) == plan.orderedFiles)
}

@Test func twoSeparateMergedFilesGetGroupTitles() {
    // A two-chapter file and a three-chapter file in a 30-chapter book.
    let seconds = mixedLengths(30)
    let files = mixedFiles(seconds, merging: [2 ..< 4, 9 ..< 12])
    #expect(files.count == 27)
    let plan = ReleaseMatcher.plan(release: chapterBook(seconds), files: files)
    #expect(plan.mode == .byDuration)
    #expect(plan.pairs.count == 27)
    #expect(plan.unmatchedFiles.isEmpty && plan.unmatchedTracks.isEmpty)
    #expect(plan.pairs.allSatisfy { $0.fits == true })
    #expect(title(of: "file-03.mp3", in: plan) == "Chapter 3 – Chapter 4")
    #expect(title(of: "file-04.mp3", in: plan) == "Chapter 5")
    #expect(title(of: "file-08.mp3", in: plan) == "Chapter 9")
    #expect(title(of: "file-09.mp3", in: plan) == "Chapter 10 – Chapter 12")
    #expect(title(of: "file-10.mp3", in: plan) == "Chapter 13")
}

@Test func mergedFilesAtStartAndEndGetGroupTitles() {
    let seconds = mixedLengths(20)
    let files = mixedFiles(seconds, merging: [0 ..< 2, 18 ..< 20])
    #expect(files.count == 18)
    let plan = ReleaseMatcher.plan(release: chapterBook(seconds), files: files)
    #expect(plan.mode == .byDuration)
    #expect(plan.unmatchedFiles.isEmpty && plan.unmatchedTracks.isEmpty)
    #expect(plan.pairs.allSatisfy { $0.fits == true })
    #expect(title(of: "file-01.mp3", in: plan) == "Chapter 1 – Chapter 2")
    #expect(title(of: "file-02.mp3", in: plan) == "Chapter 3")
    #expect(title(of: "file-17.mp3", in: plan) == "Chapter 18")
    #expect(title(of: "file-18.mp3", in: plan) == "Chapter 19 – Chapter 20")
}

@Test func mergedFileWithTrimmedEndCreditsGetsGroupTitle() {
    // The real sample book: the last two files merged (Chapter 24 + an 87 s
    // End Credits). The credits chapter is long enough to tell apart, and the
    // first/last chapter trim applies to the group's length.
    var files = mixedSampleFiles().filter {
        !["book-26.mp3", "book-27.mp3"].contains($0.url.lastPathComponent)
    }
    files.append(mixedAudioFile("/book/book-26.mp3", seconds: 1356 + 87))
    let plan = ReleaseMatcher.plan(release: mixedSampleRelease(), files: files)
    #expect(plan.mode == .byDuration)
    #expect(plan.unmatchedTracks.isEmpty)
    #expect(title(of: "book-26.mp3", in: plan) == "Chapter 24 – End Credits")
    #expect(plan.pairs.allSatisfy { $0.fits == true })
}

// MARK: - Short chapters are not swallowed

@Test func sixSecondChapterMergedIntoNeighbourStaysUnmatched() {
    // Sample book: "Chapter 5" lasts 6 s. A file holding Chapter 4 + Chapter 5
    // still fits Chapter 4 alone, so the short chapter is left unmatched rather
    // than absorbed (lengths alone can't tell it is there).
    var files = mixedSampleFiles().filter {
        !["book-06.mp3", "book-07.mp3"].contains($0.url.lastPathComponent)
    }
    files.insert(mixedAudioFile("/book/book-06.mp3", seconds: 2141 + 6), at: 5)
    let plan = ReleaseMatcher.plan(release: mixedSampleRelease(), files: files)
    #expect(plan.mode == .byDuration)
    #expect(title(of: "book-06.mp3", in: plan) == "Chapter 4")
    #expect(plan.unmatchedTracks.map(\.title) == ["Chapter 5"])
    #expect(plan.pairs.allSatisfy { $0.fits == true })
}

@Test func tinyEndCreditsWithoutFileStayUnmatched() {
    // The credits file is missing and the last file runs 3 s over its chapter:
    // it fits that chapter alone, so the 5 s credits chapter is not absorbed.
    let seconds = [900, 1100, 1300, 1500, 5]
    let release = chapterBook(seconds, lastTitle: "End Credits")
    let files = [900, 1100, 1300, 1503].enumerated().map {
        mixedAudioFile(String(format: "/b/file-%02d.mp3", $0.offset + 1), seconds: $0.element)
    }
    let plan = ReleaseMatcher.plan(release: release, files: files)
    #expect(plan.mode == .byDuration)
    #expect(title(of: "file-04.mp3", in: plan) == "Chapter 4")
    #expect(plan.unmatchedTracks.map(\.title) == ["End Credits"])
}

@Test func tinyChapterAfterMergedPairStaysUnmatched() {
    // A file holds Chapter 3 + Chapter 4, and is 4 s longer: a 4 s "Part Two"
    // follows. "Chapter 3 – Chapter 4" already fits, so the run stops there and
    // "Part Two" (whose own file is missing) stays unmatched.
    let seconds = [700, 800, 900, 1000, 4, 1200, 1300]
    var release = chapterBook(seconds)
    release = SourceRelease(
        id: release.id, title: release.title, artist: release.artist, date: nil,
        tracks: release.tracks.map {
            $0.position == 5
                ? SourceTrack(position: 5, title: "Part Two", artist: nil, discNumber: 1,
                              durationMs: 4000)
                : $0
        },
        coverArtAvailable: false, isAudiobook: true
    )
    let files = [700, 800, 1904, 1200, 1300].enumerated().map {
        mixedAudioFile(String(format: "/b/file-%02d.mp3", $0.offset + 1), seconds: $0.element)
    }
    let plan = ReleaseMatcher.plan(release: release, files: files)
    #expect(plan.mode == .byDuration)
    #expect(title(of: "file-03.mp3", in: plan) == "Chapter 3 – Chapter 4")
    #expect(title(of: "file-04.mp3", in: plan) == "Chapter 6")
    #expect(plan.unmatchedTracks.map(\.title) == ["Part Two"])
    #expect(plan.pairs.allSatisfy { $0.fits == true })
}

@Test func shortChapterInsideMergedRunIsIncluded() {
    // A 5 s chapter between two long ones in the same file: neither end alone
    // fits, so the three-chapter run is the only explanation.
    let seconds = [700, 800, 5, 900, 1000]
    let files = [700, 1705, 1000].enumerated().map {
        mixedAudioFile(String(format: "/b/file-%02d.mp3", $0.offset + 1), seconds: $0.element)
    }
    let plan = ReleaseMatcher.plan(release: chapterBook(seconds), files: files)
    #expect(plan.mode == .byDuration)
    #expect(title(of: "file-02.mp3", in: plan) == "Chapter 2 – Chapter 4")
    #expect(plan.unmatchedTracks.isEmpty)
}

// MARK: - Ambiguous lengths stay flagged

@Test func mergedFileThatFitsNeitherSingleNorRunStaysFlagged() {
    // The file holds Chapter 8 plus half of Chapter 9: no single chapter and
    // no run fits, so it is paired with one chapter and flagged, as before.
    let seconds = mixedLengths(20)
    var lengths = seconds
    lengths.remove(at: 8)
    lengths[7] = seconds[7] + seconds[8] / 2
    let files = lengths.enumerated().map {
        mixedAudioFile(String(format: "/b/file-%02d.mp3", $0.offset + 1), seconds: $0.element)
    }
    let plan = ReleaseMatcher.plan(release: chapterBook(seconds), files: files)
    #expect(plan.mode == .byDuration)
    #expect(plan.pairs.count == 19)
    #expect(plan.unmatchedTracks.count == 1)
    let flagged = plan.pairs.first { $0.fileURL.lastPathComponent == "file-08.mp3" }
    #expect(flagged?.fits == false)
    #expect(flagged?.confidence == 0.3)
    #expect(plan.pairs.filter { $0.fits == false }.count == 1)
    #expect(!plan.pairs.contains { $0.track.title.contains("–") })
}

// MARK: - Performance

@Test func alignmentStaysFastForLargeBooks() {
    // 120 chapters, 100 files: every sixth pair of chapters shares a file.
    let seconds = mixedLengths(120)
    let merges = (0 ..< 20).map { $0 * 6 ..< $0 * 6 + 2 }
    let files = mixedFiles(seconds, merging: merges)
    #expect(files.count == 100)
    let clock = ContinuousClock()
    var plan: MatchPlan?
    let elapsed = clock.measure {
        plan = ReleaseMatcher.plan(release: chapterBook(seconds), files: files)
    }
    #expect(plan?.mode == .byDuration)
    #expect(plan?.pairs.count == 100)
    #expect(plan?.unmatchedTracks.isEmpty == true)
    #expect(plan?.pairs.filter { $0.track.title.contains("–") }.count == 20)
    // Debug builds measured well under 0.1 s; the bound only catches a blow-up.
    #expect(elapsed < .seconds(2))
}

// MARK: - Review fixes: neighbours that fit are never displaced

@Test func nineChapterFileNeverDisplacesFittingNeighbour() {
    // Review C1: file 2 holds chapters 2–10 (9 chapters). A 7-chapter window
    // is within tolerance of it, but taking that window would push file 1 off
    // its own chapter. File 1 must keep "Chapter 1"; file 2 is either grouped
    // correctly or flagged, never given a wrong title that "fits".
    var seconds = [1000]
    seconds += (0 ..< 9).map { 300 + $0 * 7 }
    seconds += [1100, 1200]
    let merged = seconds[1 ..< 10].reduce(0, +)
    #expect(merged == 2952)
    let files = [1000, merged, 1100, 1200].enumerated().map {
        mixedAudioFile(String(format: "/b/file-%02d.mp3", $0.offset + 1), seconds: $0.element)
    }
    let plan = ReleaseMatcher.plan(release: chapterBook(seconds), files: files)
    #expect(plan.mode == .byDuration)
    #expect(pair(of: "file-01.mp3", in: plan)?.track.title == "Chapter 1")
    #expect(pair(of: "file-01.mp3", in: plan)?.fits == true)
    #expect(title(of: "file-03.mp3", in: plan) == "Chapter 11")
    #expect(title(of: "file-04.mp3", in: plan) == "Chapter 12")
    // With the run search limited to the gap, the 9-chapter run is found.
    #expect(pair(of: "file-02.mp3", in: plan)?.track.title == "Chapter 2 – Chapter 10")
    #expect(plan.unmatchedTracks.isEmpty)
}

@Test func twelveChapterMergedFileGetsGroupTitle() {
    let seconds = mixedLengths(30)
    let files = mixedFiles(seconds, merging: [10 ..< 22])
    #expect(files.count == 19)
    let plan = ReleaseMatcher.plan(release: chapterBook(seconds), files: files)
    #expect(plan.mode == .byDuration)
    #expect(title(of: "file-11.mp3", in: plan) == "Chapter 11 – Chapter 22")
    #expect(title(of: "file-10.mp3", in: plan) == "Chapter 10")
    #expect(title(of: "file-12.mp3", in: plan) == "Chapter 23")
    #expect(plan.unmatchedTracks.isEmpty)
    #expect(plan.pairs.allSatisfy { $0.fits == true })
}

@Test func mergedRunStartingAtFirstChapterUsesIntroTrim() {
    // Opening Credits (30 s, 4 s branded intro trimmed) + Chapter 2 in one file.
    let release = SourceRelease(
        id: "b", title: "Book", artist: "A", date: nil,
        tracks: chapterBook([30, 1000, 1100, 1200]).tracks,
        coverArtAvailable: false, isAudiobook: true,
        durationTrim: DurationTrim(introMs: 4000, outroMs: 5000)
    )
    let files = [1026, 1100, 1195].enumerated().map {
        mixedAudioFile(String(format: "/b/file-%02d.mp3", $0.offset + 1), seconds: $0.element)
    }
    let plan = ReleaseMatcher.plan(release: release, files: files)
    #expect(plan.mode == .byDuration)
    #expect(title(of: "file-01.mp3", in: plan) == "Chapter 1 – Chapter 2")
    #expect(pair(of: "file-01.mp3", in: plan)?.track.durationMs == 1_030_000)
    #expect(title(of: "file-03.mp3", in: plan) == "Chapter 4")
    #expect(plan.unmatchedTracks.isEmpty)
}

@Test func mergedFileWithMidChapterCutKeepsNeighbourTitles() {
    // File 2 holds the first half of Chapter 2; file 3 holds the second half
    // plus Chapters 3–5. Neither file fits a chapter or a run, so both are
    // flagged or unmatched, and the single-chapter files 1, 4, 5 and 6 keep
    // their titles. (No chapter is 800 s, so file 2 can't fit one by chance.)
    let seconds = [1000, 1600, 700, 850, 900, 1210, 1300, 1400]
    let lengths = [1000, 800, 800 + 700 + 850 + 900, 1210, 1300, 1400]
    let files = lengths.enumerated().map {
        mixedAudioFile(String(format: "/b/file-%02d.mp3", $0.offset + 1), seconds: $0.element)
    }
    let plan = ReleaseMatcher.plan(release: chapterBook(seconds), files: files)
    #expect(plan.mode == .byDuration)
    #expect(title(of: "file-01.mp3", in: plan) == "Chapter 1")
    #expect(title(of: "file-04.mp3", in: plan) == "Chapter 6")
    #expect(title(of: "file-05.mp3", in: plan) == "Chapter 7")
    #expect(title(of: "file-06.mp3", in: plan) == "Chapter 8")
    #expect(pair(of: "file-02.mp3", in: plan)?.fits != true)
    #expect(pair(of: "file-03.mp3", in: plan)?.fits != true)
    #expect(!plan.pairs.contains { $0.fits == true && $0.track.title.contains("–") })
}

@Test func fileStartingMidChapterIsNotGivenShiftedRun() {
    // Re-review I-new-1: file 3 holds the first half of Chapter 3, file 4 the
    // second half plus Chapters 4–6 (4664 s). Chapters 3–5 sum to 4609 s, 55 s
    // short: within 2% of that sum (92 s) but not within 2% of the longest
    // chapter (39 s), so file 4 must not be titled "Chapter 3 – Chapter 5"
    // as fitting.
    let seconds = [1443, 728, 1948, 1614, 1047, 1029, 2218, 1500]
    let lengths = [1443, 728, 974, 974 + 1614 + 1047 + 1029, 2218, 1500]
    let files = lengths.enumerated().map {
        mixedAudioFile(String(format: "/b/file-%02d.mp3", $0.offset + 1), seconds: $0.element)
    }
    let plan = ReleaseMatcher.plan(release: chapterBook(seconds), files: files)
    #expect(plan.mode == .byDuration)
    #expect(title(of: "file-04.mp3", in: plan) != "Chapter 3 – Chapter 5")
    #expect(!plan.pairs.contains { $0.fits == true && $0.track.title.contains("–") })
    #expect(title(of: "file-01.mp3", in: plan) == "Chapter 1")
    #expect(title(of: "file-02.mp3", in: plan) == "Chapter 2")
    #expect(title(of: "file-05.mp3", in: plan) == "Chapter 7")
    #expect(title(of: "file-06.mp3", in: plan) == "Chapter 8")
}

// MARK: - Review fixes: real end chapters are kept in the run

@Test func ninetySecondLastChapterStaysInRun() {
    // Review I1: file 2 holds Chapters 2, 3 and a 90 s Chapter 4 exactly.
    let files = [1500, 4890, 1700].enumerated().map {
        mixedAudioFile(String(format: "/b/file-%02d.mp3", $0.offset + 1), seconds: $0.element)
    }
    let plan = ReleaseMatcher.plan(release: chapterBook([1500, 2400, 2400, 90, 1700]), files: files)
    #expect(plan.mode == .byDuration)
    #expect(title(of: "file-02.mp3", in: plan) == "Chapter 2 – Chapter 4")
    #expect(plan.unmatchedTracks.isEmpty)
}

@Test func fourMinuteEpilogueStaysInEightChapterRun() {
    // Review I1: seven ~30 min chapters and a 240 s epilogue in one file.
    let seconds = [1000, 1800, 1801, 1802, 1803, 1804, 1805, 1806, 240, 1100, 1200]
    let release = chapterBook(seconds)
    let merged = seconds[1 ..< 9].reduce(0, +)
    let files = [1000, merged, 1100, 1200].enumerated().map {
        mixedAudioFile(String(format: "/b/file-%02d.mp3", $0.offset + 1), seconds: $0.element)
    }
    let plan = ReleaseMatcher.plan(release: release, files: files)
    #expect(plan.mode == .byDuration)
    #expect(title(of: "file-02.mp3", in: plan) == "Chapter 2 – Chapter 9")
    #expect(plan.unmatchedTracks.isEmpty)
}

@Test func fourSecondChapterAtRunStartStaysUnmatched() {
    // A 4 s "Part Two" marker before two long chapters in the same file.
    let files = [1000, 4104, 1300].enumerated().map {
        mixedAudioFile(String(format: "/b/file-%02d.mp3", $0.offset + 1), seconds: $0.element)
    }
    let plan = ReleaseMatcher.plan(release: chapterBook([1000, 4, 2000, 2100, 1300]), files: files)
    #expect(title(of: "file-02.mp3", in: plan) == "Chapter 3 – Chapter 4")
    #expect(plan.unmatchedTracks.map(\.title) == ["Chapter 2"])
}

// MARK: - Review fixes: seeded sweep against the one-to-one matcher

@Test func sweepNeverMistitlesNeighbourTheOneToOneMatcherGotRight() {
    // Random 30-chapter books (10–40 min, some 5–120 s chapters); one file holds
    // `span` consecutive chapters, optionally plus the second half of the chapter
    // before it, with ±2 s jitter on single-chapter files. For every
    // single-chapter file that the one-to-one matcher (main's behaviour) titles
    // correctly, the merged-run matcher must title it the same.
    var state: UInt64 = 0x5EED_0039
    func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state >> 33
    }
    let scenarios: [(span: Int, cut: Bool, shortChapters: Bool)] = [
        (9, false, false), (10, false, false), (12, false, false),
        (2, false, true), (5, false, true), (8, false, true),
        (3, true, true), (6, true, true),
    ]
    var regressions: [String] = []
    var exactGroupsTitled = 0
    var exactGroups = 0
    var shiftedRunFits: [String] = []
    for scenario in scenarios {
        for book in 0 ..< 100 {
            let count = 30
            let seconds = (0 ..< count).map { _ in
                scenario.shortChapters && next() % 5 == 0
                    ? 5 + Int(next() % 115) : 600 + Int(next() % 1800)
            }
            let start = 2 + Int(next() % UInt64(count - scenario.span - 2))
            var lengths: [Int] = []
            var truth: [String] = []
            var index = 0
            while index < count {
                if scenario.cut, index == start - 1 {
                    lengths.append(seconds[index] / 2)
                    truth.append("cut")
                    index += 1
                } else if index == start {
                    let extra = scenario.cut ? seconds[start - 1] - seconds[start - 1] / 2 : 0
                    lengths.append(seconds[start ..< start + scenario.span].reduce(0, +) + extra)
                    truth.append("merged")
                    index += scenario.span
                } else {
                    let jitter = scenario.shortChapters ? Int(next() % 5) - 2 : 0
                    lengths.append(seconds[index] + jitter)
                    truth.append("Chapter \(index + 1)")
                    index += 1
                }
            }
            let files = lengths.enumerated().map {
                mixedAudioFile(
                    String(format: "/b/file-%02d.mp3", $0.offset + 1),
                    seconds: $0.element
                )
            }
            let release = chapterBook(seconds)
            let oneToOne = ReleaseMatcher.plan(
                release: release,
                files: files,
                allowMergedRuns: false
            )
            let plan = ReleaseMatcher.plan(release: release, files: files)
            let oneToOneTitles = titlesByFile(oneToOne)
            let titles = titlesByFile(plan)
            for (fileIndex, expected) in truth.enumerated() where expected.hasPrefix("Chapter") {
                let name = String(format: "file-%02d.mp3", fileIndex + 1)
                if oneToOneTitles[name] == expected, titles[name] != expected {
                    regressions
                        .append("span \(scenario.span) cut \(scenario.cut) book \(book) \(name)")
                }
            }
            // Files with a mid-chapter edge (the half-chapter file and the merged
            // file that starts mid-chapter): a fitting run title that main had
            // flagged is wrong unless it is the merged file's true run without
            // the half chapter.
            for (fileIndex, kind) in truth.enumerated() where kind == "cut" || kind == "merged" {
                guard scenario.cut else { break }
                let name = String(format: "file-%02d.mp3", fileIndex + 1)
                let runTitle = "Chapter \(start + 1) – Chapter \(start + scenario.span)"
                guard let got = plan.pairs.first(where: { $0.fileURL.lastPathComponent == name }),
                      got.fits == true, got.track.title.contains("–"),
                      oneToOne.pairs.first(where: { $0.fileURL.lastPathComponent == name })?
                          .fits != true
                else { continue }
                if kind == "cut" || got.track.title != runTitle {
                    shiftedRunFits
                        .append("span \(scenario.span) book \(book) \(name) \(got.track.title)")
                }
            }
            // Exact merges of 9+ chapters (no jitter, no short chapters) are titled
            // with their run whenever the one-to-one pass titles every
            // single-chapter file correctly. (When two chapters have the same
            // length, it can pin a neighbour to the wrong one; the merged file is
            // then flagged, as before #39.)
            let oneToOneAllRight = truth.enumerated().allSatisfy { fileIndex, expected in
                !expected.hasPrefix("Chapter") ||
                    oneToOneTitles[String(format: "file-%02d.mp3", fileIndex + 1)] == expected
            }
            if !scenario.cut, !scenario.shortChapters, oneToOneAllRight {
                exactGroups += 1
                let name = String(format: "file-%02d.mp3", start + 1)
                if titles[name] == "Chapter \(start + 1) – Chapter \(start + scenario.span)" {
                    exactGroupsTitled += 1
                }
            }
        }
    }
    #expect(regressions.isEmpty, "\(regressions.prefix(5))")
    #expect(exactGroups > 280)
    #expect(exactGroupsTitled == exactGroups)
    // A few remain (7 of the 200 cut books with this seed): the half chapter
    // left over in the merged file happens to be within tolerance of a
    // neighbouring chapter's length (or is a short chapter whose whole length
    // is within the 6 s floor), so a shifted window fits as well as the truth
    // and lengths alone can't tell them apart. The seed is fixed, so the count
    // is exact; the bound catches any widening of the run tolerance.
    #expect(shiftedRunFits.count <= 7, "\(shiftedRunFits)")
}

@Test func runSearchStillCoversAGapAtItsSizeLimit() throws {
    // 280 chapters of 1–6 min. Files 1–180 match chapters 1–180 one to one, file
    // 181 holds chapters 181–182, and files 182–280 are unrelated 5000 s files.
    // That leaves one 100-file × 100-chapter gap: the largest the run search covers.
    let seconds = shortChapterLengths(280)
    let files = numberedFiles(Array(seconds[0 ..< 180]) + [seconds[180] + seconds[181]] +
        Array(repeating: 5000, count: 99))
    let clock = ContinuousClock()
    var result: MatchPlan?
    let elapsed = clock.measure {
        result = ReleaseMatcher.plan(release: chapterBook(seconds), files: files)
    }
    let plan = try #require(result)
    #expect(plan.mode == .byDuration)
    #expect(title(of: "file-0180.mp3", in: plan) == "Chapter 180")
    #expect(title(of: "file-0181.mp3", in: plan) == "Chapter 181 – Chapter 182")
    // Debug build: about 0.3 s; the bound leaves headroom for slow CI runners.
    #expect(elapsed < .seconds(10))
}

@Test func veryLargeBadlyAlignedBookSkipsTheRunSearch() throws {
    // 1,000 chapters. Files 1–500 match one to one, file 501 holds chapters
    // 501–502, then 399 unrelated 5000 s files: a 400 × 500 gap, past the run
    // search's limit. The gap keeps its one-to-one pairs and the plan stays fast
    // (without the limit this book took about 6 s in a debug build).
    let seconds = shortChapterLengths(1000)
    let files = numberedFiles(Array(seconds[0 ..< 500]) + [seconds[500] + seconds[501]] +
        Array(repeating: 5000, count: 399))
    let clock = ContinuousClock()
    var result: MatchPlan?
    let elapsed = clock.measure {
        result = ReleaseMatcher.plan(release: chapterBook(seconds), files: files)
    }
    let plan = try #require(result)
    #expect(plan.mode == .byDuration)
    #expect(title(of: "file-0500.mp3", in: plan) == "Chapter 500")
    #expect(title(of: "file-0501.mp3", in: plan) != "Chapter 501 – Chapter 502")
    #expect(elapsed < .seconds(3))
}

// MARK: - Helpers

private func titlesByFile(_ plan: MatchPlan) -> [String: String] {
    Dictionary(plan.pairs.map { ($0.fileURL.lastPathComponent, $0.track.title) },
               uniquingKeysWith: { first, _ in first })
}

private func pair(of fileName: String, in plan: MatchPlan) -> MatchPair? {
    plan.pairs.first { $0.fileURL.lastPathComponent == fileName }
}

/// Distinct, irregular chapter lengths in seconds (10 to 40 minutes).
private func mixedLengths(_ count: Int) -> [Int] {
    var state: UInt64 = 0x9E37_79B9_7F4A_7C15
    var out: [Int] = []
    for _ in 0 ..< count {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        out.append(600 + Int((state >> 33) % 1800))
    }
    return out
}

/// An audiobook whose chapter `n` is titled "Chapter n" and lasts `seconds[n - 1]`.
private func chapterBook(_ seconds: [Int], lastTitle: String? = nil) -> SourceRelease {
    SourceRelease(
        id: "b", title: "Book", artist: "A", date: nil,
        tracks: seconds.enumerated().map { index, value in
            let isLast = index == seconds.count - 1
            return SourceTrack(position: index + 1,
                               title: isLast ? (lastTitle ?? "Chapter \(index + 1)")
                                   : "Chapter \(index + 1)",
                               artist: nil, discNumber: 1, durationMs: value * 1000)
        },
        coverArtAvailable: false, isAudiobook: true
    )
}

/// One file per chapter, except each range in `merging` shares one file.
/// Files are named `file-01.mp3` … in book order.
private func mixedFiles(_ seconds: [Int], merging: [Range<Int>]) -> [LoadedTrack] {
    var lengths: [Int] = []
    var index = 0
    while index < seconds.count {
        if let run = merging.first(where: { $0.lowerBound == index }) {
            lengths.append(seconds[run].reduce(0, +))
            index = run.upperBound
        } else {
            lengths.append(seconds[index])
            index += 1
        }
    }
    return lengths.enumerated().map {
        mixedAudioFile(String(format: "/b/file-%02d.mp3", $0.offset + 1), seconds: $0.element)
    }
}

/// `count` chapter lengths of 1–6 min from a fixed seed.
private func shortChapterLengths(_ count: Int) -> [Int] {
    var state: UInt64 = 12345
    return (0 ..< count).map { _ in
        state = state &* 6_364_136_223_846_793_005 &+ 1
        return 60 + Int((state >> 33) % 300)
    }
}

/// One file per length, named `file-0001.mp3` … in order.
private func numberedFiles(_ lengths: [Int]) -> [LoadedTrack] {
    lengths.enumerated().map {
        mixedAudioFile(String(format: "/b/file-%04d.mp3", $0.offset + 1), seconds: $0.element)
    }
}

private func mixedAudioFile(_ path: String, seconds: Int) -> LoadedTrack {
    LoadedTrack(url: URL(fileURLWithPath: path), tags: TrackTags(), durationMs: seconds * 1000)
}

private func title(of fileName: String, in plan: MatchPlan) -> String? {
    plan.pairs.first { $0.fileURL.lastPathComponent == fileName }?.track.title
}

/// The real 27-chapter sample book (same data as ReleaseMatcherDurationTests).
private let mixedSampleFileSeconds = [
    18, 13, 6, 14, 384, 2141, 6, 3121, 3274, 4105, 6, 3247, 2660, 630, 1967, 3056, 2873, 6, 1097,
    1652, 1892, 999, 1128, 2318, 632, 1356, 87,
]
private let mixedSampleChapterSeconds = [
    23, 14, 6, 15, 384, 2142, 6, 3122, 3274, 4106, 7, 3247, 2661, 631, 1968, 3057, 2873, 6, 1097,
    1653, 1892, 1000, 1129, 2318, 633, 1356, 92,
]

private func mixedSampleFiles() -> [LoadedTrack] {
    mixedSampleFileSeconds.enumerated().map { index, seconds in
        mixedAudioFile(String(format: "/book/book-%02d.mp3", index + 1), seconds: seconds)
    }
}

private func mixedSampleRelease() -> SourceRelease {
    let tracks = mixedSampleChapterSeconds.enumerated().map { index, seconds in
        let number = index + 1
        let title = switch number {
        case 1: "Opening Credits"
        case 2: "PDF Enhancement Notice"
        case 27: "End Credits"
        default: "Chapter \(number - 2)"
        }
        return SourceTrack(position: number, title: title, artist: nil, discNumber: 1,
                           durationMs: seconds * 1000)
    }
    return SourceRelease(id: "B0SAMPLE", title: "Sample Book", artist: "Author", date: nil,
                         tracks: tracks, coverArtAvailable: true, isAudiobook: true,
                         durationTrim: DurationTrim(introMs: 3970, outroMs: 4945))
}

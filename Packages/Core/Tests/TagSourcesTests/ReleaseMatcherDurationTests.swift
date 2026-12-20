import Foundation
import MetaCore
import Testing
@testable import TagSources

// Duration-aware matching for audiobook chapters (#33). The sample book is a
// real 27-chapter rip: file durations and Audible chapter lengths in seconds,
// with Audible's branded intro/outro trim (3970 ms / 4945 ms).

private let sampleFileSeconds = [
    18, 13, 6, 14, 384, 2141, 6, 3121, 3274, 4105, 6, 3247, 2660, 630, 1967, 3056, 2873, 6, 1097,
    1652, 1892, 999, 1128, 2318, 632, 1356, 87,
]
private let sampleChapterSeconds = [
    23, 14, 6, 15, 384, 2142, 6, 3122, 3274, 4106, 7, 3247, 2661, 631, 1968, 3057, 2873, 6, 1097,
    1653, 1892, 1000, 1129, 2318, 633, 1356, 92,
]
private let sampleTrim = DurationTrim(introMs: 3970, outroMs: 4945)

@Test func sampleBookAllFit() {
    let plan = ReleaseMatcher.plan(release: sampleRelease(), files: sampleFiles())
    #expect(plan.mode == .byDuration)
    #expect(plan.pairs.count == 27)
    #expect(plan.pairs.allSatisfy { $0.fits == true })
    #expect(plan.pairs.allSatisfy { $0.confidence == 1.0 })
    #expect(position(of: "book-06.mp3", in: plan) == 6)
    #expect(plan.unmatchedFiles.isEmpty && plan.unmatchedTracks.isEmpty)
}

@Test func orderIsKnownOnlyFromTrackTagsOrNumberedNames() {
    func files(_ names: [String], tracks: [String?]) -> [LoadedTrack] {
        zip(names, tracks).map { name, track in
            var tags = TrackTags()
            if let track { tags.setValues([track], forKey: TagKey.track) }
            return LoadedTrack(url: URL(fileURLWithPath: "/m/\(name).mp3"), tags: tags)
        }
    }
    #expect(ReleaseMatcher.orderIsKnown(files(["book-1", "book-2"], tracks: [nil, nil])))
    #expect(ReleaseMatcher.orderIsKnown(files(["qwe", "asd"], tracks: ["1/2", "2/2"])))
    #expect(!ReleaseMatcher.orderIsKnown(files(["asd", "qwe"], tracks: [nil, nil])))
    #expect(!ReleaseMatcher.orderIsKnown(files(["asd", "qwe"], tracks: ["1", nil])))
    #expect(!ReleaseMatcher.orderIsKnown(files(["asd", "qwe"], tracks: ["1", "1"])))
}

@Test func missingChapterAlignsWithoutShift() {
    let files = sampleFiles().filter { $0.url.lastPathComponent != "book-02.mp3" }
    let plan = ReleaseMatcher.plan(release: sampleRelease(), files: files)
    #expect(plan.mode == .byDuration)
    #expect(plan.pairs.count == 26)
    #expect(plan.unmatchedTracks.map(\.title) == ["PDF Enhancement Notice"])
    #expect(plan.unmatchedFiles.isEmpty)
    #expect(position(of: "book-06.mp3", in: plan) == 6)
    #expect(position(of: "book-03.mp3", in: plan) == 3)
    #expect(plan.pairs.allSatisfy { $0.fits == true })
}

@Test func extraFileIsUnmatched() {
    var files = sampleFiles()
    let extra = audioFile("/book/book-05a.mp3", seconds: 300)
    files.insert(extra, at: 5)
    let plan = ReleaseMatcher.plan(release: sampleRelease(), files: files)
    #expect(plan.mode == .byDuration)
    #expect(plan.unmatchedFiles == [extra.url])
    #expect(plan.unmatchedTracks.isEmpty)
    #expect(plan.pairs.count == 27)
    for number in 1 ... 27 {
        #expect(position(of: name(number), in: plan) == number)
    }
}

@Test func mergedChapterGetsGroupTitle() {
    // #39: a file holding Chapter 6 + Chapter 7 (3121 s + 3274 s) is titled
    // with both instead of being flagged against one of them.
    var files = sampleFiles().filter {
        $0.url.lastPathComponent != "book-08.mp3" && $0.url.lastPathComponent != "book-09.mp3"
    }
    let merged = audioFile("/book/book-08.mp3", seconds: 6395)
    files.insert(merged, at: 7)
    let plan = ReleaseMatcher.plan(release: sampleRelease(), files: files)
    #expect(plan.mode == .byDuration)
    #expect(plan.pairs.count == 26)
    #expect(plan.unmatchedTracks.isEmpty)
    #expect(plan.unmatchedFiles.isEmpty)
    let mergedPair = plan.pairs.first { $0.fileURL == merged.url }
    #expect(mergedPair?.track.title == "Chapter 6 – Chapter 7")
    #expect(mergedPair?.track.position == 8)
    #expect(mergedPair?.fits == true)
    #expect(mergedPair?.confidence == 1.0)
    #expect(plan.pairs.allSatisfy { $0.fits == true })
    #expect(position(of: "book-07.mp3", in: plan) == 7)
    #expect(position(of: "book-10.mp3", in: plan) == 10)
}

@Test func wholeBookFileIsBookLevelOnly() {
    let file = audioFile("/book/whole-book.m4b", seconds: 38707)
    let plan = ReleaseMatcher.plan(release: sampleRelease(), files: [file])
    #expect(plan.mode == .bookLevelOnly(.chaptersDoNotFit))
    #expect(plan.pairs.isEmpty)
    #expect(plan.unmatchedFiles.isEmpty && plan.unmatchedTracks.isEmpty)
    #expect(plan.orderedFiles == [file.url])
}

@Test func multiChapterPartsGetChapterGroups() {
    // 27 chapters split into consecutive groups of 5, 5, 5, 6, 6.
    let groupSizes = [5, 5, 5, 6, 6]
    var files: [LoadedTrack] = []
    var start = 0
    for (index, size) in groupSizes.enumerated() {
        let seconds = sampleFileSeconds[start ..< start + size].reduce(0, +)
        files.append(audioFile("/book/part-\(index + 1).mp3", seconds: seconds))
        start += size
    }
    #expect(start == 27)
    let plan = ReleaseMatcher.plan(release: sampleRelease(), files: files)
    #expect(plan.mode == .byChapterGroups)
    #expect(plan.pairs.map(\.track.title) == [
        "Opening Credits – Chapter 3", "Chapter 4 – Chapter 8", "Chapter 9 – Chapter 13",
        "Chapter 14 – Chapter 19", "Chapter 20 – End Credits",
    ])
    #expect(plan.pairs.map(\.track.position) == [1, 2, 3, 4, 5])
    #expect(plan.pairs.allSatisfy { $0.fits == true && $0.confidence == 1.0 })
    #expect(plan.pairs[0].track.durationMs == sampleChapterSeconds[0 ..< 5].reduce(0, +) * 1000)
    #expect(plan.unmatchedFiles.isEmpty && plan.unmatchedTracks.isEmpty)
    #expect(plan.orderedFiles == files.map(\.url))
}

// 13 download parts against Audible's 39 chapters; every part starts on a chapter.
private let partFileMs = [2446838, 3882083, 4471066, 3801496, 3326589, 2567758, 3188193,
                          4089835, 4533420, 3990152, 3868865, 3880150, 3349055]
private let partChapterMs = [11307, 608850, 4000, 1824176, 2715434, 1166616, 1788865, 397130,
    4000, 2281075, 1078659, 2722818, 1202723, 2123836, 2567732, 2361399, 826769, 4000, 1433431,
    1754615, 356310, 541489, 1515125, 1449714, 1568554, 1387694, 1703299, 899146, 1802448,
    2066413, 606992, 1535442, 553656, 1184078, 1026321, 1352980, 412990, 510513, 49481]
private let partChapterTitles = ["Opening Credits", "Prologue", "Part One", "Chapter 1",
    "Chapter 2", "Chapter 3", "Chapter 4", "Chapter 5", "Part Two", "Chapter 6", "Chapter 7",
    "Chapter 8", "Chapter 9", "Chapter 10", "Chapter 11", "Chapter 12", "Chapter 13",
    "Part Three", "Chapter 14", "Chapter 15", "Chapter 16", "Chapter 17", "Chapter 18",
    "Chapter 19", "Chapter 20", "Chapter 21", "Chapter 22", "Chapter 23", "Chapter 24",
    "Chapter 25", "Chapter 26", "Chapter 27", "Chapter 28", "Chapter 29", "Chapter 30",
    "Chapter 31", "Chapter 32", "Epilogue", "End Credits"]

private func partsRelease() -> SourceRelease {
    let tracks = partChapterMs.enumerated().map { index, ms in
        SourceTrack(position: index + 1, title: partChapterTitles[index], artist: nil,
                    discNumber: 1, durationMs: ms)
    }
    return SourceRelease(id: "B0PARTS", title: "Parts Book", artist: "Author", date: nil,
                         tracks: tracks, coverArtAvailable: false, isAudiobook: true,
                         durationTrim: DurationTrim(introMs: 1532, outroMs: 3204))
}

private func partFiles(order: [Int]) -> [LoadedTrack] {
    order.enumerated().map { index, part in
        audioFile(String(format: "/book/part-%02d.mp3", index + 1), ms: partFileMs[part - 1])
    }
}

@Test func realPartsGroupBoundaryChapters() {
    let plan = ReleaseMatcher.plan(release: partsRelease(), files: partFiles(order: Array(1 ... 13)))
    #expect(plan.mode == .byChapterGroups)
    #expect(plan.pairs.map(\.track.title) == [
        "Opening Credits – Chapter 1", "Chapter 2 – Chapter 3", "Chapter 4 – Chapter 6",
        "Chapter 7 – Chapter 8", "Chapter 9 – Chapter 10", "Chapter 11", "Chapter 12 – Chapter 13",
        "Part Three – Chapter 17", "Chapter 18 – Chapter 20", "Chapter 21 – Chapter 23",
        "Chapter 24 – Chapter 25", "Chapter 26 – Chapter 29", "Chapter 30 – End Credits",
    ])
    #expect(plan.pairs.map(\.track.position) == Array(1 ... 13))
}

@Test func splitChapterStaysBookLevel() {
    let release = SourceRelease(
        id: "b", title: "Book", artist: "A", date: nil,
        tracks: (1 ... 4).map { chapter($0, "C\($0)", seconds: 600) },
        coverArtAvailable: false, isAudiobook: true
    )
    let files = [audioFile("/book/part-1.mp3", seconds: 900),
                 audioFile("/book/part-2.mp3", seconds: 1500)]
    let plan = ReleaseMatcher.plan(release: release, files: files)
    #expect(plan.mode == .bookLevelOnly(.chaptersDoNotFit))
    #expect(plan.pairs.isEmpty)
}

@Test func outOfOrderPartsStayBookLevel() {
    let plan = ReleaseMatcher.plan(
        release: partsRelease(),
        files: partFiles(order: [5, 2, 9, 1, 13, 3, 7, 12, 4, 8, 11, 6, 10])
    )
    #expect(plan.mode == .bookLevelOnly(.chaptersDoNotFit))
    #expect(plan.pairs.isEmpty)
}

@Test func zeroChapterAudiobookIsBookLevelOnly() {
    let files = [1, 10, 2, 3].map { audioFile("/book/book-\($0).mp3", seconds: 60) }
    let release = SourceRelease(id: "b", title: "Book", artist: "Author", date: nil,
                                tracks: [], coverArtAvailable: true, isAudiobook: true)
    let plan = ReleaseMatcher.plan(release: release, files: files)
    #expect(plan.mode == .bookLevelOnly(.noChapters))
    #expect(plan.pairs.isEmpty)
    #expect(plan.orderedFiles.map(\.lastPathComponent) ==
        ["book-1.mp3", "book-2.mp3", "book-3.mp3", "book-10.mp3"])
}

@Test func durationPathOrdersByTrailingFilenameNumber() {
    let seconds = Array(sampleFileSeconds[4 ..< 14])
    let numbers = (1 ... 10).sorted { "book-\($0).mp3" < "book-\($1).mp3" }
    #expect(numbers == [1, 10, 2, 3, 4, 5, 6, 7, 8, 9])
    let files = numbers.map { audioFile("/book/book-\($0).mp3", seconds: seconds[$0 - 1]) }
    let tracks = seconds.enumerated().map { index, value in
        chapter(index + 1, "Chapter \(index + 1)", seconds: value)
    }
    let release = SourceRelease(id: "b", title: "Book", artist: "Author", date: nil,
                                tracks: tracks, coverArtAvailable: false, isAudiobook: true)
    let plan = ReleaseMatcher.plan(release: release, files: files)
    #expect(plan.mode == .byDuration)
    #expect(plan.pairs.map(\.track.position) == Array(1 ... 10))
    #expect(plan.pairs.map(\.fileURL.lastPathComponent) == (1 ... 10).map { "book-\($0).mp3" })
    #expect(plan.pairs.allSatisfy { $0.fits == true })
}

@Test func durationPathRunsWhenFilesHaveTrackTags() {
    // Track tag N lives in "part-(28-N)", so path order and filename-number
    // order are both the reverse of tag order: only the track-tag branch pairs
    // these correctly. Tags 8 and 9 carry each other's durations (close in
    // length, so the alignment keeps them paired) and must be flagged.
    var seconds = sampleFileSeconds
    seconds.swapAt(7, 8)
    let files = (1 ... 27).reversed().map { number in
        LoadedTrack(
            url: URL(fileURLWithPath: "/book/" + String(format: "part-%02d.mp3", 28 - number)),
            tags: TrackTags(fields: [TagKey.track: ["\(number)"]]),
            durationMs: seconds[number - 1] * 1000
        )
    }
    #expect(files.map(\.url.path) == files.map(\.url.path).sorted())
    let tagByURL = Dictionary(uniqueKeysWithValues: files.map {
        ($0.url, Int($0.tags.first(TagKey.track) ?? "") ?? 0)
    })
    let plan = ReleaseMatcher.plan(release: sampleRelease(), files: files)
    #expect(plan.mode == .byDuration)
    #expect(plan.pairs.count == 27)
    #expect(plan.pairs.allSatisfy { tagByURL[$0.fileURL] == $0.track.position })
    #expect(plan.pairs.filter { $0.fits == false }.map(\.track.position) == [8, 9])
    #expect(plan.orderedFiles == files.reversed().map(\.url))
}

@Test func missingChapterPlusExtraFileDoesNotShift() {
    // 27 files for 27 chapters, but file 02 is missing and an extra 300 s file
    // sits after file 05: equal counts must still align by duration.
    var files = sampleFiles().filter { $0.url.lastPathComponent != "book-02.mp3" }
    let extra = audioFile("/book/book-05a.mp3", seconds: 300)
    files.insert(extra, at: 4)
    #expect(files.count == 27)
    let plan = ReleaseMatcher.plan(release: sampleRelease(), files: files)
    #expect(plan.mode == .byDuration)
    #expect(plan.unmatchedFiles == [extra.url])
    #expect(plan.unmatchedTracks.map(\.title) == ["PDF Enhancement Notice"])
    #expect(plan.pairs.count == 26)
    #expect(plan.pairs.allSatisfy { $0.fits == true })
    for number in 1 ... 27 where number != 2 {
        #expect(position(of: name(number), in: plan) == number)
    }
}

@Test func nonAudiobookWithDurationsUsesTagOrOrderPath() {
    // A music source that one day fills `durationMs` must not switch matching.
    let files = (1 ... 3).map { audioFile("/m/song-\($0).mp3", seconds: 100 * $0) }
    let tracks = (1 ... 3).map { chapter($0, "Song \($0)", seconds: 100 * $0) }
    let release = SourceRelease(id: "r", title: "X", artist: "A", date: nil,
                                tracks: tracks, coverArtAvailable: false)
    let plan = ReleaseMatcher.plan(release: release, files: files)
    #expect(plan.mode == .byTagsOrOrder)
    #expect(plan.pairs.count == 3)
    #expect(plan.pairs.allSatisfy { $0.fits == nil })
}

@Test func halfFitBoundary() {
    let tracks = (1 ... 4).map { chapter($0, "Chapter \($0)", seconds: 100 * $0) }
    let release = SourceRelease(id: "b", title: "Book", artist: "Author", date: nil,
                                tracks: tracks, coverArtAvailable: false, isAudiobook: true)
    func files(_ seconds: [Int]) -> [LoadedTrack] {
        seconds.enumerated().map { index, value in
            audioFile("/book/book-\(index + 1).mp3", seconds: value)
        }
    }

    // Exactly half fit (2 of 4): still a duration match.
    let half = ReleaseMatcher.plan(release: release, files: files([100, 200, 400, 500]))
    #expect(half.mode == .byDuration)
    #expect(half.pairs.map(\.fits) == [true, true, false, false])

    // Fewer than half fit (1 of 4): book-level only.
    let under = ReleaseMatcher.plan(release: release, files: files([100, 260, 400, 500]))
    #expect(under.mode == .bookLevelOnly(.chaptersDoNotFit))
    #expect(under.pairs.isEmpty)
}

@Test func missingFileDurationFallsBackToOrderPath() {
    var files = sampleFiles()
    files[3].durationMs = nil
    let plan = ReleaseMatcher.plan(release: sampleRelease(), files: files)
    #expect(plan.mode == .byTagsOrOrder)
    #expect(plan.pairs.count == 27)
    #expect(plan.pairs.allSatisfy { $0.fits == nil })
    #expect(plan.orderedFiles == files.map(\.url))
}

@Test func musicReleaseWithoutDurationsUnchanged() {
    // Files carry durations but the MusicBrainz-shaped release doesn't, so the
    // tag/order path runs exactly as before the duration path existed.
    let a = LoadedTrack(url: URL(fileURLWithPath: "/m/a.mp3"),
                        tags: TrackTags(fields: ["TITLE": ["Intro"], "TRACKNUMBER": ["1"]]),
                        durationMs: 60000)
    let b = LoadedTrack(url: URL(fileURLWithPath: "/m/b.mp3"),
                        tags: TrackTags(fields: ["TITLE": ["Hello"], "TRACKNUMBER": ["2"]]),
                        durationMs: 200_000)
    let c = LoadedTrack(url: URL(fileURLWithPath: "/m/c.mp3"),
                        tags: TrackTags(fields: ["TITLE": ["Water"], "TRACKNUMBER": ["3"]]),
                        durationMs: 180_000)
    let tracks = [
        SourceTrack(position: 1, title: "Intro", artist: nil, discNumber: 1),
        SourceTrack(position: 2, title: "Hello", artist: nil, discNumber: 1),
        SourceTrack(position: 3, title: "Water", artist: nil, discNumber: 1),
        SourceTrack(position: 4, title: "Outro", artist: nil, discNumber: 1),
    ]
    let release = SourceRelease(id: "r", title: "X", artist: "A", date: "2015",
                                tracks: tracks, coverArtAvailable: false)
    let plan = ReleaseMatcher.plan(release: release, files: [b, c, a])

    #expect(plan.mode == .byTagsOrOrder)
    #expect(plan.pairs == [
        MatchPair(fileURL: a.url, track: tracks[0], confidence: 1.0, fits: nil),
        MatchPair(fileURL: b.url, track: tracks[1], confidence: 1.0, fits: nil),
        MatchPair(fileURL: c.url, track: tracks[2], confidence: 1.0, fits: nil),
    ])
    #expect(plan.unmatchedFiles.isEmpty)
    #expect(plan.unmatchedTracks == [tracks[3]])
    #expect(plan.orderedFiles == [a.url, b.url, c.url])

    // Order path (no track tags): pairs by list order, remainder unmatched.
    let untagged = [b, c, a].map { LoadedTrack(url: $0.url, tags: TrackTags(), durationMs: 1000) }
    let orderPlan = ReleaseMatcher.plan(release: release, files: untagged)
    #expect(orderPlan.mode == .byTagsOrOrder)
    #expect(orderPlan.pairs == [
        MatchPair(fileURL: b.url, track: tracks[0], confidence: 0.5, fits: nil),
        MatchPair(fileURL: c.url, track: tracks[1], confidence: 0.5, fits: nil),
        MatchPair(fileURL: a.url, track: tracks[2], confidence: 0.5, fits: nil),
    ])
    #expect(orderPlan.unmatchedTracks == [tracks[3]])
    #expect(orderPlan.orderedFiles == [b.url, c.url, a.url])
}

// MARK: - File order (QA fixes)

@Test func multiDiscFoldersBeyondNineOrderByDiscAndTrackTags() {
    let ms = irregularLengths(36)
    var files: [LoadedTrack] = []
    for disc in 1 ... 12 {
        for number in 1 ... 3 {
            files.append(LoadedTrack(
                url: URL(fileURLWithPath: "/book/CD\(disc)/Track 0\(number).mp3"),
                tags: TrackTags(fields: [TagKey.track: ["\(number)"], TagKey.disc: ["\(disc)"]]),
                durationMs: ms[(disc - 1) * 3 + (number - 1)]
            ))
        }
    }
    let plan = ReleaseMatcher.plan(release: lengthsRelease(ms), files: files)
    #expect(plan.mode == .byDuration)
    #expect(plan.pairs.count == 36)
    for disc in 1 ... 12 {
        for number in 1 ... 3 {
            let path = "/book/CD\(disc)/Track 0\(number).mp3"
            #expect(position(ofPath: path, in: plan) == (disc - 1) * 3 + number)
        }
    }
}

@Test func trackTagsWithTotalOrderFiles() {
    let ms = irregularLengths(12)
    let files = (1 ... 12).map { number in
        LoadedTrack(url: URL(fileURLWithPath: "/book/\(number) - Title.mp3"),
                    tags: TrackTags(fields: [TagKey.track: ["\(number)/12"]]),
                    durationMs: ms[number - 1])
    }
    let plan = ReleaseMatcher.plan(release: lengthsRelease(ms), files: files)
    #expect(plan.mode == .byDuration)
    #expect(plan.pairs.count == 12)
    for number in 1 ... 12 {
        #expect(position(ofPath: "/book/\(number) - Title.mp3", in: plan) == number)
    }
}

@Test func unpaddedNamesWithoutSeparatorOrderNumerically() {
    let ms = irregularLengths(12)
    let files = (1 ... 12).map { audioFile("/book/Chapter\($0).mp3", ms: ms[$0 - 1]) }
    let plan = ReleaseMatcher.plan(release: lengthsRelease(ms), files: files)
    #expect(plan.pairs.count == 12)
    for number in 1 ... 12 {
        #expect(position(ofPath: "/book/Chapter\(number).mp3", in: plan) == number)
    }
}

@Test func pathFallbackUsesNaturalOrder() {
    // Untagged, no usable filename numbers: CD2 sorts before CD10.
    let paths = ["/b/CD10/Intro.mp3", "/b/CD2/Intro.mp3", "/b/CD1/Intro.mp3"]
    let files = paths.map { audioFile($0, seconds: 60) }
    let release = SourceRelease(
        id: "b", title: "Book", artist: "A", date: nil,
        tracks: (1 ... 3).map { chapter($0, "C\($0)", seconds: 60) },
        coverArtAvailable: false, isAudiobook: true
    )
    let plan = ReleaseMatcher.plan(release: release, files: files)
    let expected = ["/b/CD1/Intro.mp3", "/b/CD2/Intro.mp3", "/b/CD10/Intro.mp3"]
    #expect(plan.orderedFiles.map(\.path) == expected)
}

@Test func equalDurationsMissingLastFileSkipsLastChapter() {
    let release = SourceRelease(
        id: "b", title: "Book", artist: "A", date: nil,
        tracks: (1 ... 10).map { chapter($0, "C\($0)", seconds: 600) },
        coverArtAvailable: false, isAudiobook: true
    )
    let files = (1 ... 9).map { audioFile("/book/\(name($0))", seconds: 600) }
    let plan = ReleaseMatcher.plan(release: release, files: files)
    #expect(plan.mode == .byDuration)
    #expect(position(of: "book-01.mp3", in: plan) == 1)
    #expect(position(of: "book-09.mp3", in: plan) == 9)
    #expect(plan.unmatchedTracks.map(\.position) == [10])
}

@Test func orderPathAudiobookTitleAndTrackOrderAgree() {
    // One chapter has no length, so the order path runs. Files arrive path-sorted
    // (book-1, book-10, book-2, ...); list order must follow the filename numbers.
    var tracks = (1 ... 10).map { chapter($0, "Ch \($0)", seconds: 600) }
    tracks[4] = SourceTrack(position: 5, title: "Ch 5", artist: nil, discNumber: 1, durationMs: nil)
    let release = SourceRelease(
        id: "b", title: "Book", artist: "A", date: nil, tracks: tracks,
        coverArtAvailable: false, isAudiobook: true
    )
    let files = (1 ... 10).map { "book-\($0).mp3" }.sorted().map { audioFile("/book/\($0)", seconds: 600) }
    let plan = ReleaseMatcher.plan(release: release, files: files)
    #expect(plan.mode == .byTagsOrOrder)
    #expect(position(of: "book-10.mp3", in: plan) == 10)
    #expect(position(of: "book-2.mp3", in: plan) == 2)
    #expect(plan.orderedFiles.map(\.lastPathComponent) == (1 ... 10).map { "book-\($0).mp3" })
}

@Test func musicOrderPathKeepsListOrder() {
    let release = SourceRelease(
        id: "m", title: "Album", artist: "A", date: nil,
        tracks: (1 ... 3).map { SourceTrack(position: $0, title: "T\($0)", artist: nil, discNumber: 1) },
        coverArtAvailable: false
    )
    let files = ["b-3.mp3", "b-1.mp3", "b-2.mp3"].map {
        LoadedTrack(url: URL(fileURLWithPath: "/m/\($0)"), tags: TrackTags())
    }
    let plan = ReleaseMatcher.plan(release: release, files: files)
    #expect(plan.orderedFiles.map(\.lastPathComponent) == ["b-3.mp3", "b-1.mp3", "b-2.mp3"])
    #expect(position(of: "b-3.mp3", in: plan) == 1)
}

@Test func namedFileAmongNumberedFilesSortsLast() {
    let ms = irregularLengths(11)
    var files = (1 ... 10).map { audioFile("/book/book-\(String(format: "%02d", $0)).mp3", ms: ms[$0 - 1]) }
    files.append(audioFile("/book/Epilogue.mp3", ms: ms[10]))
    let plan = ReleaseMatcher.plan(release: lengthsRelease(ms), files: files)
    #expect(plan.mode == .byDuration)
    #expect(position(ofPath: "/book/Epilogue.mp3", in: plan) == 11)
    #expect(plan.unmatchedFiles.isEmpty)
    for number in 1 ... 10 {
        #expect(position(ofPath: "/book/\(name(number))", in: plan) == number)
    }
}

@Test func discTagWithTotalOrdersFiles() {
    // Folder names sort the wrong way round; Disc "1/2" and "2/2" decide.
    let ms = irregularLengths(4)
    func file(_ path: String, disc: String, track: String, _ index: Int) -> LoadedTrack {
        LoadedTrack(url: URL(fileURLWithPath: path),
                    tags: TrackTags(fields: [TagKey.track: [track], TagKey.disc: [disc]]),
                    durationMs: ms[index])
    }
    let files = [
        file("/book/A/Track 01.mp3", disc: "2/2", track: "1", 2),
        file("/book/A/Track 02.mp3", disc: "2/2", track: "2", 3),
        file("/book/B/Track 01.mp3", disc: "1/2", track: "1", 0),
        file("/book/B/Track 02.mp3", disc: "1/2", track: "2", 1),
    ]
    let plan = ReleaseMatcher.plan(release: lengthsRelease(ms), files: files)
    #expect(plan.mode == .byDuration)
    #expect(position(ofPath: "/book/B/Track 01.mp3", in: plan) == 1)
    #expect(position(ofPath: "/book/B/Track 02.mp3", in: plan) == 2)
    #expect(position(ofPath: "/book/A/Track 01.mp3", in: plan) == 3)
    #expect(position(ofPath: "/book/A/Track 02.mp3", in: plan) == 4)
}

@Test func onlySomeFilesHaveDiscTagStillOrdersWithoutCrashing() {
    // Disc 1 files are untagged (disc counts as 1) and share track numbers with the
    // tagged Disc 2 files only if the disc tag is ignored. (disc, track) stays unique.
    let ms = irregularLengths(4)
    let files = [
        LoadedTrack(url: URL(fileURLWithPath: "/b/Z/Track 1.mp3"),
                    tags: TrackTags(fields: [TagKey.track: ["1"]]), durationMs: ms[0]),
        LoadedTrack(url: URL(fileURLWithPath: "/b/Z/Track 2.mp3"),
                    tags: TrackTags(fields: [TagKey.track: ["2"]]), durationMs: ms[1]),
        LoadedTrack(url: URL(fileURLWithPath: "/b/A/Track 1.mp3"),
                    tags: TrackTags(fields: [TagKey.track: ["1"], TagKey.disc: ["2"]]), durationMs: ms[2]),
        LoadedTrack(url: URL(fileURLWithPath: "/b/A/Track 2.mp3"),
                    tags: TrackTags(fields: [TagKey.track: ["2"], TagKey.disc: ["2"]]), durationMs: ms[3]),
    ]
    let plan = ReleaseMatcher.plan(release: lengthsRelease(ms), files: files)
    #expect(plan.mode == .byDuration)
    #expect(position(ofPath: "/b/Z/Track 1.mp3", in: plan) == 1)
    #expect(position(ofPath: "/b/Z/Track 2.mp3", in: plan) == 2)
    #expect(position(ofPath: "/b/A/Track 1.mp3", in: plan) == 3)
    #expect(position(ofPath: "/b/A/Track 2.mp3", in: plan) == 4)
}

// MARK: - Helpers

/// Distinct, irregular chapter lengths (10 to 40 minutes) from a fixed-seed LCG.
private func irregularLengths(_ count: Int) -> [Int] {
    var state: UInt64 = 0x2545_F491_4F6C_DD1D
    var out: [Int] = []
    for _ in 0 ..< count {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        out.append((600 + Int((state >> 33) % 1800)) * 1000)
    }
    return out
}

/// An audiobook release whose chapter `n` lasts `ms[n - 1]`.
private func lengthsRelease(_ ms: [Int]) -> SourceRelease {
    SourceRelease(
        id: "b", title: "Book", artist: "A", date: nil,
        tracks: ms.enumerated().map {
            SourceTrack(position: $0.offset + 1, title: "Ch \($0.offset + 1)", artist: nil,
                        discNumber: 1, durationMs: $0.element)
        },
        coverArtAvailable: false, isAudiobook: true
    )
}

private func audioFile(_ path: String, ms: Int) -> LoadedTrack {
    LoadedTrack(url: URL(fileURLWithPath: path), tags: TrackTags(), durationMs: ms)
}

/// The chapter position paired with the file at `path`, if any.
private func position(ofPath path: String, in plan: MatchPlan) -> Int? {
    plan.pairs.first { $0.fileURL.path == path }?.track.position
}

/// Zero-padded sample filename for chapter `number` ("book-06.mp3").
private func name(_ number: Int) -> String {
    String(format: "book-%02d.mp3", number)
}

/// An untagged file at `path` lasting `seconds`.
@Test func duplicateFilenameNumbersFallBackToPathOrder() {
    let paths = ["/b/Disc 2/Track 02.mp3", "/b/Disc 1/Track 01.mp3",
                 "/b/Disc 2/Track 01.mp3", "/b/Disc 1/Track 02.mp3"]
    let files = paths.map { audioFile($0, seconds: 60) }
    let release = SourceRelease(
        id: "b", title: "Book", artist: "A", date: nil,
        tracks: (1 ... 4).map { chapter($0, "C\($0)", seconds: 60) },
        coverArtAvailable: false, isAudiobook: true
    )
    let plan = ReleaseMatcher.plan(release: release, files: files)
    #expect(plan.mode == .byDuration)
    #expect(plan.orderedFiles.map(\.path) == paths.sorted())
}

/// Two 120 s files against four 60 s chapters with the given titles, so the
/// one-to-one fit fails and chapter grouping runs.
private func groupTitles(_ titles: [String]) -> [String] {
    let release = SourceRelease(
        id: "g", title: "Book", artist: "A", date: nil,
        tracks: titles.enumerated().map { chapter($0.offset + 1, $0.element, seconds: 60) },
        coverArtAvailable: false, isAudiobook: true
    )
    let files = [audioFile("/b/p1.mp3", seconds: 120), audioFile("/b/p2.mp3", seconds: 120)]
    let plan = ReleaseMatcher.plan(release: release, files: files)
    #expect(plan.mode == .byChapterGroups)
    return plan.pairs.map(\.track.title)
}

@Test func groupTitleSkipsBlankFirstChapter() {
    #expect(groupTitles(["", "Two", "Three", "Four"]) == ["Two", "Three – Four"])
}

@Test func groupTitleIsEmptyWhenAllChaptersBlank() {
    #expect(groupTitles(["", "  ", "Three", "Four"]) == ["", "Three – Four"])
}

@Test func groupTitleUsesEqualFirstAndLastOnce() {
    #expect(groupTitles(["Same", "", "Same", "Four"]) == ["Same", "Same – Four"])
}

private func audioFile(_ path: String, seconds: Int) -> LoadedTrack {
    LoadedTrack(url: URL(fileURLWithPath: path), tags: TrackTags(), durationMs: seconds * 1000)
}

private func chapter(_ position: Int, _ title: String, seconds: Int) -> SourceTrack {
    SourceTrack(position: position, title: title, artist: nil, discNumber: 1,
                durationMs: seconds * 1000)
}

/// The 27 sample files, `book-01.mp3` … `book-27.mp3`, untagged.
private func sampleFiles() -> [LoadedTrack] {
    sampleFileSeconds.enumerated().map { index, seconds in
        audioFile("/book/\(name(index + 1))", seconds: seconds)
    }
}

/// The sample book's 27 chapters with Audible's intro/outro trim.
private func sampleRelease() -> SourceRelease {
    let tracks = sampleChapterSeconds.enumerated().map { index, seconds in
        let number = index + 1
        let title = switch number {
        case 1: "Opening Credits"
        case 2: "PDF Enhancement Notice"
        case 27: "End Credits"
        default: "Chapter \(number - 2)"
        }
        return chapter(number, title, seconds: seconds)
    }
    return SourceRelease(id: "B0SAMPLE", title: "Sample Book", artist: "Author", date: nil,
                         tracks: tracks, coverArtAvailable: true, isAudiobook: true,
                         durationTrim: sampleTrim)
}

/// The chapter position paired with the file named `fileName`, if any.
private func position(of fileName: String, in plan: MatchPlan) -> Int? {
    plan.pairs.first { $0.fileURL.lastPathComponent == fileName }?.track.position
}

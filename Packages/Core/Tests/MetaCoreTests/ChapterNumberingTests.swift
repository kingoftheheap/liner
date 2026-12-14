import Foundation
import Testing
@testable import MetaCore

private func track(_ name: String, title: String? = nil) -> LoadedTrack {
    var fields: [String: [String]] = [:]
    if let title { fields["TITLE"] = [title] }
    return LoadedTrack(
        url: URL(fileURLWithPath: "/audiobook/\(name)"),
        tags: TrackTags(fields: fields)
    )
}

@Test func detectsNumberedChapters() {
    #expect(ChapterParser.detect(in: "Chapter 3")?.kind == .numbered(3))
    #expect(ChapterParser.detect(in: "Part 02 - The Return")?.kind == .numbered(2))
    #expect(ChapterParser.detect(in: "chapter twelve")?.kind == .numbered(12))
    #expect(ChapterParser.detect(in: "Section #4.")?.kind == .numbered(4))
}

@Test func detectsFrontAndBackMatter() {
    #expect(ChapterParser.detect(in: "00 Introduction")?.kind == .frontMatter)
    #expect(ChapterParser.detect(in: "Prologue")?.kind == .frontMatter)
    #expect(ChapterParser.detect(in: "Epilogue")?.kind == .backMatter)
    #expect(ChapterParser.detect(in: "A Quiet Night") == nil)
}

@Test func sequentialNumberingHandlesIntroShift() {
    // Intro first, then chapters: numbering is sequential, so Chapter 1 -> track 2.
    let tracks = [
        track("00 Introduction.mp3"),
        track("01 Chapter 1.mp3"),
        track("02 Chapter 2.mp3"),
    ]
    let plan = TrackNumberPlanner.plan(tracks)
    #expect(plan.map(\.number) == [1, 2, 3])
    #expect(plan.map(\.detectedLabel) == ["Introduction", "Chapter 1", "Chapter 2"])
}

@Test func reorderByDetectedFixesOutOfOrderFiles() {
    let tracks = [
        track("file_c.mp3", title: "Chapter 2"),
        track("file_a.mp3", title: "Introduction"),
        track("file_b.mp3", title: "Chapter 1"),
    ]
    let plan = TrackNumberPlanner.plan(tracks, options: .init(reorderByDetected: true))
    #expect(plan.map(\.detectedLabel) == ["Introduction", "Chapter 1", "Chapter 2"])
    #expect(plan.map(\.number) == [1, 2, 3])
    #expect(plan.first?.fileName == "file_a.mp3")
}

@Test func numberFormattingPadsAndAddsTotal() {
    let padded = TrackNumberOptions(padding: 2)
    #expect(TrackNumberPlanner.formatted(3, total: 12, options: padded) == "03")

    let withTotal = TrackNumberOptions(padding: 2, includeTotal: true)
    #expect(TrackNumberPlanner.formatted(3, total: 12, options: withTotal) == "03/12")

    let plain = TrackNumberOptions(padding: 0)
    #expect(TrackNumberPlanner.formatted(7, total: 9, options: plain) == "7")
}

@Test func startValueOffsetsNumbering() {
    let tracks = [track("a.mp3"), track("b.mp3")]
    let plan = TrackNumberPlanner.plan(tracks, options: .init(start: 0))
    #expect(plan.map(\.number) == [0, 1])
}

/// #40: front- and back-matter words count only as whole words, and a title that names
/// its chapter is that chapter.
@Test func matterWordsMatchWholeWordsOnly() {
    #expect(ChapterParser.detect(in: "Chapter 2 - Introducing the Crew")?.kind == .numbered(2))
    #expect(ChapterParser.detect(in: "Introvert") == nil)
    #expect(ChapterParser.detect(in: "Unacknowledged Debts") == nil)
    #expect(ChapterParser.detect(in: "Discredits") == nil)
    #expect(ChapterParser.detect(in: "Chapter 9 - The Credits Roll")?.kind == .numbered(9))
    // Still detected: separators, digits and underscores end a word.
    #expect(ChapterParser.detect(in: "00_Intro")?.kind == .frontMatter)
    #expect(ChapterParser.detect(in: "Intro2")?.kind == .frontMatter)
    #expect(ChapterParser.detect(in: "99-credits")?.kind == .backMatter)
    #expect(ChapterParser.detect(in: "Acknowledgements")?.label == "Acknowledgments")
    #expect(ChapterParser.detect(in: "About  the Author")?.kind == .backMatter)
    // Only "chapter" outranks the words: a part named Epilogue is still back matter.
    #expect(ChapterParser.detect(in: "Part 3 - Epilogue")?.kind == .backMatter)
}

@Test func introducingTitleNoLongerReordersAsIntro() {
    let titles = [
        "Chapter 1 - Arrival",
        "Chapter 2 - Introducing the Crew",
        "Chapter 3 - Departure",
    ]
    #expect(titles.map { ChapterParser.detect(in: $0)?.sortKey.1 } == [1, 2, 3])
}

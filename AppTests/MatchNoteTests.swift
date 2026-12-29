import Foundation
import SwiftUI
import Testing
@testable import Liner
@testable import TagSources

// The Get Tags preview's note for each match mode. Files holding several chapters get
// titles like "Chapter 5 – Chapter 8", which read as wrong without saying why, and no
// warning shows, so the note also points to Split by chapters.

@MainActor
@Test func chapterGroupsNoteExplainsTheRangesAndPointsToSplit() {
    #expect(TagSourceSheet.modeMessage(.byChapterGroups, orderIsKnown: true) ==
        "Each file holds several chapters, so its title names the first and last, like “Chapter 5 – Chapter 8”. To make one file per chapter, use Split by chapters below.")
}

@MainActor
@Test func otherMatchNotesAreUnchanged() {
    #expect(TagSourceSheet.modeMessage(.byTagsOrOrder, orderIsKnown: true) == nil)
    #expect(TagSourceSheet.modeMessage(.byDuration, orderIsKnown: false) == nil)
    #expect(TagSourceSheet.modeMessage(.bookLevelOnly(.noChapters), orderIsKnown: true) ==
        "No chapter list available for this book.")
    #expect(TagSourceSheet.modeMessage(.bookLevelOnly(.chaptersDoNotFit), orderIsKnown: true) ==
        "These files don't line up with the book's chapters — only book details and track order will be written.")
    #expect(TagSourceSheet.modeMessage(.bookLevelOnly(.chaptersDoNotFit), orderIsKnown: false) ==
        "These files don't line up with the book's chapters, and their names and Track tags don't give an order — only book details will be written.")
    #expect(TagSourceSheet.modeMessage(.byLength, orderIsKnown: false) ==
        "The file names don't give an order, so each file was matched to the chapter of the same length.")
}

/// Red: files that don't line up (a warning), and files holding several chapters, whose
/// range titles are easy to misread (user request, PR #76).
@MainActor
@Test func chapterRangeAndMisalignedNotesAreRed() {
    #expect(TagSourceSheet.noteIsRed(.byChapterGroups))
    #expect(TagSourceSheet.noteIsRed(.bookLevelOnly(.chaptersDoNotFit)))
    #expect(!TagSourceSheet.noteIsRed(.bookLevelOnly(.noChapters)))
    #expect(!TagSourceSheet.noteIsRed(.byLength))
}

// Each kind of warning mark in the preview list is explained in a note above it, so its
// meaning doesn't depend on hovering over the mark (the mark's own tip didn't show).

@MainActor
@Test func warningNotesExplainEachKindOfMarkWithItsCount() {
    let pairs = [
        pair("a", confidence: 0.3, fits: nil),
        pair("b", confidence: 0.2, fits: nil),
        pair("c", confidence: 1.0, fits: false),
        pair("d", confidence: 1.0, fits: true, ambiguous: true),
        pair("e", confidence: 0.9, fits: nil),
    ]
    #expect(TagSourceSheet.warningNotes(pairs) == [
        "2 files' titles or names don't match their tracks. Check the marked rows before you apply.",
        "1 file is a different length from its chapter. Check the marked row before you apply.",
        "1 file has almost the same length as another file or chapter. Listen to it, then tick it if the chapter is right.",
    ])
}

@MainActor
@Test func warningNotesUseTheRightPluralAndStayEmptyWithoutMarks() {
    #expect(TagSourceSheet.warningNotes([pair("a", confidence: 0.1, fits: nil)]) ==
        ["1 file's title or name doesn't match its track. Check the marked row before you apply."])
    #expect(TagSourceSheet.warningNotes([
        pair("a", confidence: 1.0, fits: false), pair("b", confidence: 1.0, fits: false),
    ]) ==
        [
            "2 files are a different length from their chapters. Check the marked rows before you apply.",
        ])
    #expect(TagSourceSheet.warningNotes([
        pair("a", confidence: 1.0, fits: true, ambiguous: true),
        pair("b", confidence: 1.0, fits: true, ambiguous: true),
    ]) ==
        [
            "2 files have almost the same length as another file or chapter. Listen to them, then tick the ones whose chapter is right.",
        ])
    #expect(TagSourceSheet.warningNotes([pair("a", confidence: 0.9, fits: nil),
                                         pair("b", confidence: 0.3, fits: true)]).isEmpty)
}

private func pair(_ name: String, confidence: Double, fits: Bool?,
                  ambiguous: Bool = false) -> MatchPair
{
    MatchPair(fileURL: URL(fileURLWithPath: "/m/\(name).mp3"),
              track: SourceTrack(position: 1, title: "T", artist: nil, discNumber: 1),
              confidence: confidence, fits: fits, isAmbiguous: ambiguous)
}

/// A search result is green only when its song list is exactly the open files: a deluxe
/// edition that also holds every file has other tracks, so it stays grey.
@MainActor
@Test func onlyTheExactEditionIsGreen() {
    #expect(TagSourceSheet
        .matchColor(EditionFit(found: 12, otherTracks: 0), fileCount: 12) == .green)
    #expect(TagSourceSheet
        .matchColor(EditionFit(found: 12, otherTracks: 4), fileCount: 12) == .secondary)
    #expect(TagSourceSheet
        .matchColor(EditionFit(found: 11, otherTracks: 0), fileCount: 12) == .secondary)
}

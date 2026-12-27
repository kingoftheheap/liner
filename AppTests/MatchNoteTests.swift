import TagSources
import Testing
@testable import Liner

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

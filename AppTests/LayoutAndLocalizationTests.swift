import Foundation
import MetaCore
import Testing
@testable import Liner

// M8 PR 3b (NFR-04): layout, wording and localization readiness.

/// Numeric columns are right-aligned with monospaced digits; text columns are not.
@Test func numericColumnsAreTrackDiscAndYear() {
    #expect(ColumnSpec.tag(TagKey.track, "Track").isNumeric)
    #expect(ColumnSpec.tag(TagKey.disc, "Disc").isNumeric)
    #expect(ColumnSpec.tag(TagKey.date, "Year").isNumeric)
    #expect(ColumnSpec.tag("bpm", "BPM").isNumeric) // custom keys match case-insensitively
    #expect(!ColumnSpec.tag(TagKey.title, "Title").isNumeric)
    #expect(!ColumnSpec.tag(TagKey.comment, "Comment").isNumeric)
    #expect(!ColumnSpec.fileName.isNumeric)
}

/// Guide bar step labels are the toolbar button names; the longer text is the hover help.
@Test func guideLabelsMatchToolbarNames() {
    #expect(GuideStep.allCases.map(\.label) == ["Get Tags", "Save", "Rename Files"])
    for mode in TaggingMode.allCases {
        for step in GuideStep.allCases {
            #expect(!mode.guideHelp(step).isEmpty)
        }
    }
}

/// The example Saved Edit names are built from a localizable base name; a duplicate
/// takes the base name without "(Example)".
@Test func exampleSavedEditNames() {
    #expect(TaggingMode.audiobooks.exampleSavedEdit.name == "Audiobook cleanup (Example)")
    #expect(TaggingMode.music.exampleSavedEdit.name == "Album cleanup (Example)")
    #expect(TaggingMode.audiobooks.exampleBaseName == "Audiobook cleanup")
    #expect(TaggingMode.music.exampleBaseName == "Album cleanup")
}

/// Saved Edits action names are Title Case, matching Quick Actions, in menu order.
@Test func savedEditActionTitlesAreTitleCase() {
    #expect(Action.newActionTemplates.map(\.title) == [
        "Set Value", "Change Case", "Find & Replace", "Copy / Move Field",
        "Import from Filename", "Remove Field", "Merge Fields", "Split Field", "Import Cover",
    ])
}

// MARK: Localization readiness

/// Plurals come from the String Catalog's plural rules (`Localizable.xcstrings`), not from
/// a hand-built "s". The tests run inside the app bundle, so this fails if the catalog is
/// missing from the bundle or its plural entries don't resolve.
@Test func fileCountUsesCatalogPlurals() {
    #expect(CountText.files(1) == "1 file")
    #expect(CountText.files(2) == "2 files")
    #expect(CountText.files(0) == "0 files")
}

@Test func countTextPluralsResolve() {
    #expect(CountText.allFiles(1) == "all 1 file")
    #expect(CountText.selectedFiles(2) == "2 selected files")
    #expect(CountText.couldNotSave(1) == "Couldn't save 1 file:")
    #expect(CountText.couldNotSave(3) == "Couldn't save 3 files:")
    #expect(CountText.couldNotRename(1) == "Couldn't rename 1 file:")
    #expect(CountText.couldNotRename(2) == "Couldn't rename 2 files:")
    #expect(CountText.couldNotImportCover(1)
        ==
        "Couldn't import a cover for 1 file (the named file is missing or not a PNG/JPEG image).")
    #expect(CountText.couldNotImportCover(2)
        ==
        "Couldn't import a cover for 2 files (the named file is missing or not a PNG/JPEG image).")
    #expect(CountText.matchesFiles(1, of: 1) == "Matches 1 of your 1 file")
    #expect(CountText.matchesFiles(11, of: 12) == "Matches 11 of your 12 files")
    #expect(CountText.matchesFiles(12, of: 12, otherTracks: 0) == "Matches 12 of your 12 files")
    #expect(CountText.matchesFiles(12, of: 12, otherTracks: 1)
        == "Matches 12 of your 12 files, plus 1 other track")
    #expect(CountText.matchesFiles(1, of: 1, otherTracks: 4)
        == "Matches 1 of your 1 file, plus 4 other tracks")
    #expect(CountText.renameButton(0) == "Rename Files")
    #expect(CountText.renameButton(1) == "Rename 1 File")
    #expect(CountText.renameButton(4) == "Rename 4 Files")
    #expect(CountText.runOnAllQuestion(1) == "Run on all 1 file?")
    #expect(CountText.runOnAllQuestion(5) == "Run on all 5 files?")
    #expect(CountText.runOnAllButton(1) == "Run on all 1 file")
    #expect(CountText.runOnAllButton(5) == "Run on all 5 files")
    #expect(CountText.customSources(1) == "1 custom source.")
    #expect(CountText.customSources(0) == "0 custom sources.")
    #expect(CountText.savedEdits(1) == "1 saved edit")
    #expect(CountText.savedEdits(3) == "3 saved edits")
    #expect(CountText.backups(1) == "1 backup")
    #expect(CountText.backups(12) == "12 backups")
    #expect(CountText.candidatesParsed(1) == "1 candidate parsed.")
    #expect(CountText.candidatesParsed(4) == "4 candidates parsed.")
    #expect(CountText.tracks(1) == "1 track")
    #expect(CountText.tracks(12) == "12 tracks")
}

/// Two counts in one sentence, each with its own plural rule (catalog substitutions).
@Test func customSourceSummaryPluralizesEachCount() {
    #expect(CountText.customSourceSummary(custom: 1, builtIn: 1)
        == "1 custom source defined, plus 1 built-in source.")
    #expect(CountText.customSourceSummary(custom: 0, builtIn: 2)
        == "0 custom sources defined, plus 2 built-in sources.")
    #expect(CountText.customSourceSummary(custom: 3, builtIn: 1)
        == "3 custom sources defined, plus 1 built-in source.")
}

/// Labels are separate from stored values: column titles saved with the layout keep their
/// English text, and the English labels match them.
@Test func labelsMatchStoredEnglishValues() {
    for field in ColumnSpec.candidates {
        #expect(field.label == field.title)
        #expect(ColumnSpec.tag(field.key, field.title).displayTitle == field.title)
    }
    #expect(ColumnSpec.fileName.displayTitle == "File")
    #expect(ColumnSpec.tag("MOOD", "Mood").displayTitle == "Mood") // custom: stored title
    #expect(TaggingMode.audiobooks.displayName == "Audiobooks")
    #expect(TaggingMode.music.displayName == "Music")
}

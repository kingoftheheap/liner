import Foundation
import Testing
@testable import MetaCore

// CPY-02 / AG-02 (#7): values built from a %token% pattern over the file's own fields.

private let tags = TrackTags(fields: [
    "ARTIST": ["Sam Author"], "ALBUM": ["Sample Title"], "TRACKNUMBER": ["3/12"],
    "NARRATOR": ["Nora Reader"], "TITLE": ["1. The First Day"],
])

@Test func patternValueFillsTokensWithoutFilenameCleanup() {
    #expect(RenamePattern("%artist% - %album%").renderValue(tags: tags) == "Sam Author - Sample Title")
    // A "/" or ":" in a value stays: this is a tag value, not a filename.
    let slashed = TrackTags(fields: ["ARTIST": ["AC/DC"], "ALBUM": ["Live: 1991"]])
    #expect(RenamePattern("%artist% %album%").renderValue(tags: slashed) == "AC/DC Live: 1991")
    // Track gives the number only, as in Rename.
    #expect(RenamePattern("Track %track%").renderValue(tags: tags) == "Track 3")
}

@Test func patternValueReadsAnyFieldByKey() {
    #expect(RenamePattern("read by %narrator%").renderValue(tags: tags) == "read by Nora Reader")
    #expect(RenamePattern("%chaptertitle%").renderValue(tags: tags) == "Chapter 1 - The First Day")
}

@Test func patternValueIsNilWhenEveryTokenIsEmpty() {
    #expect(RenamePattern("%composer% - %genre%").renderValue(tags: tags) == nil)
    // One empty token among filled ones still renders.
    #expect(RenamePattern("%artist% - %genre%").renderValue(tags: tags) == "Sam Author - ")
    // No tokens: the text itself, including a lone %.
    #expect(RenamePattern("50% off").renderValue(tags: tags) == "50% off")
}

@Test func formatFieldEditsOnlyWhenThePatternHasData() {
    let edits = QuickActionPlanner.formatField(pattern: "%artist% - %album%", into: "COMMENT", tags: tags)
    #expect(edits.count == 1)
    #expect(edits.first?.key == "COMMENT")
    #expect(edits.first?.values == ["Sam Author - Sample Title"])
    #expect(QuickActionPlanner.formatField(pattern: "%genre%", into: "COMMENT", tags: tags).isEmpty)
}

@Test func setValueActionExpandsTokens() {
    let group = ActionGroup(name: "g", actions: [
        .setValue(key: "ALBUMARTIST", value: "%artist%"),
        .setValue(key: "COMMENT", value: "%genre%"), // no data: left alone
        .setValue(key: "GENRE", value: "Audiobook"), // literal, as before
    ])
    let edits = ActionGroupRunner.result(
        for: group, on: tags, url: URL(fileURLWithPath: "/b/x.mp3")
    ).edits
    #expect(edits.contains { $0.key == "ALBUMARTIST" && $0.values == ["Sam Author"] })
    #expect(!edits.contains { $0.key == "COMMENT" })
    #expect(edits.contains { $0.key == "GENRE" && $0.values == ["Audiobook"] })
}

@Test func setValueSeesEarlierActions() {
    // Each action sees the previous one's result, so a later Set Value can use a field an
    // earlier action filled.
    let group = ActionGroup(name: "g", actions: [
        .setValue(key: "GENRE", value: "Audiobook"),
        .setValue(key: "COMMENT", value: "%genre% by %artist%"),
    ])
    let edits = ActionGroupRunner.result(
        for: group, on: tags, url: URL(fileURLWithPath: "/b/x.mp3")
    ).edits
    #expect(edits.contains { $0.key == "COMMENT" && $0.values == ["Audiobook by Sam Author"] })
}

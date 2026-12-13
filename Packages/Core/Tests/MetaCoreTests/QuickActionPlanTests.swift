import Foundation
import Testing
@testable import MetaCore

// Per-track edit computation for the quick actions (CPY/QA). Pure and portable so
// the data-loss fixes (#10 multi-value, #11 empty-source) are unit-testable and the
// logic is reusable by action groups (M6).

// MARK: Copy field (CPY / #10 / #11)

@Test func copyFieldPreservesAllSourceValues() {
    // #10: a multi-valued source must copy every value, not just the first.
    let tags = TrackTags(fields: ["ARTIST": ["Adele", "Beyoncé"]])
    let edits = QuickActionPlanner.copyField(
        from: "ARTIST",
        to: "ALBUMARTIST",
        move: false,
        tags: tags
    )
    #expect(edits.count == 1)
    #expect(edits[0].key == "ALBUMARTIST")
    #expect(edits[0].values == ["Adele", "Beyoncé"])
}

@Test func copyFieldWithEmptySourceEmitsNoEdit() {
    // #11: an empty source must not clear an existing destination.
    let tags = TrackTags(fields: ["ALBUMARTIST": ["Keep Me"]])
    let edits = QuickActionPlanner.copyField(
        from: "ARTIST",
        to: "ALBUMARTIST",
        move: false,
        tags: tags
    )
    #expect(edits.isEmpty)
}

@Test func copyFieldMoveClearsSource() {
    let tags = TrackTags(fields: ["ARTIST": ["Adele"]])
    let edits = QuickActionPlanner.copyField(
        from: "ARTIST",
        to: "ALBUMARTIST",
        move: true,
        tags: tags
    )
    #expect(edits.contains { $0.key == "ALBUMARTIST" && $0.values == ["Adele"] })
    #expect(edits.contains { $0.key == "ARTIST" && $0.values == [] })
}

@Test func copyFieldWithEmptyStringSourceEmitsNoEdit() {
    // #11 (verify-pass): a present-but-empty source ([""]) must count as empty, so it
    // can't overwrite a populated destination.
    let tags = TrackTags(fields: ["ARTIST": [""], "ALBUMARTIST": ["Keep Me"]])
    let edits = QuickActionPlanner.copyField(
        from: "ARTIST",
        to: "ALBUMARTIST",
        move: false,
        tags: tags
    )
    #expect(edits.isEmpty)
}

@Test func copyFieldDropsEmptyStringsFromMultiValueSource() {
    let tags = TrackTags(fields: ["ARTIST": ["Adele", "", "Beyoncé"]])
    let edits = QuickActionPlanner.copyField(
        from: "ARTIST",
        to: "ALBUMARTIST",
        move: false,
        tags: tags
    )
    #expect(edits[0].values == ["Adele", "Beyoncé"])
}

@Test func copyFieldMoveWithEmptySourceEmitsNoEdit() {
    // Nothing to move; must not clear the destination.
    let tags = TrackTags(fields: ["ALBUMARTIST": ["Keep Me"]])
    let edits = QuickActionPlanner.copyField(
        from: "ARTIST",
        to: "ALBUMARTIST",
        move: true,
        tags: tags
    )
    #expect(edits.isEmpty)
}

// MARK: Change case (QA-02 / #10)

@Test func changeCaseTransformsEveryValue() {
    let tags = TrackTags(fields: ["GENRE": ["rock", "pop"]])
    let edits = QuickActionPlanner.changeCase("GENRE", to: .title, tags: tags)
    #expect(edits.count == 1)
    #expect(edits[0].values == ["Rock", "Pop"])
}

@Test func changeCaseOnAbsentFieldEmitsNoEdit() {
    let edits = QuickActionPlanner.changeCase("GENRE", to: .title, tags: TrackTags())
    #expect(edits.isEmpty)
}

// MARK: Find & replace (QA-03 / #10)

@Test func findReplaceTransformsEveryValue() {
    let tags = TrackTags(fields: ["GENRE": ["hip_hop", "trip_hop"]])
    let edits = QuickActionPlanner.findReplace(
        key: "GENRE", find: "_", replace: " ", regex: false,
        caseInsensitive: false, groupReferences: false, tags: tags
    )
    #expect(edits[0].values == ["hip hop", "trip hop"])
}

@Test func findReplaceOnAbsentFieldEmitsNoEdit() {
    let edits = QuickActionPlanner.findReplace(
        key: "GENRE", find: "_", replace: " ", regex: false,
        caseInsensitive: false, groupReferences: false, tags: TrackTags()
    )
    #expect(edits.isEmpty)
}

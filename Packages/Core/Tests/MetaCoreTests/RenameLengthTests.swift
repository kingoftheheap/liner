import Foundation
import Testing
@testable import MetaCore

// #65: macOS allows at most 255 bytes per file or folder name. The preview flags a longer
// name instead of letting the rename fail; "Shorten long names" cuts it to fit; and
// suggested patterns are the ones that fit every file.

private func track(_ path: String, _ fields: [String: [String]]) -> LoadedTrack {
    LoadedTrack(url: URL(fileURLWithPath: path), tags: TrackTags(fields: fields))
}

private func bytes(_ name: String) -> Int {
    name.decomposedStringWithCanonicalMapping.utf8.count
}

@Test func tooLongNameIsFlaggedAndLeftInPlace() throws {
    let long = track("/m/a.mp3", ["TITLE": [String(repeating: "x", count: 300)]])
    let proposal = try #require(RenamePlanner.plan([long], pattern: RenamePattern("%title%")).first)
    #expect(proposal.nameTooLong)
    #expect(proposal.problem == "name too long (304 of 255 bytes)")
    #expect(!proposal.changes)
}

@Test func lengthCountsDecomposedBytes() {
    // "é" is 2 bytes precomposed but 3 decomposed (HFS+ stores names decomposed).
    let fits = track("/m/a.mp3", ["TITLE": [String(repeating: "é", count: 83)]]) // 249 + 4
    let over = track("/m/b.mp3", ["TITLE": [String(repeating: "é", count: 84)]]) // 252 + 4
    let plan = RenamePlanner.plan([fits, over], pattern: RenamePattern("%title%"))
    #expect(plan.map(\.nameTooLong) == [false, true])
}

@Test func shorteningCutsAtACharacterAndKeepsTheExtension() throws {
    let title = String(repeating: "a", count: 249) + " – " + String(repeating: "b", count: 50)
    let file = track("/m/a.mp3", ["TITLE": [title]])
    let proposal = try #require(RenamePlanner.plan(
        [file], pattern: RenamePattern("%title%"), shortenLongNames: true
    ).first)
    #expect(!proposal.nameTooLong)
    // 251 bytes fit before ".mp3"; the cut lands after "a…a " and the dangling space goes.
    #expect(proposal.destination.lastPathComponent == String(repeating: "a", count: 249) + ".mp3")
}

@Test func longFolderNameIsFlaggedOrShortened() throws {
    let file = track("/m/a.mp3", ["ALBUM": [String(repeating: "f", count: 260)], "TITLE": ["One"]])
    let pattern = RenamePattern("%album%/%title%")
    let flagged = try #require(RenamePlanner.plan([file], pattern: pattern).first)
    #expect(flagged.problem == "name too long (260 of 255 bytes)")
    let shortened = try #require(RenamePlanner
        .plan([file], pattern: pattern, shortenLongNames: true).first)
    #expect(shortened.destinationName == String(repeating: "f", count: 255) + "/One.mp3")
}

@Test func collisionSuffixStillFitsOnANameAtTheLimit() {
    let title = String(repeating: "t", count: 251) // exactly 255 bytes with ".mp3"
    let plan = RenamePlanner.plan(
        [track("/m/a.mp3", ["TITLE": [title]]), track("/m/b.mp3", ["TITLE": [title]])],
        pattern: RenamePattern("%title%")
    )
    #expect(plan.allSatisfy { $0.problem == nil })
    #expect(plan.map { bytes($0.destination.lastPathComponent) }.allSatisfy { $0 <= 255 })
    #expect(plan[1].destination.lastPathComponent.hasSuffix(" (1).mp3"))
}

@Test func eachTokenRemovedTakesItsSeparatorWithIt() {
    #expect(RenamePattern("%track%. %album% - %title%").withEachTokenRemoved == [
        "%album% - %title%", "%track%. %title%", "%track%. %album%",
    ])
    #expect(RenamePattern("%title%").withEachTokenRemoved.isEmpty)
}

@Test func suggestedPatternsAreOnlyThoseThatFitEveryFile() {
    let files = [
        track("/m/01.mp3", ["TRACKNUMBER": ["1"], "ALBUM": ["Book"], "TITLE": ["Short"]]),
        track(
            "/m/02.mp3",
            ["TRACKNUMBER": ["2"], "ALBUM": ["Book"], "TITLE": [String(repeating: "c", count: 280)]]
        ),
    ]
    let suggestions = RenamePlanner.patternsThatFit(
        files,
        instead: RenamePattern("%track%. %album% - %title%")
    )
    #expect(suggestions == ["%track%. %album%"])
}

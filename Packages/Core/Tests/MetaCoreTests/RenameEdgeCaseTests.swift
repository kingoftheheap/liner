import Foundation
import Testing
@testable import MetaCore

// Rename edge cases from the #36 QA pass: literal %, swaps, invisible names,
// chapter title forms, and a folder that clashes with an existing file.

private func track(_ path: String, _ fields: [String: [String]]) -> LoadedTrack {
    LoadedTrack(url: URL(fileURLWithPath: path), tags: TrackTags(fields: fields))
}

private func tempDir() throws -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("rename-edge-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

private func write(_ text: String, to url: URL) throws {
    try text.write(to: url, atomically: true, encoding: .utf8)
}

private func read(_ url: URL) throws -> String {
    try String(contentsOf: url, encoding: .utf8)
}

// MARK: Collision suffix placement (#4)

@Test func collisionSuffixGoesAtEndOfDottedNameWithoutExtension() {
    let drWho = TrackTags(fields: ["TITLE": ["Dr. Who"]])
    let plan = RenamePlanner.plan(
        [LoadedTrack(url: URL(fileURLWithPath: "/m/a"), tags: drWho),
         LoadedTrack(url: URL(fileURLWithPath: "/m/b"), tags: drWho)],
        pattern: RenamePattern("%title%")
    )
    #expect(plan.map(\.destination.lastPathComponent) == ["Dr. Who", "Dr. Who (1)"])

    let notes = TrackTags(fields: ["TITLE": ["notes.v2"]])
    let plan2 = RenamePlanner.plan(
        [LoadedTrack(url: URL(fileURLWithPath: "/m/a"), tags: notes),
         LoadedTrack(url: URL(fileURLWithPath: "/m/b"), tags: notes)],
        pattern: RenamePattern("%title%")
    )
    #expect(plan2.map(\.destination.lastPathComponent) == ["notes.v2", "notes.v2 (1)"])
}

@Test func collisionSuffixStillGoesBeforeRealExtension() {
    let tags = TrackTags(fields: ["TITLE": ["Dr. Who"]])
    let plan = RenamePlanner.plan(
        [LoadedTrack(url: URL(fileURLWithPath: "/m/a.mp3"), tags: tags),
         LoadedTrack(url: URL(fileURLWithPath: "/m/b.mp3"), tags: tags)],
        pattern: RenamePattern("%title%")
    )
    #expect(plan.map(\.destination.lastPathComponent) == ["Dr. Who.mp3", "Dr. Who (1).mp3"])
}

// MARK: Literal percent (#5)

@Test func percentNotStartingATokenIsLiteral() {
    let tags = TrackTags(fields: ["TITLE": ["Song"]])
    #expect(RenamePattern("50% off %title%").render(tags: tags) == "50% off Song")
    #expect(RenamePattern("100% %title%").render(tags: tags) == "100% Song")
    #expect(RenamePattern("50% %title% 50%").render(tags: tags) == "50% Song 50%")
    #expect(RenamePattern("%%title%").render(tags: tags) == "%Song")
    #expect(RenamePattern("%track").render(tags: tags) == "%track")
}

@Test func hasTokenRequiresAWellFormedToken() {
    #expect(RenamePattern("%title%").hasToken)
    #expect(!RenamePattern("100%").hasToken)
    #expect(!RenamePattern("50% off").hasToken)
}

// MARK: Invisible-only names (#6)

@Test func invisibleOnlyTitleFallsBackToOriginalStem() {
    func plan(_ title: String) -> String {
        RenamePlanner.plan([track("/m/orig.mp3", ["TITLE": [title]])], pattern: RenamePattern("%title%"))[0]
            .destination.path
    }
    #expect(plan("\u{200B}") == "/m/orig.mp3")
    #expect(plan("\u{200D}") == "/m/orig.mp3")
    #expect(plan("\u{FEFF}") == "/m/orig.mp3")
    #expect(plan("\u{200B} \u{200C}") == "/m/orig.mp3")
    #expect(plan("\u{200B}Song") == "/m/Song.mp3")
}

// MARK: Chapter title forms (#9)

@Test func chapterTitleAcceptsCompactAndZeroPaddedForms() {
    func c(_ t: String) -> String {
        RenamePattern("%chaptertitle%").render(tags: TrackTags(fields: ["TITLE": [t]]))
    }
    #expect(c("1.Title") == "Chapter 1 - Title")
    #expect(c("01. Foo") == "Chapter 1 - Foo")
    #expect(c(" 1. Foo") == "Chapter 1 - Foo")
    #expect(c("1.5 Foo") == "1.5 Foo")
    #expect(c("1. ") == "1.")
}

// MARK: Collision key (APFS normalization)

@Test func collisionKeyFoldsNormalizationAndCase() {
    // Compare scalars: Swift's String == already treats NFC and NFD as equal, so a
    // plain == would pass even without normalization.
    let nfc = RenamePlanner.collisionKey("Caf\u{E9}")
    let nfd = RenamePlanner.collisionKey("Cafe\u{301}")
    #expect(Array(nfc.unicodeScalars) == Array(nfd.unicodeScalars))
    #expect(Array(RenamePlanner.collisionKey("CAFE\u{301}").unicodeScalars) == Array(nfc.unicodeScalars))
}

// MARK: Swaps and chains (#8)

@Test func swapRenamesResolveWithoutSuffix() throws {
    let d = try tempDir(); defer { try? FileManager.default.removeItem(at: d) }
    let two = d.appendingPathComponent("Two.mp3"), one = d.appendingPathComponent("One.mp3")
    try write("was Two", to: two); try write("was One", to: one)
    let tracks = [
        LoadedTrack(url: two, tags: TrackTags(fields: ["TITLE": ["One"]])),
        LoadedTrack(url: one, tags: TrackTags(fields: ["TITLE": ["Two"]])),
    ]
    let plan = RenamePlanner.plan(tracks, pattern: RenamePattern("%title%"))
    #expect(plan.map(\.destinationName) == ["One.mp3", "Two.mp3"])

    let store = BackupStore(root: d.appendingPathComponent("backups"))
    let result = RenameExecutor.execute(plan, backup: store)
    #expect(result.failures.isEmpty)
    #expect(result.moved.count == 2)
    #expect(try read(one) == "was Two")
    #expect(try read(two) == "was One")
    let names = try FileManager.default.contentsOfDirectory(atPath: d.path).sorted()
    #expect(names == ["One.mp3", "Two.mp3", "backups"])
    let backups = FileManager.default.enumerator(at: store.root, includingPropertiesForKeys: nil)?
        .allObjects.compactMap { $0 as? URL }
        // ".bak" or ".bak.1": a backup that moves with its file (#45) takes a suffix when the
        // other file's backup still holds the same stamp under that name.
        .filter {
            $0.lastPathComponent.range(of: #"\.bak(\.\d+)?$"#, options: .regularExpression) != nil
        }
        ?? []
    #expect(backups.count == 2)
}

@Test func chainRenameResolvesWithoutSuffix() throws {
    let d = try tempDir(); defer { try? FileManager.default.removeItem(at: d) }
    let a = d.appendingPathComponent("A.mp3"), b = d.appendingPathComponent("B.mp3")
    try write("a", to: a); try write("b", to: b)
    // A takes B's name; B moves to a new name.
    let tracks = [
        LoadedTrack(url: a, tags: TrackTags(fields: ["TITLE": ["B"]])),
        LoadedTrack(url: b, tags: TrackTags(fields: ["TITLE": ["C"]])),
    ]
    let plan = RenamePlanner.plan(tracks, pattern: RenamePattern("%title%"))
    #expect(plan.map(\.destinationName) == ["B.mp3", "C.mp3"])
    let result = RenameExecutor.execute(plan, backup: nil)
    #expect(result.failures.isEmpty)
    #expect(try read(b) == "a")
    #expect(try read(d.appendingPathComponent("C.mp3")) == "b")
    #expect(try FileManager.default.contentsOfDirectory(atPath: d.path).sorted() == ["B.mp3", "C.mp3"])
}

@Test func memberThatKeepsItsNameIsStillACollision() throws {
    let d = try tempDir(); defer { try? FileManager.default.removeItem(at: d) }
    let a = d.appendingPathComponent("A.mp3"), b = d.appendingPathComponent("B.mp3")
    try write("a", to: a); try write("b", to: b)
    // B keeps its name, so A can't take it.
    let tracks = [
        LoadedTrack(url: a, tags: TrackTags(fields: ["TITLE": ["B"]])),
        LoadedTrack(url: b, tags: TrackTags(fields: ["TITLE": ["B"]])),
    ]
    let plan = RenamePlanner.plan(tracks, pattern: RenamePattern("%title%"))
    #expect(plan.map(\.destinationName) == ["B (1).mp3", "B.mp3"])
    #expect(!plan[1].changes)
}

@Test func swapPhaseTwoFailureNamesTheTemporaryPath() throws {
    let d = try tempDir(); defer { try? FileManager.default.removeItem(at: d) }
    let a = d.appendingPathComponent("a.mp3"), b = d.appendingPathComponent("b.mp3")
    try write("a", to: a); try write("b", to: b)
    try write("not a folder", to: d.appendingPathComponent("Locked"))
    // b must step aside for a, then can't reach its destination (Locked is a file),
    // and can't go back because a now holds its old name.
    let proposals = [
        RenameProposal(source: a, destination: b),
        RenameProposal(source: b, destination: d.appendingPathComponent("Locked/b2.mp3")),
    ]
    let result = RenameExecutor.execute(proposals, backup: nil)
    #expect(result.failures.map(\.source.lastPathComponent) == ["b.mp3"])
    let temps = try FileManager.default.contentsOfDirectory(atPath: d.path).filter { $0.contains("liner-rename-") }
    #expect(temps.count == 1)
    let temp = try #require(temps.first)
    #expect(!temp.hasPrefix("."))
    #expect(try read(d.appendingPathComponent(temp)) == "b")
    let message = try #require(result.failures.first?.error.localizedDescription)
    #expect(message.contains(d.appendingPathComponent(temp).path))
    // a.mp3 reached b.mp3; b.mp3 is reported at its temporary location so callers reload it there.
    #expect(result.moved[a.standardizedFileURL]?.lastPathComponent == "b.mp3")
    #expect(result.moved[b.standardizedFileURL]?.lastPathComponent == temp)
    #expect(result.moved.count == 2)
}

@Test func caseOnlyRenameLeavesNoTemporaryFile() throws {
    let d = try tempDir(); defer { try? FileManager.default.removeItem(at: d) }
    let a = d.appendingPathComponent("my song.mp3")
    try write("x", to: a)
    let plan = RenamePlanner.plan([LoadedTrack(url: a, tags: TrackTags(fields: ["TITLE": ["My Song"]]))],
                                  pattern: RenamePattern("%title%"))
    #expect(RenameExecutor.execute(plan, backup: nil).failures.isEmpty)
    #expect(try FileManager.default.contentsOfDirectory(atPath: d.path) == ["My Song.mp3"])
}

// MARK: Folder component clashes with an existing file (#10)

@Test func folderComponentClashingWithFileIsAPlanningError() throws {
    let d = try tempDir(); defer { try? FileManager.default.removeItem(at: d) }
    let a = d.appendingPathComponent("a.mp3"), clash = d.appendingPathComponent("Album")
    try write("A", to: a); try write("F", to: clash)
    let plan = RenamePlanner.plan(
        [LoadedTrack(url: a, tags: TrackTags(fields: ["ALBUM": ["Album"], "TITLE": ["T"]]))],
        pattern: RenamePattern("%album%/%title%")
    )
    #expect(!plan[0].changes)
    let problem = try #require(plan[0].problem)
    #expect(problem.contains("Album"))
    #expect(RenameExecutor.execute(plan, backup: nil).moved.isEmpty)
    #expect(try read(a) == "A")
    #expect(try read(clash) == "F")
}

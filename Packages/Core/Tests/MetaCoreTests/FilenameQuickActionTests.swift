import Foundation
import Testing
@testable import MetaCore

// QA-01 / QA-04 (#5): case change and find & replace on filenames go through the rename
// planner, changing the name only (never the extension or folder).

private func tempFolder(_ names: [String]) throws -> (URL, [LoadedTrack]) {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("liner-qa-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let tracks = try names.map { name -> LoadedTrack in
        let url = dir.appendingPathComponent(name)
        try Data().write(to: url)
        return LoadedTrack(url: url, tags: TrackTags())
    }
    return (dir, tracks)
}

@Test func stemTransformKeepsExtensionAndFolder() throws {
    let (dir, tracks) = try tempFolder(["01 the first day.mp3", "02 the second day.FLAC"])
    defer { try? FileManager.default.removeItem(at: dir) }
    let plan = RenamePlanner.plan(tracks) { TextTransform.changeCase($0, to: .title) }
    #expect(plan.map(\.destinationName) == ["01 The First Day.mp3", "02 The Second Day.FLAC"])
    #expect(plan.allSatisfy { $0.problem == nil && $0.changes })
}

@Test func stemTransformCannotMakeFolders() throws {
    let (dir, tracks) = try tempFolder(["a - b.mp3"])
    defer { try? FileManager.default.removeItem(at: dir) }
    let replacer = TextTransform.Replacer(
        find: " - ", replace: "/", regex: false, caseInsensitive: false,
        groupReferences: false
    )
    let plan = RenamePlanner.plan(tracks) { replacer.apply($0) }
    #expect(plan.first?.destinationName == "a_b.mp3")
}

@Test func caseOnlyRenameIsAChange() throws {
    // APFS treats "song.mp3" and "Song.mp3" as one name; the planner must still rename.
    let (dir, tracks) = try tempFolder(["song.mp3"])
    defer { try? FileManager.default.removeItem(at: dir) }
    let plan = RenamePlanner.plan(tracks) { $0.uppercased() }
    #expect(plan.first?.destinationName == "SONG.mp3")
    #expect(plan.first?.changes == true)
}

@Test func stemTransformClashGetsANumber() throws {
    let (dir, tracks) = try tempFolder(["Intro.mp3", "intro (copy).mp3"])
    defer { try? FileManager.default.removeItem(at: dir) }
    // Both become "Intro": the second gets a number instead of overwriting the first.
    let replacer = TextTransform.Replacer(
        find: " (copy)", replace: "", regex: false, caseInsensitive: false,
        groupReferences: false
    )
    let plan = RenamePlanner.plan([tracks[1]] + [tracks[0]]) {
        TextTransform.changeCase(replacer.apply($0), to: .title)
    }
    #expect(Set(plan.map(\.destinationName)) == ["Intro.mp3", "Intro (1).mp3"])
}

@Test func emptyStemKeepsTheName() throws {
    let (dir, tracks) = try tempFolder(["abc.mp3"])
    defer { try? FileManager.default.removeItem(at: dir) }
    let plan = RenamePlanner.plan(tracks) { _ in "" }
    #expect(plan.first?.changes == false)
}

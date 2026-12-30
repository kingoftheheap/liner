import Foundation
import Testing
@testable import MetaCore

// M6: an ActionGroup is an ordered list of Actions run against a file. The runner applies
// them in sequence (each sees the previous action's result) and returns the net field
// edits, reusing the M5 transform primitives.

private func url(_ name: String) -> URL {
    URL(fileURLWithPath: "/music/\(name)")
}

@Test func runnerAppliesSetValueAndRemove() {
    let group = ActionGroup(name: "g", actions: [
        .setValue(key: "GENRE", value: "Rock"),
        .removeField(key: "COMMENT"),
    ])
    let tags = TrackTags(fields: ["COMMENT": ["old"]])
    let edits = ActionGroupRunner.result(for: group, on: tags, url: url("x.mp3")).edits
    #expect(edits.contains { $0.key == "GENRE" && $0.values == ["Rock"] })
    #expect(edits.contains { $0.key == "COMMENT" && $0.values == [] })
}

@Test func runnerComposesActionsInOrder() {
    // Import track/title from the filename, THEN title-case the imported title.
    let group = ActionGroup(name: "clean", actions: [
        .importFromMask(pattern: "%track% - %title%"),
        .changeCase(key: "TITLE", letterCase: .title),
    ])
    let edits = ActionGroupRunner.result(
        for: group,
        on: TrackTags(),
        url: url("01 - hello world.mp3")
    ).edits
    #expect(edits.first { $0.key == "TITLE" }?.values == ["Hello World"])
    #expect(edits.first { $0.key == "TRACKNUMBER" }?.values == ["01"])
}

@Test func runnerFindReplaceOverMultiValueAndCopyMove() {
    let group = ActionGroup(name: "g", actions: [
        .findReplace(
            key: "GENRE", find: "_", replace: " ", regex: false,
            caseInsensitive: false, groupReferences: false
        ),
        .copyField(from: "ARTIST", to: "ALBUMARTIST", move: true),
    ])
    let tags = TrackTags(fields: ["GENRE": ["hip_hop", "trip_hop"], "ARTIST": ["Adele"]])
    let edits = ActionGroupRunner.result(for: group, on: tags, url: url("x.mp3")).edits
    #expect(edits.first { $0.key == "GENRE" }?.values == ["hip hop", "trip hop"])
    #expect(edits.first { $0.key == "ALBUMARTIST" }?.values == ["Adele"])
    #expect(edits.first { $0.key == "ARTIST" }?.values == []) // moved
}

@Test func runnerMergesAndSplitsFields() {
    let merge = ActionGroup(name: "m", actions: [
        .mergeFields(sources: ["ARTIST", "ALBUM"], into: "COMMENT", separator: " - "),
    ])
    let tags = TrackTags(fields: ["ARTIST": ["Adele"], "ALBUM": ["25"]])
    #expect(ActionGroupRunner.result(for: merge, on: tags, url: url("x.mp3")).edits
        .first { $0.key == "COMMENT" }?.values == ["Adele - 25"])

    let split = ActionGroup(name: "s", actions: [
        .splitField(key: "TITLE", separator: " - ", into: ["ARTIST", "TITLE"]),
    ])
    let t2 = TrackTags(fields: ["TITLE": ["Adele - Hello"]])
    let edits = ActionGroupRunner.result(for: split, on: t2, url: url("x.mp3")).edits
    #expect(edits.first { $0.key == "ARTIST" }?.values == ["Adele"])
    #expect(edits.first { $0.key == "TITLE" }?.values == ["Hello"])
}

@Test func runnerReportsCoverImportSeparatelyFromEdits() {
    let group = ActionGroup(name: "c", actions: [
        .setValue(key: "GENRE", value: "Jazz"),
        .importCover(filename: "cover.jpg"),
    ])
    let result = ActionGroupRunner.result(for: group, on: TrackTags(), url: url("x.mp3"))
    #expect(result.coverImportFilename == "cover.jpg")
    #expect(result.edits.first { $0.key == "GENRE" }?.values == ["Jazz"])
}

@Test func runnerEmitsOnlyChangedFields() {
    // An action that doesn't change anything produces no edit.
    let group = ActionGroup(name: "g", actions: [.setValue(key: "TITLE", value: "Same")])
    let tags = TrackTags(fields: ["TITLE": ["Same"]])
    #expect(ActionGroupRunner.result(for: group, on: tags, url: url("x.mp3")).edits.isEmpty)
}

// AG-04: groups persist between launches as JSON.
@Test func actionGroupStorePersistsAcrossInstances() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("ag-\(UUID().uuidString)")
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let file = dir.appendingPathComponent("ActionGroups.json")

    let store = ActionGroupStore(fileURL: file)
    #expect(store.load().isEmpty) // missing file → no groups

    let groups = [
        ActionGroup(name: "Clean", actions: [
            .importFromMask(pattern: "%track% - %title%"),
            .changeCase(key: "TITLE", letterCase: .title),
        ]),
        ActionGroup(name: "Fix", actions: [.removeField(key: "COMMENT")]),
    ]
    try store.save(groups)
    // A fresh instance reads the same groups back (ids preserved).
    #expect(ActionGroupStore(fileURL: file).load() == groups)
}

/// #0 (review): a corrupt file must be moved aside on load, not left in place where a
/// later save would clobber the user's (recoverable) data.
@Test func actionGroupStoreLoadPreservesCorruptFile() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("agc-\(UUID().uuidString)")
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let file = dir.appendingPathComponent("ActionGroups.json")
    try "not json".write(to: file, atomically: true, encoding: .utf8)

    let store = ActionGroupStore(fileURL: file)
    #expect(store.load().isEmpty)
    // The corrupt file is renamed aside (recoverable), not left to be overwritten.
    #expect(!fm.fileExists(atPath: file.path))
    let siblings = try fm.contentsOfDirectory(atPath: dir.path)
    #expect(siblings.contains { $0.hasPrefix("ActionGroups.json.corrupt") })

    // A save now writes a fresh file without destroying the salvaged one.
    try store.save([ActionGroup(name: "New")])
    #expect(store.load().map(\.name) == ["New"])
    #expect(try fm.contentsOfDirectory(atPath: dir.path)
        .contains { $0.hasPrefix("ActionGroups.json.corrupt") })
}

@Test func actionGroupCodableRoundTrips() throws {
    let group = ActionGroup(name: "My Group", actions: [
        .setValue(key: "GENRE", value: "Jazz"),
        .changeCase(key: "TITLE", letterCase: .sentence),
        .findReplace(
            key: "ARTIST", find: "&", replace: "and", regex: false,
            caseInsensitive: true, groupReferences: false, wholeField: true
        ),
        .copyField(from: "ARTIST", to: "ALBUMARTIST", move: false),
        .importFromMask(pattern: "%track% %title%"),
        .removeField(key: "COMMENT"),
        .mergeFields(sources: ["ARTIST", "ALBUM"], into: "COMMENT", separator: " / "),
        .splitField(key: "TITLE", separator: " - ", into: ["ARTIST", "TITLE"]),
        .importCover(filename: "folder.jpg"),
    ])
    let data = try JSONEncoder().encode(group)
    let decoded = try JSONDecoder().decode(ActionGroup.self, from: data)
    #expect(decoded == group)
}

@Test func findReplaceDecodesSavedEditsWrittenBeforeWholeField() throws {
    let json = #"[{"id":"7C3A1B9E-0000-4000-8000-000000000001","name":"Old","actions":[{"id":"7C3A1B9E-0000-4000-8000-000000000002","action":{"findReplace":{"key":"TITLE","find":"a","replace":"b","regex":false,"caseInsensitive":true,"groupReferences":false}}}]}]"#
    let groups = try JSONDecoder().decode([ActionGroup].self, from: Data(json.utf8))
    guard case let .findReplace(key, find, replace, regex, ci, gr, whole) = groups[0].actions[0]
        .action
    else { Issue.record("not findReplace"); return }
    #expect([key, find, replace] == ["TITLE", "a", "b"])
    #expect(!regex && ci && !gr)
    #expect(whole == nil)
}

@Test func runnerWholeFieldChecksEachValueOfAMultiValueField() {
    let group = ActionGroup(name: "g", actions: [
        .findReplace(key: "ARTIST", find: "aaaaaa", replace: "X", regex: false,
                     caseInsensitive: false, groupReferences: false, wholeField: true),
    ])
    let tags = TrackTags(fields: ["ARTIST": ["aaaaaa", "aaaaaaaa"]])
    #expect(ActionGroupRunner.result(for: group, on: tags, url: url("x.mp3")).edits
        .first { $0.key == "ARTIST" }?.values == ["X", "aaaaaaaa"])
}

// #27: a group prepared once (import-from-filename regex compiled once) gives every file
// the same result as running the group on that file alone.
@Test func preparedGroupMatchesPerFileRunAcrossFiles() {
    let group = ActionGroup(name: "import", actions: [
        .importFromMask(pattern: "%track% - %title%"),
        .changeCase(key: "TITLE", letterCase: .upper),
        .importFromMask(pattern: "%artist%/%album%/%dummy%"),
    ])
    let prepared = ActionGroupRunner.prepare(group)
    let files = ["Band/Record/01 - first song.mp3", "Other/Disc/12 - last one.mp3", "nomatch.mp3"]
    for file in files {
        let fileURL = url(file)
        let once = prepared.result(on: TrackTags(), url: fileURL).edits
        let alone = ActionGroupRunner.result(for: group, on: TrackTags(), url: fileURL).edits
        #expect(once.map(\.key) == alone.map(\.key))
        #expect(once.map(\.values) == alone.map(\.values))
    }
    let second = prepared.result(on: TrackTags(), url: url(files[1])).edits
    #expect(second.contains { $0.key == "TITLE" && $0.values == ["LAST ONE"] })
    #expect(second.contains { $0.key == "TRACKNUMBER" && $0.values == ["12"] })
    #expect(second.contains { $0.key == "ALBUM" && $0.values == ["Disc"] })
}

/// AG-05 (#28): a shared file is the store's JSON; importing reads a list or a single saved
/// edit and gives every group and action a fresh id, so it never replaces an existing one.
@Test func importGroupsAssignsFreshIdsAndAcceptsOneOrMany() throws {
    let group = ActionGroup(name: "Clean", actions: [.setValue(key: "GENRE", value: "Rock")])
    let many = try ActionGroupStore.importGroups(from: ActionGroupStore.exportData([group]))
    #expect(many.map(\.name) == ["Clean"])
    #expect(many[0].id != group.id)
    #expect(many[0].actions.map(\.id) != group.actions.map(\.id))
    #expect(many[0].actions.map(\.action) == group.actions.map(\.action))

    let single = try ActionGroupStore.importGroups(from: JSONEncoder().encode(group))
    #expect(single.map(\.name) == ["Clean"])

    #expect(throws: (any Error).self) {
        try ActionGroupStore.importGroups(from: Data("not json".utf8))
    }
    #expect(throws: (any Error).self) {
        try ActionGroupStore.importGroups(from: Data("[]".utf8))
    }
}

/// #96: a prepared group builds each regex Find & Replace once, so a pattern that runs out
/// of time on the first file gives up at once on the rest (one deadline per run, as Quick
/// Actions has), and the run reports that it was stopped.
@Test func preparedFindReplaceTimesOutOncePerRun() {
    let group = ActionGroup(name: "slow", actions: [
        .findReplace(key: "TITLE", find: "(a+)+$", replace: "x", regex: true,
                     caseInsensitive: false, groupReferences: false),
    ])
    let tags = TrackTags(fields: ["TITLE": [String(repeating: "a", count: 30) + "b"]])
    let prepared = ActionGroupRunner.prepare(group)
    #expect(!prepared.timedOut)
    let elapsed = ContinuousClock().measure {
        for index in 0 ..< 20 {
            #expect(prepared.result(on: tags, url: url("\(index).mp3")).edits.isEmpty)
        }
    }
    #expect(prepared.timedOut)
    #expect(elapsed < .seconds(2)) // about 20 × 250 ms when each file had its own deadline
}

import AppKit
import Foundation
import MetaCore
import TagKit
import Testing
import UniformTypeIdentifiers
@testable import Liner
@testable import TagSources

private extension LibraryModel {
    /// Whether the listed file at `url` has unsaved edits.
    func isDirty(_ url: URL) -> Bool {
        tracks.first { $0.url == url }?.isDirty ?? false
    }
}

/// End-to-end tests that drive the real `LibraryModel` (load → act → save) on temp
/// copies of the committed fixtures and assert what actually lands on disk. These
/// cover the view-model wiring the pure-logic unit tests can't.
@MainActor
private enum Harness {
    static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // AppTests
        .appendingPathComponent("../Fixtures")
        .standardizedFileURL

    /// 1x1 PNG, enough to verify cover-art byte round-trips.
    static let png = Data([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
        0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53, 0xDE, 0x00, 0x00, 0x00,
        0x0C, 0x49, 0x44, 0x41, 0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
        0x00, 0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D, 0xB0, 0x00, 0x00,
        0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
    ])

    static func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("liner-it-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func copy(_ fixture: String, to dir: URL, named: String) throws -> URL {
        let dst = dir.appendingPathComponent(named)
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent(fixture), to: dst)
        return dst
    }

    /// A model whose backups go to a temp dir (never the real Application Support), with
    /// `defaults`, or default settings, rather than the user's (backups on, default folder:
    /// #85). Settings are set first because setting them reloads the backup folder; set
    /// `sourceDefaults` afterwards and backups go to the real folder again.
    static func model(backupIn dir: URL, defaults: UserDefaults? = nil) -> LibraryModel {
        let model = LibraryModel()
        model.sourceDefaults = defaults ?? cleanDefaults()
        model.backupStore = BackupStore(root: dir.appendingPathComponent("backups"))
        return model
    }

    /// An empty settings domain shared by tests that need default settings.
    static func cleanDefaults() -> UserDefaults {
        let suite = "liner.tests.harness"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    /// A minimal, well-formed custom source definition (SRC-03) for wiring tests: keyless
    /// unless `auth` is given, `{query}`/`{id}` placeholders present, and a release
    /// `resultsPath` since `track.title` is mapped.
    static func customDefinition(id: String = "custom-test", auth: AuthSpec? = nil) throws
        -> SourceDefinition
    {
        let search = try RequestSpec(
            urlTemplate: "https://api.example.com/search?q={query}",
            headers: [:],
            resultsPath: ValuePath("results[]"),
            fields: [
                "id": FieldMapping(path: ValuePath("id"), transforms: []),
                "title": FieldMapping(path: ValuePath("title"), transforms: []),
            ]
        )
        let release = try RequestSpec(
            urlTemplate: "https://api.example.com/release/{id}",
            headers: [:],
            resultsPath: ValuePath("tracks[]"),
            fields: [
                "title": FieldMapping(path: ValuePath("album"), transforms: []),
                "artist": FieldMapping(path: ValuePath("artist"), transforms: []),
                "track.title": FieldMapping(path: ValuePath("title"), transforms: []),
            ]
        )
        return SourceDefinition(
            id: id, displayName: "Test Source", search: search, release: release,
            cover: nil, auth: auth, minRequestInterval: 0.2
        )
    }

    /// Canned release JSON for `customDefinition()`: a blank release-level artist (the
    /// invariant `applyReleaseMatch` must not let clear an existing tag) and two tracks.
    static let customReleaseJSON = Data("""
    {
      "album": "Custom Album",
      "artist": "",
      "tracks": [
        { "title": "Track One" },
        { "title": "Track Two" }
      ]
    }
    """.utf8)

    /// Valid PNG signature, garbage body: passes magic-byte sniffing but fails a real
    /// decode — the Ruling 13 regression case.
    static let undecodableCoverBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        + Data(repeating: 0xFF, count: 64)

    /// Fake `HTTPClient` that always returns one canned JSON body, so a `CustomTagSource`
    /// can be driven end-to-end without any network access.
    struct StubHTTPClient: HTTPClient {
        let json: Data
        func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let response = HTTPURLResponse(
                url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil
            )!
            return (json, response)
        }
    }
}

@MainActor
@Test func numberingWritesSequentialTrackNumbersToDisk() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let intro = try Harness.copy("sample.mp3", to: dir, named: "00 Introduction.mp3")
    let ch1 = try Harness.copy("sample.mp3", to: dir, named: "01 Chapter 1.mp3")
    let ch2 = try Harness.copy("sample.mp3", to: dir, named: "02 Chapter 2.mp3")

    let model = Harness.model(backupIn: dir)
    await model.loadFiles([intro, ch1, ch2])
    #expect(model.tracks.count == 3)

    let options = TrackNumberOptions(padding: 2)
    let proposals = model.previewTrackNumbers(options)
    #expect(proposals.map(\.detectedLabel) == ["Introduction", "Chapter 1", "Chapter 2"])

    model.applyTrackNumbers(proposals, options: options)
    await model.saveChanges()

    // The intro takes track 1; Chapter 1 shifts to track 2 (the user's concern).
    #expect(TagStore.read(url: intro)?.tags.first(TagKey.track) == "01")
    #expect(TagStore.read(url: ch1)?.tags.first(TagKey.track) == "02")
    #expect(TagStore.read(url: ch2)?.tags.first(TagKey.track) == "03")
}

/// NUM-02/NUM-03 (#3, #9): one disc per folder, track numbers restarting on each disc, and a
/// typed track total, saved to disk.
@MainActor
@Test func numberingPerFolderWritesDiscsAndRestartsTracks() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let cd1 = dir.appendingPathComponent("CD1")
    let cd2 = dir.appendingPathComponent("CD2")
    try FileManager.default.createDirectory(at: cd1, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: cd2, withIntermediateDirectories: true)
    let a = try Harness.copy("sample.mp3", to: cd1, named: "a.mp3")
    let b = try Harness.copy("sample.flac", to: cd1, named: "b.flac")
    let c = try Harness.copy("sample.m4a", to: cd2, named: "c.m4a")

    let model = Harness.model(backupIn: dir)
    await model.loadFiles([a, b, c])
    let options = TrackNumberOptions(
        padding: 0, includeTotal: true, trackTotal: 10,
        discMode: .perFolder, includeDiscTotal: true
    )
    let proposals = model.previewTrackNumbers(options)
    #expect(model.trackNumberChangeCount(proposals, options: options) == 3)
    model.applyTrackNumbers(proposals, options: options)
    await model.saveChanges()

    func saved(_ url: URL) -> [String?] {
        let tags = TagStore.read(url: url)?.tags
        return [tags?.first(TagKey.disc), tags?.first(TagKey.track)]
    }
    #expect(saved(a) == ["1/2", "1/10"])
    #expect(saved(b) == ["1/2", "2/10"])
    #expect(saved(c) == ["2/2", "1/10"])
    #expect(model.trackNumberChangeCount(proposals, options: options) == 0)
}

@MainActor
@Test func editingTitleSavesToDisk() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.flac", to: dir, named: "song.flac")

    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]
    model.setField(TagKey.title, value: "Edited Title")
    #expect(model.hasUnsavedChanges)

    await model.saveChanges()
    #expect(!model.hasUnsavedChanges)
    #expect(TagStore.read(url: url)?.tags.first(TagKey.title) == "Edited Title")
}

@MainActor
@Test func pendingEditSavedByCommandS() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.flac", to: dir, named: "song.flac")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]
    model.notePendingFieldEdit("ARTIST", value: "Typed")
    #expect(model.canSave && !model.hasUnsavedChanges)

    await model.saveChanges()
    #expect(TagStore.read(url: url)?.tags.first("ARTIST") == "Typed")
    #expect(model.pendingFieldEdit == nil)
    #expect(!model.hasUnsavedChanges)

    let couldUndo = model.canUndo
    model.commitPendingFieldEdit() // a late blur must not re-dirty
    #expect(!model.hasUnsavedChanges)
    #expect(model.canUndo == couldUndo)
}

@MainActor
@Test func pendingEditKeepsTypingTargets() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = try Harness.copy("sample.flac", to: dir, named: "a.flac")
    let b = try Harness.copy("sample.flac", to: dir, named: "b.flac")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([a, b])
    model.selection = [a]
    model.notePendingFieldEdit(TagKey.title, value: "New")
    model.selection = [b]
    model.commitPendingFieldEdit()
    #expect(model.isDirty(a))
    #expect(!model.isDirty(b))
}

@MainActor
@Test func pendingEditDropsNoOps() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = try Harness.copy("sample.flac", to: dir, named: "a.flac")
    let b = try Harness.copy("sample.flac", to: dir, named: "b.flac")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([a, b])
    model.selection = [a, b]
    model.setField(TagKey.title, value: "One", targets: [a])
    model.setField(TagKey.title, value: "Two", targets: [b])
    model.notePendingFieldEdit(TagKey.title, value: "")
    #expect(model.pendingFieldEdit == nil)

    await model.saveChanges() // setup edits are saved, so nothing is dirty
    model.selection = [a]
    model.notePendingFieldEdit(TagKey.title, value: "One")
    #expect(model.pendingFieldEdit == nil)
    #expect(!model.canSave)
    model.notePendingFieldEdit(TagKey.title, value: "Other")
    #expect(model.pendingFieldEdit != nil)
    model.discardPendingFieldEdit(for: TagKey.artist)
    #expect(model.pendingFieldEdit != nil)
    model.discardPendingFieldEdit(for: TagKey.title)
    #expect(model.pendingFieldEdit == nil)
    model.commitPendingFieldEdit()
    #expect(!model.isDirty(a))
}

@MainActor
@Test func pendingEditOnMixedFieldAppliesToAll() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = try Harness.copy("sample.flac", to: dir, named: "a.flac")
    let b = try Harness.copy("sample.flac", to: dir, named: "b.flac")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([a, b])
    model.selection = [a, b]
    model.setField(TagKey.title, value: "One", targets: [a])
    model.setField(TagKey.title, value: "Two", targets: [b])
    model.notePendingFieldEdit(TagKey.title, value: "X")
    #expect(model.pendingFieldEdit != nil)
    model.commitPendingFieldEdit()
    #expect(model.isDirty(a) && model.isDirty(b))
    #expect(model.fieldState(TagKey.title) == .uniform("X"))
}

@MainActor
@Test func loadClearsPendingEdit() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.flac", to: dir, named: "song.flac")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]
    model.notePendingFieldEdit("ARTIST", value: "Typed")
    await model.loadFiles([url], selectingAll: true)
    #expect(model.pendingFieldEdit == nil)
}

@MainActor
@Test func settingCoverArtSavesToDisk() async throws {
    // Regression guard: save() must forward the staged cover change to disk.
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.m4a", to: dir, named: "track.m4a")

    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]
    #expect(TagStore.readCover(url: url) == nil)

    model.setCover(Harness.png)
    await model.saveChanges()
    #expect(TagStore.readCover(url: url)?.data == Harness.png)
}

/// EDIT-06 (#69): Remove Tags clears every field and the cover of the selected files
/// only; ⌘Z brings the fields back; after Save the file on disk has neither.
@MainActor
@Test func removeTagsClearsFieldsAndCoverOfSelection() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.m4a", to: dir, named: "a.m4a")
    let other = try Harness.copy("sample.m4a", to: dir, named: "b.m4a")

    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url, other])
    model.selectAllFiles()
    model.setField(TagKey.title, value: "Kept Title")
    model.setField("MOOD", value: "calm") // a custom field is removed too
    model.setCover(Harness.png)
    await model.saveChanges()
    #expect(TagStore.read(url: url)?.tags.fields.isEmpty == false)

    model.selection = [url]
    model.removeTags()
    #expect(model.tracks.first { $0.url == url }?.tags.fields.isEmpty == true)
    model.undo()
    #expect(model.tracks.first { $0.url == url }?.tags.first(TagKey.title) == "Kept Title")
    model.redo()
    await model.saveChanges()

    #expect(TagStore.read(url: url)?.tags.fields.isEmpty == true)
    #expect(TagStore.readCover(url: url) == nil)
    #expect(TagStore.read(url: other)?.tags.first(TagKey.title) == "Kept Title")
    #expect(TagStore.readCover(url: other)?.data == Harness.png)
}

/// #70: the filter matches file names and tag values, deselects what it hides, keeps
/// selected rows visible, and Select All Files picks only what it shows.
@MainActor
@Test func filterShowsMatchesAndDeselectsHiddenFiles() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let alpha = try Harness.copy("sample.m4a", to: dir, named: "alpha.m4a")
    let beta = try Harness.copy("sample.m4a", to: dir, named: "beta.m4a")
    let gamma = try Harness.copy("sample.m4a", to: dir, named: "gamma.m4a")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([alpha, beta, gamma], selectingAll: true)
    model.selection = [gamma]
    model.setField(TagKey.artist, value: "Zebra Band")

    model.filterText = "ALPHA" // file name, any case
    #expect(model.selection.isEmpty) // gamma doesn't match, so it is deselected
    #expect(model.visibleTracks.map(\.url) == [alpha])
    #expect(model.statusText.contains("1 shown"))

    model.filterText = "zebra" // tag value
    #expect(model.visibleTracks.map(\.url) == [gamma])
    model.selectAllFiles()
    #expect(model.selection == [gamma])
    // A selected row stays visible after an edit stops it matching.
    model.setField(TagKey.artist, value: "Other")
    #expect(model.visibleTracks.map(\.url) == [gamma])

    model.filterText = ""
    #expect(model.visibleTracks.count == 3)
    model.filterText = "nothing matches this"
    await model.loadFiles([alpha], selectingAll: true) // opening files clears the filter
    #expect(model.filterText.isEmpty)
}

/// #70: Paste Tags sets every copied field on the selection in one undo step and leaves
/// fields the copied file lacks alone.
@MainActor
@Test func copyAndPasteTagsBetweenFiles() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let source = try Harness.copy("sample.m4a", to: dir, named: "a.m4a")
    let target = try Harness.copy("sample.m4a", to: dir, named: "b.m4a")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([source, target])
    model.selection = [source, target]
    model.clearField(TagKey.comment)
    model.selection = [source]
    model.setField(TagKey.album, value: "Copied Album")
    model.selection = [target]
    model.setField(TagKey.comment, value: "target only")
    model.selection = [source]
    model.setField("ENCODER", value: "Lavf62") // describes the source file only

    model.selection = [source]
    model.copyTags()
    model.selection = [target]
    model.pasteTags()
    let pasted = try #require(model.tracks.first { $0.url == target }?.tags)
    #expect(pasted.first(TagKey.album) == "Copied Album")
    #expect(pasted.first(TagKey.comment) == "target only")
    #expect(pasted.first("ENCODER") == nil)

    model.undo()
    #expect(model.tracks.first { $0.url == target }?.tags.first(TagKey.album) != "Copied Album")
}

/// #70: Edit ▸ Clear Field clears the focused Tag Panel field across the selection and
/// drops text typed into it.
@MainActor
@Test func clearFocusedFieldClearsAcrossSelection() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.m4a", to: dir, named: "a.m4a")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url], selectingAll: true)
    model.setField(TagKey.title, value: "Some Title")

    model.focusedTagKey = TagKey.title
    model.notePendingFieldEdit(TagKey.title, value: "typed")
    model.clearFocusedField()
    #expect(model.pendingFieldEdit == nil)
    #expect(model.fieldState(TagKey.title).uniformValue == nil)
}

/// #69: Edit ▸ Paste Cover stages the clipboard's image; with no image it changes nothing.
@MainActor
@Test func pasteCoverUsesClipboardImageOnly() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.m4a", to: dir, named: "track.m4a")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]

    let board = NSPasteboard(name: .init("liner-test-\(UUID().uuidString)"))
    defer { board.releaseGlobally() }
    board.clearContents()
    board.setString("not an image", forType: .string)
    #expect(model.pasteCover(from: board) == false)
    #expect(!model.isDirty(url))

    // Harness.png has a bad IDAT checksum that NSImage rejects, so build a valid one.
    let rep = try #require(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    ))
    board.clearContents()
    try board.setData(#require(rep.representation(using: .png, properties: [:])), forType: .png)
    #expect(model.pasteCover(from: board))
    await model.saveChanges()
    #expect(TagStore.readCover(url: url) != nil)
}

@MainActor
@Test func quickActionFindReplacePersists() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "x.mp3")

    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]
    model.setField(TagKey.title, value: "Track_01")
    await model.saveChanges()

    let edits = QuickActionPlanner.findReplace(
        key: TagKey.title, find: "_", replace: " ", regex: false,
        caseInsensitive: false, groupReferences: false, tags: model.tracks[0].tags
    )
    model.applyFieldEdits(edits.map { (url: url, key: $0.key, values: $0.values) })
    await model.saveChanges()

    #expect(TagStore.read(url: url)?.tags.first(TagKey.title) == "Track 01")
}

/// #13/#10 (review): reducing a field to "" via find & replace must clear the tag
/// (remove the frame), not write a present-but-empty frame.
@MainActor
@Test func quickActionFindReplaceToEmptyClearsField() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.flac", to: dir, named: "x.flac")

    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]
    model.setField(TagKey.comment, value: "Draft")
    await model.saveChanges()

    let edits = QuickActionPlanner.findReplace(
        key: TagKey.comment, find: "Draft", replace: "", regex: false,
        caseInsensitive: false, groupReferences: false, tags: model.tracks[0].tags
    )
    model.applyFieldEdits(edits.map { (url: url, key: $0.key, values: $0.values) })
    await model.saveChanges()

    #expect(TagStore.read(url: url)?.tags.first(TagKey.comment) == nil)
}

/// #96: a saved edit whose regex Find & Replace runs out of time says so, instead of
/// leaving values unchanged with no message.
@MainActor
@Test func savedEditSaysWhenAPatternWasStopped() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "a.mp3")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url], selectingAll: true)
    model.setField(TagKey.title, value: String(repeating: "a", count: 30) + "b")

    await model.runActionGroup(ActionGroup(name: "Slow", actions: [
        .findReplace(key: TagKey.title, find: "(a+)+$", replace: "x", regex: true,
                     caseInsensitive: false, groupReferences: false),
    ]))
    #expect(model.alert?.title == "Pattern Stopped")
    #expect(model.alert?.message ==
        "A Find & Replace pattern in “Slow” took too long and was stopped, so some values weren't changed. Try a simpler pattern.")
}

/// M6 (AG-03/04): running a group applies its composed edits, and groups persist.
@MainActor
@Test func actionGroupRunsAndPersists() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "01 - hello world.mp3")

    let model = Harness.model(backupIn: dir)
    model.actionGroupStore = ActionGroupStore(fileURL: dir.appendingPathComponent("groups.json"))
    await model.loadFiles([url])
    model.selection = [url]

    let group = ActionGroup(name: "Clean", actions: [
        .importFromMask(pattern: "%track% - %title%"),
        .changeCase(key: "TITLE", letterCase: .title),
    ])
    model.upsertActionGroup(group)
    await model.runActionGroup(group)
    await model.saveChanges()

    #expect(TagStore.read(url: url)?.tags.first(TagKey.title) == "Hello World")
    #expect(TagStore.read(url: url)?.tags.first(TagKey.track) == "01")

    // A fresh model loads the persisted group.
    let reopened = Harness.model(backupIn: dir)
    reopened.actionGroupStore = model.actionGroupStore
    reopened.loadActionGroups()
    #expect(reopened.actionGroups.map(\.name) == ["Clean"])
}

/// M6 (AG-02): an importCover action stages the image found next to each file.
@MainActor
@Test func actionGroupImportsCoverArt() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "song.mp3")
    try Harness.png.write(to: dir.appendingPathComponent("cover.png"))

    let model = Harness.model(backupIn: dir)
    model.actionGroupStore = ActionGroupStore(fileURL: dir.appendingPathComponent("g.json"))
    await model.loadFiles([url])
    model.selection = [url]
    #expect(TagStore.readCover(url: url) == nil)

    await model.runActionGroup(
        ActionGroup(name: "cover", actions: [.importCover(filename: "cover.png")])
    )
    await model.saveChanges()
    #expect(TagStore.readCover(url: url)?.data == Harness.png)
}

/// M6 (review #1/#3): a non-image cover file is rejected (not staged) and reported.
@MainActor
@Test func actionGroupRejectsNonImageCover() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "song.mp3")
    try "not an image".write(
        to: dir.appendingPathComponent("cover.png"), atomically: true, encoding: .utf8
    )

    let model = Harness.model(backupIn: dir)
    model.actionGroupStore = ActionGroupStore(fileURL: dir.appendingPathComponent("g.json"))
    await model.loadFiles([url])
    model.selection = [url]

    await model.runActionGroup(
        ActionGroup(name: "c", actions: [.importCover(filename: "cover.png")])
    )
    await model.saveChanges()
    #expect(TagStore.readCover(url: url) == nil) // garbage bytes not written as a cover
    #expect(model.alert?.title == "Couldn't Import Cover") // reported, not silently skipped
}

/// Scan bug 1: a file with a PNG signature but a body that doesn't decode is rejected
/// like any other non-image — Saved Edits gets the same full decode as every other
/// cover path, not a magic-byte check.
@MainActor
@Test func actionGroupRejectsCoverWithImageSignatureOnly() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "song.mp3")
    try (Harness.png.prefix(8) + Data("garbage body".utf8))
        .write(to: dir.appendingPathComponent("cover.png"))

    let model = Harness.model(backupIn: dir)
    model.actionGroupStore = ActionGroupStore(fileURL: dir.appendingPathComponent("g.json"))
    await model.loadFiles([url])
    model.selection = [url]

    await model.runActionGroup(
        ActionGroup(name: "c", actions: [.importCover(filename: "cover.png")])
    )
    #expect(model.editing.pendingCover(for: url) == nil)
    #expect(model.alert?.title == "Couldn't Import Cover")
}

/// #39: a cover file name that leaves the audio file's folder is refused and reported,
/// even when it names a real image.
@MainActor
@Test func actionGroupRefusesCoverOutsideTheFolder() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let album = dir.appendingPathComponent("Album")
    try FileManager.default.createDirectory(at: album, withIntermediateDirectories: true)
    let url = try Harness.copy("sample.mp3", to: album, named: "song.mp3")
    try Harness.png
        .write(to: dir.appendingPathComponent("private.png")) // a real image, one folder up

    let model = Harness.model(backupIn: dir)
    model.actionGroupStore = ActionGroupStore(fileURL: dir.appendingPathComponent("g.json"))
    await model.loadFiles([url])
    model.selection = [url]

    await model.runActionGroup(
        ActionGroup(name: "c", actions: [.importCover(filename: "../private.png")])
    )
    #expect(model.editing.pendingCover(for: url) == nil)
    #expect(model.alert?.title == "Couldn't Import Cover")
}

/// The Export button names the file by the cover's decoded type (ART-05).
@MainActor
@Test func coverExportNameFollowsTheImageType() throws {
    let rep = try #require(NSBitmapImageRep(data: Harness.png))
    let jpeg = try #require(rep.representation(using: .jpeg, properties: [:]))
    let gif = try #require(rep.representation(using: .gif, properties: [:]))
    #expect(LibraryModel.coverExport(Harness.png).fileName == "cover.png")
    #expect(LibraryModel.coverExport(jpeg).fileName == "cover.jpg")
    #expect(LibraryModel.coverExport(gif).fileName == "cover.gif")
    #expect(LibraryModel.coverExport(gif).type == .gif)
    #expect(LibraryModel.coverExport(Data("not an image".utf8)).fileName == "cover.jpg")
}

/// Scan bug 3: when a file can no longer be opened at save time (its contents
/// changed on disk), the save alert says it could not be opened, not saved.
@MainActor
@Test func saveReportsAFileThatCanNoLongerBeOpened() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.flac", to: dir, named: "song.flac")

    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.setField("TITLE", value: "Edited", targets: [url])
    try Data("not audio any more".utf8).write(to: url)

    await model.saveChanges()
    #expect(model.alert?.title == "Couldn't Save")
    #expect(model.alert?.message.contains("the file could not be opened") == true)
}

/// Scan bug 2: a cover that isn't PNG or JPEG keeps its real MIME type instead of
/// being labelled image/jpeg.
@MainActor
@Test func setCoverKeepsTheImagesOwnMimeType() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "song.mp3")
    let rep = try #require(NSBitmapImageRep(data: Harness.png))
    let gif = try #require(rep.representation(using: .gif, properties: [:]))

    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]
    model.setCover(gif)
    #expect(model.editing.pendingCover(for: url) == .set(data: gif, mimeType: "image/gif"))
}

// #17: sheet headers state the target scope, making the empty-selection (whole
// library) fallback explicit rather than a blind apply.
@MainActor
@Test func targetScopeLabelReflectsSelection() {
    let model = LibraryModel()
    #expect(model.targetScopeLabel(3) == "all 3 files") // empty selection → whole library
    #expect(model.targetScopeLabel(1) == "all 1 file")

    model.selection = [URL(fileURLWithPath: "/music/a.mp3")]
    #expect(model.targetScopeLabel(1) == "1 selected file")
    #expect(model.targetScopeLabel(2) == "2 selected files")
}

// #16: an imported arbitrary tag key must be registered so it shows in the Tag Panel.
@MainActor
@Test func importedArbitraryKeyBecomesVisible() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "x.mp3")

    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]

    model.applyFieldEdits([(url: url, key: "MOOD", values: ["Calm"])])
    #expect(model.customFieldKeys.contains("MOOD"))

    // A standard column key is not added as a custom field.
    model.applyFieldEdits([(url: url, key: TagKey.title, values: ["X"])])
    #expect(!model.customFieldKeys.contains(TagKey.title))
}

/// #16 (review): clearing/no-op edits must NOT add a custom field row. Only edits that
/// actually write a non-empty value register a key.
@MainActor
@Test func clearingArbitraryKeyDoesNotRegisterRow() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "x.mp3")

    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]

    // An empty (clearing) edit for a key the file doesn't have must add nothing.
    model.applyFieldEdits([(url: url, key: "MOOD", values: [""])])
    #expect(!model.customFieldKeys.contains("MOOD"))

    // A real write does register it.
    model.applyFieldEdits([(url: url, key: "MOOD", values: ["Calm"])])
    #expect(model.customFieldKeys.contains("MOOD"))
}

// #12: a failed write must surface an error and keep the file dirty (not silent).
@MainActor
@Test func saveSurfacesWriteFailures() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "gone.mp3")

    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]
    model.setField(TagKey.title, value: "New")

    // Force the write to fail: remove the source file after loading.
    try FileManager.default.removeItem(at: url)
    await model.saveChanges()

    #expect(model.alert?.title == "Couldn't Save")
    #expect(model.isDirty(url)) // stays dirty so a later save retries
}

// #14: a bulk quick action across several files must undo in a single step.
@MainActor
@Test func bulkQuickActionUndoesInOneStep() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = try Harness.copy("sample.mp3", to: dir, named: "a.mp3")
    let b = try Harness.copy("sample.mp3", to: dir, named: "b.mp3")

    let model = Harness.model(backupIn: dir)
    await model.loadFiles([a, b])
    model.selection = [a, b]
    model.setField(TagKey.genre, value: "rock") // shared baseline on both

    // One logical action changing both files.
    model.applyFieldEdits([
        (url: a, key: TagKey.genre, values: ["Rock"]),
        (url: b, key: TagKey.genre, values: ["Rock"]),
    ])
    #expect(model.tracks.allSatisfy { $0.tags.first(TagKey.genre) == "Rock" })

    // A single undo reverts BOTH files (not just the last).
    model.undo()
    #expect(model.tracks.first { $0.url == a }?.tags.first(TagKey.genre) == "rock")
    #expect(model.tracks.first { $0.url == b }?.tags.first(TagKey.genre) == "rock")
}

// #11: copying an empty source must not wipe the destination on disk.
@MainActor
@Test func quickActionCopyEmptySourceKeepsDestination() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "x.mp3")

    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]
    model.setField(TagKey.albumArtist, value: "Keep Me")
    model.clearField(TagKey.artist)
    await model.saveChanges()

    // Copy Artist (empty) → Album Artist: must emit no edit, leaving Album Artist intact.
    let edits = QuickActionPlanner.copyField(
        from: TagKey.artist, to: TagKey.albumArtist, move: false, tags: model.tracks[0].tags
    )
    model.applyFieldEdits(edits.map { (url: url, key: $0.key, values: $0.values) })
    await model.saveChanges()

    #expect(TagStore.read(url: url)?.tags.first(TagKey.albumArtist) == "Keep Me")
}

/// #5 (review): a rename that fails (here: symlinked source) must surface an error,
/// not silently skip the file.
@MainActor
@Test func renameSurfacesSymlinkFailure() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let real = try Harness.copy("sample.mp3", to: dir, named: "real.mp3")
    let link = dir.appendingPathComponent("link.mp3")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

    let model = Harness.model(backupIn: dir)
    await model.loadFiles([link])
    model.selection = [link]
    await model.performRename(pattern: "%title%")

    #expect(model.alert?.title == "Couldn't Rename")
    #expect(FileManager.default.fileExists(atPath: link.path)) // not renamed
}

/// SRC-04: applying a matched release writes both tag fields and cover art
/// through the editing model.
@MainActor
@Test func applyingReleaseMatchWritesTagsAndCover() async throws {
    let dir = try Harness.tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
    let a = try Harness.copy("sample.mp3", to: dir, named: "1.mp3")
    let b = try Harness.copy("sample.mp3", to: dir, named: "2.mp3")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([a, b]); model.selection = [a, b]

    let release = SourceRelease(id: "r", title: "25", artist: "Adele", date: "2015-11-20",
                                tracks: [
                                    SourceTrack(
                                        position: 1,
                                        title: "Hello",
                                        artist: nil,
                                        discNumber: 1
                                    ),
                                    SourceTrack(
                                        position: 2,
                                        title: "Water",
                                        artist: nil,
                                        discNumber: 1
                                    ),
                                ],
                                coverArtAvailable: true)
    let plan = ReleaseMatcher.plan(release: release, files: model.tracks)
    model.applyReleaseMatch(plan, release: release, fields: .init(), cover: Harness.png)
    await model.saveChanges()

    #expect(TagStore.read(url: a)?.tags.first(TagKey.album) == "25")
    #expect(TagStore.read(url: a)?.tags.first(TagKey.date) == "2015") // year only
    #expect(Set([a, b].compactMap { TagStore.read(url: $0)?.tags.first(TagKey.title) }) == [
        "Hello",
        "Water",
    ])
    #expect(TagStore.readCover(url: a)?.data == Harness.png)
}

/// #91: a music release writes each track's own artist into Artist (a compilation's
/// songs, "feat." credits) and the release artist into Album Artist; a track with no
/// artist of its own takes the release artist.
@MainActor
@Test func applyingReleaseMatchWritesEachTracksOwnArtist() async throws {
    let dir = try Harness.tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
    let a = try Harness.copy("sample.mp3", to: dir, named: "1.mp3")
    let b = try Harness.copy("sample.mp3", to: dir, named: "2.mp3")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([a, b]); model.selection = [a, b]

    let release = SourceRelease(
        id: "r", title: "Hits", artist: "Various Artists", date: nil,
        tracks: [
            SourceTrack(position: 1, title: "One", artist: "Singer feat. Guest", discNumber: 1),
            SourceTrack(position: 2, title: "Two", artist: nil, discNumber: 1),
        ],
        coverArtAvailable: false
    )
    let plan = ReleaseMatcher.plan(release: release, files: model.tracks)
    try #require(plan.pairs.count == 2)
    model.applyReleaseMatch(plan, release: release, fields: .init(), cover: nil)
    await model.saveChanges()

    for pair in plan.pairs {
        let tags = try #require(TagStore.read(url: pair.fileURL)?.tags)
        #expect(tags.first(TagKey.artist) == (pair.track.artist ?? "Various Artists"))
        #expect(tags.first(TagKey.albumArtist) == "Various Artists")
    }
}

/// Review (data-safety): a matched release with a blank artist (e.g. a partial
/// MusicBrainz result) must NOT clear the file's existing ARTIST tag — an empty
/// source value should leave that field untouched, even though the field toggle
/// is on. Other fields on the same track (e.g. TITLE) still update normally.
@MainActor
@Test func applyingReleaseMatchWithBlankArtistDoesNotClearExisting() async throws {
    let dir = try Harness.tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "1.mp3")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]
    model.setField(TagKey.artist, value: "Original")
    await model.saveChanges()

    let release = SourceRelease(
        id: "r", title: "25", artist: "", date: nil,
        tracks: [SourceTrack(position: 1, title: "Hello", artist: nil, discNumber: 1)],
        coverArtAvailable: false
    )
    let plan = ReleaseMatcher.plan(release: release, files: model.tracks)
    model.applyReleaseMatch(plan, release: release, fields: .init(), cover: nil)
    await model.saveChanges()

    #expect(TagStore.read(url: url)?.tags.first(TagKey.artist) == "Original")
    #expect(TagStore.read(url: url)?.tags.first(TagKey.title) == "Hello")
}

/// Renaming reloads from disk, which would discard unsaved edits, so it is refused.
@MainActor
@Test func renameRefusedWithUnsavedChanges() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "orig.mp3")

    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]
    model.setField(TagKey.title, value: "Hello")

    await model.performRename(pattern: "%title%")

    #expect(FileManager.default.fileExists(atPath: url.path))
    #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("Hello.mp3").path))
    #expect(model.hasUnsavedChanges)
    #expect(model.alert == AppAlert(
        title: "Save First",
        message: "Save your changes (⌘S) before renaming."
    ))
}

@MainActor
@Test func audiobookPresetRenamesOnDisk() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = try Harness.copy("sample.mp3", to: dir, named: "book-01.mp3")
    let b = try Harness.copy("sample.mp3", to: dir, named: "book-08.mp3")

    let model = Harness.model(backupIn: dir)
    await model.loadFiles([a, b])
    model.selection = [a]
    model.setField(TagKey.track, value: "1")
    model.setField(TagKey.title, value: "Opening Credits")
    model.selection = [b]
    model.setField(TagKey.track, value: "8")
    model.setField(TagKey.title, value: "1. The First Day")
    await model.saveChanges()
    model.selection = [a, b]

    await model.performRename(pattern: "%track%. %chaptertitle%")

    for name in ["01. Opening Credits.mp3", "08. Chapter 1 - The First Day.mp3"] {
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent(name).path))
    }
}

@MainActor
@Test func renameMovesFileOnDisk() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "orig.mp3")

    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]
    model.setField(TagKey.artist, value: "Adele")
    model.setField(TagKey.title, value: "Hello")
    await model.saveChanges()

    await model.performRename(pattern: "%artist% - %title%")

    let dest = dir.appendingPathComponent("Adele - Hello.mp3")
    #expect(FileManager.default.fileExists(atPath: dest.path))
    #expect(!FileManager.default.fileExists(atPath: url.path))
    #expect(model.tracks.first?.url.lastPathComponent == "Adele - Hello.mp3")
}

/// SRC-06: Discogs only appears in the available sources once a token is stored,
/// and disappears again once it's cleared.
@MainActor
@Test func discogsAppearsInSourcesOnlyWithToken() throws {
    let model = LibraryModel()
    model.credentialStore = InMemoryCredentialStore()
    #expect(model.availableSources.map(\.id) == ["musicbrainz", "audible"]) // no token → no Discogs
    try model.setDiscogsToken("TESTTOKEN")
    #expect(model.availableSources.map(\.id).contains("discogs"))
    #expect(model.discogsTokenIsSet)
    try model.clearDiscogsToken()
    #expect(!model.discogsTokenIsSet)
    #expect(model.availableSources.map(\.id) == ["musicbrainz", "audible"])
}

/// SRC-03: a valid custom definition appears in `availableSources`, after the built-ins.
@MainActor
@Test func validCustomDefinitionAppearsInAvailableSourcesAfterBuiltIns() throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let model = LibraryModel()
    model.credentialStore = InMemoryCredentialStore()
    model.definitionStore = SourceDefinitionStore(directory: dir)

    let definition = try Harness.customDefinition(id: "custom-valid")
    try model.saveDefinition(definition)

    #expect(model.customDefinitions.map(\.id) == ["custom-valid"])
    #expect(model.availableSources.map(\.id) == ["musicbrainz", "audible", "custom-valid"])
}

/// SRC-03: an invalid definition (here: a non-https search URL) is loaded and listed for
/// the editor, but withheld from `availableSources` — running it would be unsafe.
@MainActor
@Test func invalidCustomDefinitionIsWithheldFromAvailableSources() throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let model = LibraryModel()
    model.credentialStore = InMemoryCredentialStore()
    model.definitionStore = SourceDefinitionStore(directory: dir)

    var definition = try Harness.customDefinition(id: "custom-invalid")
    definition.search.urlTemplate = "http://api.example.com/search?q={query}"
    try model.saveDefinition(definition)

    #expect(model.customDefinitions.map(\.id) == ["custom-invalid"])
    #expect(!model.validationErrors(for: definition).isEmpty)
    #expect(model.availableSources.map(\.id) == ["musicbrainz", "audible"])
}

/// SRC-03/06: a definition with `auth.required == true` is withheld until its secret is
/// stored in the Keychain via `setCustomToken`/`clearCustomToken`, and disappears again
/// once cleared — mirroring `discogsAppearsInSourcesOnlyWithToken`.
@MainActor
@Test func customSourceRequiringSecretIsWithheldUntilTokenIsSet() throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let model = LibraryModel()
    model.credentialStore = InMemoryCredentialStore()
    model.definitionStore = SourceDefinitionStore(directory: dir)

    let auth = AuthSpec(
        placement: .header, name: "Authorization", format: "Bearer {secret}", required: true
    )
    let definition = try Harness.customDefinition(id: "custom-auth", auth: auth)
    try model.saveDefinition(definition)

    #expect(model.validationErrors(for: definition)
        .isEmpty) // well-formed; only the secret is missing
    #expect(model.availableSources.map(\.id) == ["musicbrainz", "audible"])

    try model.setCustomToken("shh", for: "custom-auth")
    #expect(model.availableSources.map(\.id) == ["musicbrainz", "audible", "custom-auth"])
    #expect(model.customToken(for: "custom-auth") == "shh")

    try model.clearCustomToken(for: "custom-auth")
    #expect(model.availableSources.map(\.id) == ["musicbrainz", "audible"])
    #expect(model.customToken(for: "custom-auth") == nil)
}

/// SRC-03/04: applying a release fetched through a fixture-backed `CustomTagSource` flows
/// through the same `applyReleaseMatch` path as MusicBrainz/Discogs — a bulk edit across
/// several files undoes in a single step (mirrors `bulkQuickActionUndoesInOneStep`).
@MainActor
@Test func applyingCustomSourceReleaseMatchUndoesInOneStep() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = try Harness.copy("sample.mp3", to: dir, named: "1.mp3")
    let b = try Harness.copy("sample.mp3", to: dir, named: "2.mp3")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([a, b])
    model.selection = [a, b]
    model.setField(TagKey.title, value: "Original Title") // shared baseline

    let definition = try Harness.customDefinition()
    let source = CustomTagSource(
        definition: definition,
        client: Harness.StubHTTPClient(json: Harness.customReleaseJSON),
        secret: { nil },
        rateLimiter: RateLimiter(interval: 0)
    )
    let release = try await source.release("42")
    let plan = ReleaseMatcher.plan(release: release, files: model.tracks)
    model.applyReleaseMatch(plan, release: release, fields: .init(), cover: nil)

    #expect(Set(model.tracks.map { $0.tags.first(TagKey.title) }) == ["Track One", "Track Two"])

    model.undo() // one logical action; must revert both files
    #expect(model.tracks.allSatisfy { $0.tags.first(TagKey.title) == "Original Title" })
}

/// SRC-03/04: a matched release's blank artist (a partial third-party response, here from a
/// `CustomTagSource`) must not clear the existing ARTIST tag on disk — same invariant already
/// covered for MusicBrainz/Discogs by `applyingReleaseMatchWithBlankArtistDoesNotClearExisting`.
@MainActor
@Test func applyingCustomSourceReleaseMatchWithBlankArtistDoesNotClearExisting() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "1.mp3")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]
    model.setField(TagKey.artist, value: "Original Artist")
    await model.saveChanges()

    let definition = try Harness.customDefinition()
    let source = CustomTagSource(
        definition: definition,
        client: Harness.StubHTTPClient(json: Harness.customReleaseJSON),
        secret: { nil },
        rateLimiter: RateLimiter(interval: 0)
    )
    let release = try await source.release("42")
    #expect(release.artist.isEmpty) // the blank release-level "artist" in the fixture JSON

    let plan = ReleaseMatcher.plan(release: release, files: model.tracks)
    model.applyReleaseMatch(plan, release: release, fields: .init(), cover: nil)
    await model.saveChanges()

    #expect(TagStore.read(url: url)?.tags.first(TagKey.artist) == "Original Artist")
    #expect(TagStore.read(url: url)?.tags.first(TagKey.title) == "Track One")
}

/// Ruling 13: `CustomTagSource` (and Discogs/MusicBrainz) can only verify cover bytes by
/// magic-byte signature sniffing — `TagSources` is Foundation-only. A crafted file with a
/// valid PNG signature but a garbage body passes that sniff, so the app layer (which has
/// AppKit) must perform a real image decode before the bytes reach `setCover` — the tag edits
/// still apply, but the cover must never land on disk.
@MainActor
@Test func applyingReleaseMatchRejectsUndecodableCoverBytes() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "1.mp3")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]

    let fakePNG = Harness.undecodableCoverBytes

    let release = SourceRelease(
        id: "r", title: "25", artist: "Adele", date: "2015-11-20",
        tracks: [SourceTrack(position: 1, title: "Hello", artist: nil, discNumber: 1)],
        coverArtAvailable: true
    )
    let plan = ReleaseMatcher.plan(release: release, files: model.tracks)
    model.applyReleaseMatch(plan, release: release, fields: .init(), cover: fakePNG)
    await model.saveChanges()

    #expect(TagStore.read(url: url)?.tags.first(TagKey.title) == "Hello") // tag edits still apply
    #expect(TagStore.readCover(url: url)?.data == nil) // undecodable cover never reaches disk
}

/// Ruling 13 (CACE follow-up): `setCover` is the single entry point behind the local cover
/// paths in `TagPanel` (drag/drop, file picker, paste), not just online sources — the same
/// decode gate must apply there too, so undecodable bytes are never staged, let alone saved.
@MainActor
@Test func setCoverRejectsUndecodableBytes() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.m4a", to: dir, named: "track.m4a")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]

    model.setCover(Harness.undecodableCoverBytes)
    #expect(model.displayedCover == nil) // never staged
    #expect(!model.hasUnsavedChanges)

    await model.saveChanges()
    #expect(TagStore.readCover(url: url) == nil) // never written
}

/// Ruling 13 (CACE follow-up): a genuine image is unaffected by the decode gate — this is
/// the same path exercised by `settingCoverArtSavesToDisk`, called out explicitly here so
/// the "accepted" side of the gate has its own named regression guard.
@MainActor
@Test func setCoverAcceptsGenuineImage() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.m4a", to: dir, named: "track.m4a")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]

    model.setCover(Harness.png)
    #expect(model.displayedCover == Harness.png)

    await model.saveChanges()
    #expect(TagStore.readCover(url: url)?.data == Harness.png)
}

// MARK: Audiobook apply (#33)

private func audiobookRelease(chapterTitles: [String], durationMs: Int) -> SourceRelease {
    SourceRelease(
        id: "b", title: "Sample Title", artist: "Author Name", date: "2026-03-01",
        tracks: chapterTitles.enumerated().map {
            SourceTrack(position: $0.offset + 1, title: $0.element, artist: nil,
                        discNumber: 1, durationMs: durationMs)
        },
        coverArtAvailable: false, narrators: ["Nina One", "Sam Two"],
        isAudiobook: true, durationTrim: nil
    )
}

@MainActor
private func audiobookSetup(
    _ names: [String]
) async throws -> (dir: URL, urls: [URL], model: LibraryModel, fixtureMs: Int) {
    let dir = try Harness.tempDir()
    let urls = try names.map { try Harness.copy("sample.mp3", to: dir, named: $0) }
    let model = Harness.model(backupIn: dir)
    await model.loadFiles(urls); model.selection = Set(urls)
    let ms = try #require(TagStore.read(url: urls[0])?.durationMs)
    return (dir, urls, model, ms)
}

@MainActor
@Test func audiobookApplyWritesBookAndChapterFields() async throws {
    let s = try await audiobookSetup(["book-01.mp3", "book-02.mp3"])
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let release = audiobookRelease(chapterTitles: ["One", "Two"], durationMs: s.fixtureMs)
    let plan = ReleaseMatcher.plan(release: release, files: s.model.tracks)
    #expect(plan.mode == .byDuration)
    s.model.applyReleaseMatch(plan, release: release, fields: .init(), cover: nil)
    await s.model.saveChanges()
    let t = try #require(TagStore.read(url: s.urls[0])?.tags)
    #expect(t.first(TagKey.title) == "One")
    #expect(t.first(TagKey.album) == "Sample Title")
    #expect(t.first(TagKey.artist) == "Author Name")
    #expect(t.first(TagKey.albumArtist) == "Author Name")
    #expect(t.first(TagKey.date) == "2026")
    #expect(t.first(TagKey.composer) == "Nina One, Sam Two")
    #expect(t.first(TagKey.track) == "1")
    #expect(t.first(TagKey.disc) == nil)
    #expect(TagStore.read(url: s.urls[1])?.tags.first(TagKey.track) == "2")
    #expect(TagStore.read(url: s.urls[1])?.tags.first(TagKey.title) == "Two")
}

@MainActor
@Test func applyingChapterGroupsWritesGroupTitlesAndTracks() async throws {
    let s = try await audiobookSetup(["part-1.mp3", "part-2.mp3", "part-3.mp3"])
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let titles = [
        "Opening Credits \u{2013} Chapter 1",
        "Chapter 2",
        "Chapter 3 \u{2013} End Credits",
    ]
    let release = SourceRelease(
        id: "b", title: "Book", artist: "Author", date: nil, tracks: [],
        coverArtAvailable: false, narrators: [], isAudiobook: true, durationTrim: nil
    )
    let pairs = zip(s.urls, titles).enumerated().map { i, p in
        MatchPair(
            fileURL: p.0,
            track: SourceTrack(
                position: i + 1,
                title: p.1,
                artist: nil,
                discNumber: 1,
                durationMs: 1000
            ),
            confidence: 1.0, fits: true
        )
    }
    let plan = MatchPlan(
        pairs: pairs, unmatchedFiles: [], unmatchedTracks: [],
        mode: .byChapterGroups, orderedFiles: s.urls
    )
    s.model.applyReleaseMatch(
        plan, release: release, fields: .init(), cover: nil,
        includedFiles: [s.urls[0], s.urls[2]]
    )
    await s.model.saveChanges()
    let one = try #require(TagStore.read(url: s.urls[0])?.tags)
    #expect(one.first(TagKey.title) == titles[0])
    #expect(one.first(TagKey.track) == "1")
    let two = try #require(TagStore.read(url: s.urls[1])?.tags)
    #expect(two.first(TagKey.title) == "Liner Sample")
    #expect(two.first(TagKey.album) == "Book")
    #expect(TagStore.read(url: s.urls[2])?.tags.first(TagKey.track) == "3")
}

@MainActor
@Test func audiobookChapterTitlesKeepUnicode() async throws {
    let s = try await audiobookSetup(["book-01.mp3"])
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let release = audiobookRelease(
        chapterTitles: ["2. Celia\u{2019}s Land"],
        durationMs: s.fixtureMs
    )
    let plan = ReleaseMatcher.plan(release: release, files: s.model.tracks)
    s.model.applyReleaseMatch(plan, release: release, fields: .init(), cover: nil)
    await s.model.saveChanges()
    #expect(TagStore.read(url: s.urls[0])?.tags.first(TagKey.title) == "2. Celia\u{2019}s Land")
}

@MainActor
@Test func excludedPairGetsNoTitleOrTrack() async throws {
    let s = try await audiobookSetup(["book-01.mp3", "book-02.mp3"])
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let release = audiobookRelease(chapterTitles: ["One", "Two"], durationMs: s.fixtureMs)
    let plan = ReleaseMatcher.plan(release: release, files: s.model.tracks)
    s.model.applyReleaseMatch(plan, release: release, fields: .init(), cover: nil,
                              includedFiles: [s.urls[0]])
    await s.model.saveChanges()
    let t = try #require(TagStore.read(url: s.urls[1])?.tags)
    #expect(t.first(TagKey.album) == "Sample Title")
    #expect(t.first(TagKey.title) == "Liner Sample") // fixture title untouched
    #expect(t.first(TagKey.track) == nil)
}

@MainActor
@Test func unpairedFileInDurationModeGetsBookFieldsButNoTitle() async throws {
    // Two files of the same length, one chapter: book-02 is left unpaired.
    let s = try await audiobookSetup(["book-01.mp3", "book-02.mp3"])
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let release = audiobookRelease(chapterTitles: ["One"], durationMs: s.fixtureMs)
    let plan = ReleaseMatcher.plan(release: release, files: s.model.tracks)
    #expect(plan.mode == .byDuration)
    #expect(plan.unmatchedFiles == [s.urls[1]])
    // The sheet builds includedFiles from pairs only.
    s.model.applyReleaseMatch(plan, release: release, fields: .init(), cover: nil,
                              includedFiles: Set(plan.pairs.map(\.fileURL)))
    await s.model.saveChanges()
    let t = try #require(TagStore.read(url: s.urls[1])?.tags)
    #expect(t.first(TagKey.album) == "Sample Title")
    #expect(t.first(TagKey.composer) == "Nina One, Sam Two")
    #expect(t.first(TagKey.title) == "Liner Sample") // fixture title untouched
    #expect(t.first(TagKey.track) == "2") // filename number
    #expect(TagStore.read(url: s.urls[0])?.tags.first(TagKey.title) == "One")
}

@MainActor
@Test func durationPlanCoverReachesUnpairedAndUntickedFiles() async throws {
    // Three same-length files, two chapters: one file is unpaired; one paired file is unticked.
    let s = try await audiobookSetup(["book-01.mp3", "book-02.mp3", "book-03.mp3"])
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let release = audiobookRelease(chapterTitles: ["One", "Two"], durationMs: s.fixtureMs)
    let plan = ReleaseMatcher.plan(release: release, files: s.model.tracks)
    #expect(plan.mode == .byDuration)
    #expect(plan.pairs.count == 2)
    let unpaired = try #require(plan.unmatchedFiles.first)
    let unticked = try #require(plan.pairs.first?.fileURL)
    let ticked = plan.pairs.map(\.fileURL).filter { $0 != unticked }
    s.model.applyReleaseMatch(plan, release: release, fields: .init(), cover: Harness.png,
                              includedFiles: Set(ticked))
    await s.model.saveChanges()
    #expect(TagStore.readCover(url: unpaired)?.data != nil)
    #expect(TagStore.readCover(url: unticked)?.data != nil)
}

@MainActor
@Test func filesMatchedByLengthGetTheirChaptersTitleAndNumber() async throws {
    // The names' own numbers are chance and contradict the chapters.
    let s = try await audiobookSetup(["qzx-90.mp3", "abc-40.mp3"])
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let release = SourceRelease(
        id: "b", title: "Sample Title", artist: "Author Name", date: nil,
        tracks: [("One", 60000), ("Two", 30000)].enumerated().map {
            SourceTrack(position: $0.offset + 1, title: $0.element.0, artist: nil, discNumber: 1,
                        durationMs: $0.element.1)
        },
        coverArtAvailable: false, isAudiobook: true
    )
    let plan = ReleaseMatcher.plan(release: release, files: zip(s.urls, [60000, 30000]).map {
        LoadedTrack(url: $0, tags: TrackTags(), durationMs: $1)
    })
    #expect(plan.mode == .byLength)
    #expect(!LibraryModel.canSplit(release, plan: plan)) // already one file per chapter
    s.model.applyReleaseMatch(plan, release: release, fields: .init(), cover: nil)
    await s.model.saveChanges()
    let tags = s.urls.map { TagStore.read(url: $0)?.tags }
    #expect(tags.map { $0?.first(TagKey.title) } == ["One", "Two"])
    #expect(tags.map { $0?.first(TagKey.track) } == ["1", "2"])
}

@MainActor
@Test func bookLevelOnlyLeavesTrackAloneWhenNothingGivesTheOrder() async throws {
    // Random names whose numbers are chance (#66).
    let s = try await audiobookSetup(["qzx-90.mp3", "abc-40.mp3"])
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let before = s.urls.map { TagStore.read(url: $0)?.tags.first(TagKey.track) }
    let release = audiobookRelease(chapterTitles: ["One", "Two"], durationMs: s.fixtureMs + 60000)
    let plan = ReleaseMatcher.plan(release: release, files: s.model.tracks)
    #expect(plan.mode == .bookLevelOnly(.chaptersDoNotFit))
    #expect(!s.model.fileOrderIsKnown(plan.orderedFiles))
    s.model.applyReleaseMatch(plan, release: release, fields: .init(), cover: nil)
    await s.model.saveChanges()
    let tags = s.urls.map { TagStore.read(url: $0)?.tags }
    #expect(tags.map { $0?.first(TagKey.album) } == ["Sample Title", "Sample Title"])
    #expect(tags.map { $0?.first(TagKey.track) } == before)
    await s.model.loadFiles(s.urls)
    #expect(!s.model.fileOrderIsKnown(ReleaseMatcher.plan(release: release, files: s.model.tracks)
            .orderedFiles))
}

@MainActor
@Test func bookLevelOnlyWritesTrackOrderButNoTitles() async throws {
    let s = try await audiobookSetup(["book-01.mp3", "book-02.mp3"])
    defer { try? FileManager.default.removeItem(at: s.dir) }
    // Chapters far longer than the files do not fit (fixture is under the 6 s floor).
    let release = audiobookRelease(chapterTitles: ["One", "Two"], durationMs: s.fixtureMs + 60000)
    let plan = ReleaseMatcher.plan(release: release, files: s.model.tracks)
    guard case .bookLevelOnly = plan.mode else {
        Issue.record("expected book-level plan, got \(plan.mode)"); return
    }
    s.model.applyReleaseMatch(plan, release: release, fields: .init(), cover: nil)
    await s.model.saveChanges()
    for (i, u) in s.urls.enumerated() {
        let t = try #require(TagStore.read(url: u)?.tags)
        #expect(t.first(TagKey.title) == "Liner Sample") // fixture title untouched
        #expect(t.first(TagKey.album) == "Sample Title")
        #expect(t.first(TagKey.track) == String(i + 1))
    }
}

@MainActor
@Test func trackNumberComesFromFilenameCount() async throws {
    let s = try await audiobookSetup(["book-05.mp3", "book-06.mp3"])
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let release = audiobookRelease(chapterTitles: ["One", "Two"], durationMs: s.fixtureMs)
    let plan = ReleaseMatcher.plan(release: release, files: s.model.tracks)
    s.model.applyReleaseMatch(plan, release: release, fields: .init(), cover: nil)
    await s.model.saveChanges()
    #expect(TagStore.read(url: s.urls[0])?.tags.first(TagKey.track) == "5")
    #expect(TagStore.read(url: s.urls[1])?.tags.first(TagKey.track) == "6")
}

@MainActor
@Test func audibleAlwaysInAvailableSources() throws {
    let dir = try Harness.tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
    let model = Harness.model(backupIn: dir)
    model.credentialStore = InMemoryCredentialStore()
    model.definitionStore = SourceDefinitionStore(directory: dir)
    let ids = model.availableSources.map(\.id)
    #expect(Array(ids.prefix(2)) == ["musicbrainz", "audible"])
}

@MainActor
@Test func bookLevelOnlyTrackFallsBackToPositionWhenTrackTagsGiveTheOrder() async throws {
    let s = try await audiobookSetup(["alpha.mp3", "beta.mp3"])
    defer { try? FileManager.default.removeItem(at: s.dir) }
    // No numbers in the names; Track tags with a gap, in the opposite order (#66).
    for (url, track) in zip(s.urls, ["9", "5"]) {
        try TagWriter.update(path: url.path, backup: nil) { file in
            file.setValues([track], forKey: TagKey.track)
        }
    }
    await s.model.loadFiles(s.urls)
    let release = audiobookRelease(chapterTitles: ["One", "Two"], durationMs: s.fixtureMs + 60000)
    let plan = ReleaseMatcher.plan(release: release, files: s.model.tracks)
    guard case .bookLevelOnly = plan.mode else {
        Issue.record("expected book-level plan, got \(plan.mode)"); return
    }
    #expect(plan.orderedFiles == s.urls.reversed())
    s.model.applyReleaseMatch(plan, release: release, fields: .init(), cover: nil)
    await s.model.saveChanges()
    let tags = s.urls.map { TagStore.read(url: $0)?.tags }
    #expect(tags.map { $0?.first(TagKey.track) } == ["2", "1"])
    #expect(tags.map { $0?.first(TagKey.title) } == ["Liner Sample", "Liner Sample"])
    #expect(tags.map { $0?.first(TagKey.album) } == ["Sample Title", "Sample Title"])
}

@MainActor
@Test func duplicateFilenameNumbersUsePathOrderAndChapterPositions() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    var urls: [URL] = []
    for name in [
        "Disc 1/Track 01.mp3",
        "Disc 1/Track 02.mp3",
        "Disc 2/Track 01.mp3",
        "Disc 2/Track 02.mp3",
    ] {
        let sub = dir.appendingPathComponent((name as NSString).deletingLastPathComponent)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try urls.append(Harness.copy("sample.mp3", to: dir, named: name))
    }
    let model = Harness.model(backupIn: dir)
    await model.loadFiles(urls.reversed()); model.selection = Set(urls)
    let ms = try #require(TagStore.read(url: urls[0])?.durationMs)
    let release = audiobookRelease(chapterTitles: ["A", "B", "C", "D"], durationMs: ms)
    let plan = ReleaseMatcher.plan(release: release, files: model.tracks)
    #expect(plan.mode == .byDuration)
    #expect(plan.orderedFiles == urls)
    model.applyReleaseMatch(plan, release: release, fields: .init(), cover: nil)
    await model.saveChanges()
    for (i, url) in urls.enumerated() {
        let t = try #require(TagStore.read(url: url)?.tags)
        #expect(t.first(TagKey.track) == String(i + 1))
        #expect(t.first(TagKey.title) == ["A", "B", "C", "D"][i])
    }
}

@MainActor @Test func renameHandlesCaseOnlyDifferingTitles() async throws {
    let dir = try Harness.tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
    let a = try Harness.copy("sample.mp3", to: dir, named: "a.mp3")
    let b = try Harness.copy("sample.mp3", to: dir, named: "b.mp3")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([a, b])
    model.setField(TagKey.title, value: "Intro", targets: [a])
    model.setField(TagKey.title, value: "intro", targets: [b])
    await model.saveChanges()
    await model.performRename(pattern: "%title%")
    #expect(model.alert == nil)
    let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        .filter { $0.hasSuffix(".mp3") }.sorted()
    #expect(names == ["Intro.mp3", "intro (1).mp3"])
}

@MainActor @Test func renameAppliesCaseOnlyChangeOnDisk() async throws {
    let dir = try Harness.tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
    let a = try Harness.copy("sample.mp3", to: dir, named: "my song.mp3")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([a])
    model.setField(TagKey.title, value: "My Song", targets: [a])
    await model.saveChanges()
    await model.performRename(pattern: "%title%")
    #expect(model.alert == nil)
    let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        .filter { $0.hasSuffix(".mp3") }
    #expect(names == ["My Song.mp3"])
}

@MainActor @Test func renameSwapsTwoFileNames() async throws {
    let dir = try Harness.tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
    let one = try Harness.copy("sample.mp3", to: dir, named: "One.mp3")
    let two = try Harness.copy("sample.mp3", to: dir, named: "Two.mp3")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([one, two])
    model.setField(TagKey.title, value: "Two", targets: [one])
    model.setField(TagKey.title, value: "One", targets: [two])
    await model.saveChanges()
    func backupCount() -> Int {
        FileManager.default.enumerator(
            at: dir.appendingPathComponent("backups"),
            includingPropertiesForKeys: nil
        )?
            .allObjects.compactMap { $0 as? URL }.filter { $0.lastPathComponent.contains(".bak") }
            .count ?? 0
    }
    // Same-second backups of one path get a numeric suffix (".bak.1"), so match ".bak" anywhere.
    let backupsAfterSave = backupCount()
    await model.performRename(pattern: "%title%")
    #expect(model.alert == nil)
    let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        .filter { $0.hasSuffix(".mp3") }.sorted()
    #expect(names == ["One.mp3", "Two.mp3"])
    #expect(TagStore.read(url: one)?.tags.first(TagKey.title) == "One")
    #expect(TagStore.read(url: two)?.tags.first(TagKey.title) == "Two")
    #expect(backupCount() == backupsAfterSave + 2)
}

@MainActor @Test func renameReportsFolderClashingWithFile() async throws {
    let dir = try Harness.tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
    let a = try Harness.copy("sample.mp3", to: dir, named: "a.mp3")
    let clash = dir.appendingPathComponent("Album")
    try "F".write(to: clash, atomically: true, encoding: .utf8)
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([a])
    model.setField(TagKey.album, value: "Album", targets: [a])
    await model.saveChanges()
    #expect(model.previewRename(pattern: "%album%/%title%").first?.problem != nil)
    await model.performRename(pattern: "%album%/%title%")
    #expect(model.alert?.message.contains("Album") == true)
    #expect(FileManager.default.fileExists(atPath: a.path))
    #expect(try String(contentsOf: clash, encoding: .utf8) == "F")
}

/// The Get Tags sheet opens on the source picked last time; a saved source that's no
/// longer offered (token cleared, custom source deleted) falls back to the first one.
@MainActor
@Test func getTagsRemembersLastSource() throws {
    let suite = "liner.tests.lastSource.getTagsRemembersLastSource"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let model = LibraryModel()
    model.credentialStore = InMemoryCredentialStore()
    model.sourceDefaults = defaults

    #expect(model.initialSourceID(in: model.availableSources) == "musicbrainz") // nothing saved yet

    model.lastSourceID = "audible"
    let reopened = LibraryModel()
    reopened.credentialStore = InMemoryCredentialStore()
    reopened.sourceDefaults = defaults
    #expect(reopened.initialSourceID(in: reopened.availableSources) == "audible")

    reopened.lastSourceID = "discogs" // no token → Discogs isn't offered
    #expect(reopened.initialSourceID(in: reopened.availableSources) == "musicbrainz")
}

/// #103 (TAG-06): the ID3 save settings persist, and a save writes the chosen ID3v2 version.
@MainActor
@Test func id3SaveSettingsPersistAndApply() async throws {
    let suite = "liner.tests.id3.id3SaveSettingsPersistAndApply"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "x.mp3") // an ID3v2.4 tag

    let model = onboardingModel(defaults)
    model.backupStore = BackupStore(root: dir.appendingPathComponent("backups"))
    #expect(model.id3SaveOptions == ID3SaveOptions())
    model.id3SaveOptions = ID3SaveOptions(version: .v23, removeID3v1: true)
    #expect(onboardingModel(defaults).id3SaveOptions == model.id3SaveOptions)

    await model.loadFiles([url])
    model.selection = [url]
    model.setField(TagKey.title, value: "New Title")
    #expect(await model.saveChanges())
    let header = try Data(contentsOf: url).prefix(4)
    #expect(header == Data("ID3".utf8) + Data([3]), "saved as \(Array(header))")
}

/// #91 (CST-03): added Tag Panel fields, the column set and column widths survive a relaunch.
@MainActor
@Test func layoutPersistsAcrossLaunches() throws {
    let suite = "liner.tests.layout.layoutPersistsAcrossLaunches"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let model = onboardingModel(defaults)
    #expect(model.columns == ColumnSpec.defaults && model.customFieldKeys.isEmpty)

    model.addCustomField("mood")
    model.toggleColumn(key: TagKey.composer, title: "Composer")
    model.setColumnWidths([ColumnSpec.fileName.id: 333])

    let reopened = onboardingModel(defaults)
    #expect(reopened.customFieldKeys == ["MOOD"])
    #expect(reopened.columns.map(\.id) == model.columns.map(\.id))
    #expect(reopened.hasColumn(TagKey.composer))
    #expect(reopened.columns.first { $0.id == ColumnSpec.fileName.id }?.width == 333)
}

/// Opening a folder (or a drop) selects every file so the Tag Panel can edit them right
/// away; a reload keeps the user's narrower selection.
@MainActor
@Test func openingFilesSelectsAllButReloadKeepsSelection() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let one = try Harness.copy("sample.mp3", to: dir, named: "track 01.mp3")
    let two = try Harness.copy("sample.mp3", to: dir, named: "track 02.mp3")

    let model = Harness.model(backupIn: dir)
    await model.loadFiles([one, two], selectingAll: true)
    #expect(model.selection == Set(model.tracks.map(\.url)))
    #expect(model.selection.count == 2)

    let first = try #require(model.tracks.first?.url)
    model.selection = [first]
    await model.loadFiles(model.tracks.map(\.url))
    #expect(model.selection == [first])
}

// MARK: First-launch wizard model (ONB)

@MainActor
private func onboardingModel(_ defaults: UserDefaults) -> LibraryModel {
    let model = LibraryModel()
    model.credentialStore = InMemoryCredentialStore()
    model.sourceDefaults = defaults
    return model
}

@MainActor
@Test func taggingModePersistsAndDrivesDefaults() throws {
    let suite = "liner.tests.onboarding.taggingModePersistsAndDrivesDefaults"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let model = onboardingModel(defaults)
    #expect(model.needsOnboarding)
    #expect(model.showsGuide)
    #expect(model.renameStartPattern == "%artist% - %title%")
    #expect(model.initialSourceID(in: model.availableSources) == "musicbrainz")

    model.taggingMode = .audiobooks
    let second = onboardingModel(defaults)
    #expect(second.taggingMode == .audiobooks)
    #expect(!second.needsOnboarding)
    #expect(second.renameStartPattern == "%track%. %chaptertitle%")
    #expect(second.initialSourceID(in: second.availableSources) == "audible")

    second.taggingMode = .music
    #expect(second.renameStartPattern == "%track%. %title%")
    #expect(second.initialSourceID(in: second.availableSources) == "musicbrainz")
}

@MainActor
@Test func rememberedSourceBeatsModeDefault() throws {
    let suite = "liner.tests.onboarding.rememberedSourceBeatsModeDefault"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let model = onboardingModel(defaults)
    model.taggingMode = .music
    model.lastSourceID = "audible"
    #expect(model.initialSourceID(in: model.availableSources) == "audible")
}

@MainActor
@Test func dontShowAgainPersists() async throws {
    let suite = "liner.tests.onboarding.dontShowAgainPersists"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "a.mp3")
    let model = onboardingModel(defaults)
    model.taggingMode = .music
    model.showsGuide = false

    let second = onboardingModel(defaults)
    second.taggingMode = .music
    await second.loadFiles([url], selectingAll: true)
    #expect(!second.showsGuide)
    #expect(!second.isGuideVisible)
}

@MainActor
@Test func guideStepsTickAndResetOnOpen() async throws {
    let suite = "liner.tests.onboarding.guideStepsTickAndResetOnOpen"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let urls = try ["a.mp3", "b.mp3"].map { try Harness.copy("sample.mp3", to: dir, named: $0) }
    let model = onboardingModel(defaults)
    model.backupStore = BackupStore(root: dir.appendingPathComponent("backups"))
    model.taggingMode = .audiobooks

    await model.loadFiles(urls, selectingAll: true)
    #expect(model.completedGuideSteps.isEmpty)
    #expect(model.isGuideVisible)
    await model.saveChanges()
    #expect(model.completedGuideSteps.isEmpty)

    let release = SourceRelease(
        id: "b", title: "Book", artist: "Author", date: nil, tracks: [],
        coverArtAvailable: false, narrators: [], isAudiobook: true, durationTrim: nil
    )
    let pairs = zip(urls, ["One", "Two"]).enumerated().map { i, p in
        MatchPair(
            fileURL: p.0,
            track: SourceTrack(
                position: i + 1,
                title: p.1,
                artist: nil,
                discNumber: 1,
                durationMs: 1000
            ),
            confidence: 1.0, fits: true
        )
    }
    let plan = MatchPlan(
        pairs: pairs, unmatchedFiles: [], unmatchedTracks: [],
        mode: .byChapterGroups, orderedFiles: urls
    )
    model.applyReleaseMatch(plan, release: release, fields: .init(), cover: nil)
    #expect(model.completedGuideSteps == [.getTags])
    await model.saveChanges()
    #expect(model.completedGuideSteps.contains(.save))
    await model.performRename(pattern: "%track% x")
    #expect(model.completedGuideSteps.contains(.rename))
    let before = model.completedGuideSteps
    await model.loadFiles(model.tracks.map(\.url))
    #expect(model.completedGuideSteps == before)

    model.guideHiddenForFolder = true
    #expect(!model.isGuideVisible)
    await model.loadFiles(model.tracks.map(\.url), selectingAll: true)
    #expect(model.completedGuideSteps.isEmpty)
    #expect(!model.guideHiddenForFolder)
}

@MainActor
@Test func saveBeforeGetTagsDoesNotTick() async throws {
    let suite = "liner.tests.onboarding.saveBeforeGetTagsDoesNotTick"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "a.mp3")
    let model = onboardingModel(defaults)
    model.backupStore = BackupStore(root: dir.appendingPathComponent("backups"))
    model.taggingMode = .music
    await model.loadFiles([url], selectingAll: true)
    model.setField(TagKey.title, value: "Edited")
    await model.saveChanges()
    #expect(!model.completedGuideSteps.contains(.save))
}

@MainActor
private func guideMatchPlan(
    _ urls: [URL]
) -> (plan: MatchPlan, release: SourceRelease) {
    let release = SourceRelease(
        id: "b", title: "Book", artist: "Author", date: nil, tracks: [],
        coverArtAvailable: false, narrators: [], isAudiobook: true, durationTrim: nil
    )
    let pairs = urls.enumerated().map { i, url in
        MatchPair(
            fileURL: url,
            track: SourceTrack(
                position: i + 1,
                title: "T\(i + 1)",
                artist: nil,
                discNumber: 1,
                durationMs: 1000
            ),
            confidence: 1.0, fits: true
        )
    }
    let plan = MatchPlan(
        pairs: pairs, unmatchedFiles: [], unmatchedTracks: [],
        mode: .byChapterGroups, orderedFiles: urls
    )
    return (plan, release)
}

@MainActor
@Test func applyThatChangesNothingTicksGetTagsAndSave() async throws {
    let suite = "liner.tests.onboarding.applyThatChangesNothingTicksGetTagsAndSave"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let urls = try ["a.mp3", "b.mp3"].map { try Harness.copy("sample.mp3", to: dir, named: $0) }
    let model = onboardingModel(defaults)
    model.backupStore = BackupStore(root: dir.appendingPathComponent("backups"))
    model.taggingMode = .audiobooks
    let (plan, release) = guideMatchPlan(urls)

    await model.loadFiles(urls, selectingAll: true)
    model.applyReleaseMatch(plan, release: release, fields: .init(), cover: nil)
    await model.saveChanges()
    #expect(!model.hasUnsavedChanges)

    // Reload resets the guide; the same match now changes nothing.
    await model.loadFiles(urls, selectingAll: true)
    #expect(model.completedGuideSteps.isEmpty)
    model.applyReleaseMatch(plan, release: release, fields: .init(), cover: nil)
    #expect(!model.hasUnsavedChanges)
    #expect(model.completedGuideSteps == [.getTags, .save])
}

@MainActor
@Test func undoAfterApplyTicksSave() async throws {
    let suite = "liner.tests.onboarding.undoAfterApplyTicksSave"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let urls = try ["a.mp3", "b.mp3"].map { try Harness.copy("sample.mp3", to: dir, named: $0) }
    let model = onboardingModel(defaults)
    model.backupStore = BackupStore(root: dir.appendingPathComponent("backups"))
    model.taggingMode = .audiobooks
    let (plan, release) = guideMatchPlan(urls)

    await model.loadFiles(urls, selectingAll: true)
    model.applyReleaseMatch(plan, release: release, fields: .init(), cover: nil)
    #expect(model.hasUnsavedChanges)
    #expect(model.completedGuideSteps == [.getTags])
    model.undo()
    #expect(!model.hasUnsavedChanges)
    #expect(model.completedGuideSteps.contains(.save))
}

@MainActor
@Test func failedSaveDoesNotTickSave() async throws {
    let suite = "liner.tests.onboarding.failedSaveDoesNotTickSave"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let urls = try ["a.mp3", "b.mp3"].map { try Harness.copy("sample.mp3", to: dir, named: $0) }
    let model = onboardingModel(defaults)
    model.backupStore = BackupStore(root: dir.appendingPathComponent("backups"))
    model.taggingMode = .audiobooks
    let (plan, release) = guideMatchPlan(urls)

    await model.loadFiles(urls, selectingAll: true)
    model.applyReleaseMatch(plan, release: release, fields: .init(), cover: nil)
    try FileManager.default.removeItem(at: urls[0])
    await model.saveChanges()
    #expect(model.alert?.title == "Couldn't Save")
    #expect(model.hasUnsavedChanges)
    #expect(!model.completedGuideSteps.contains(.save))
}

/// M8: typing in the Tag Panel then Rename must not silently drop the typed text.
@MainActor
@Test func renameRefusedWithPendingEdit() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "orig.mp3")

    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]
    model.notePendingFieldEdit(TagKey.title, value: "Typed")

    await model.performRename(pattern: "%title%")

    #expect(FileManager.default.fileExists(atPath: url.path))
    #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("Typed.mp3").path))
    #expect(model.alert?.title == "Save First")
}

/// M8: deleting an action group removes it and persists the removal.
@MainActor
@Test func deletingActionGroupRemovesAndPersists() throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let model = Harness.model(backupIn: dir)
    model.actionGroupStore = ActionGroupStore(fileURL: dir.appendingPathComponent("groups.json"))
    let keep = ActionGroup(name: "Keep", actions: [.changeCase(key: "TITLE", letterCase: .title)])
    let drop = ActionGroup(name: "Drop", actions: [.changeCase(key: "TITLE", letterCase: .title)])
    model.upsertActionGroup(keep)
    model.upsertActionGroup(drop)

    model.deleteActionGroup(drop.id)
    #expect(model.actionGroups.map(\.name) == ["Keep"])

    let reopened = Harness.model(backupIn: dir)
    reopened.actionGroupStore = model.actionGroupStore
    reopened.loadActionGroups()
    #expect(reopened.actionGroups.map(\.name) == ["Keep"])
}

// MARK: Example saved edit (built-in, read-only)

@MainActor
private func exampleModel(_ defaults: UserDefaults, dir: URL) -> LibraryModel {
    let model = Harness.model(backupIn: dir, defaults: defaults)
    model.credentialStore = InMemoryCredentialStore()
    model.actionGroupStore = ActionGroupStore(fileURL: dir.appendingPathComponent("groups.json"))
    return model
}

/// The example tests save files, so their backups must stay in the temp folder. Setting
/// `sourceDefaults` reloads the backup folder from settings, which used to put the real
/// Application Support folder back after `Harness.model(backupIn:)` had replaced it.
@MainActor
@Test func exampleModelKeepsBackupsInItsTempFolder() throws {
    let suite = "liner.tests.example.exampleModelKeepsBackupsInItsTempFolder"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let model = exampleModel(defaults, dir: dir)
    #expect(model.backupStore.root == dir.appendingPathComponent("backups"))
}

@MainActor
@Test func exampleFollowsTaggingMode() throws {
    let suite = "liner.tests.example.exampleFollowsTaggingMode"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let model = exampleModel(defaults, dir: dir)

    #expect(model.exampleSavedEdit == nil)

    model.taggingMode = .audiobooks
    let book = try #require(model.exampleSavedEdit)
    #expect(book.name == "Audiobook cleanup (Example)")
    #expect(book.actions.map(\.action) == [
        .setValue(key: TagKey.genre, value: "Audiobook"),
        .removeField(key: TagKey.comment),
    ])

    model.taggingMode = .music
    let music = try #require(model.exampleSavedEdit)
    #expect(music.name == "Album cleanup (Example)")
    #expect(music.id != book.id)

    #expect(model.isExampleSavedEdit(book.id))
    #expect(model.isExampleSavedEdit(music.id))
    #expect(!model.isExampleSavedEdit(UUID()))
}

@MainActor
@Test func exampleIsNeverPersisted() throws {
    let suite = "liner.tests.example.exampleIsNeverPersisted"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let model = exampleModel(defaults, dir: dir)
    model.taggingMode = .audiobooks
    let example = try #require(model.exampleSavedEdit)

    model.upsertActionGroup(example)
    model.saveActionGroups()
    model.duplicateActionGroup(example.id)

    let stored = ActionGroupStore(fileURL: dir.appendingPathComponent("groups.json")).load()
    #expect(!stored.contains { model.isExampleSavedEdit($0.id) })
    #expect(!stored.contains { $0.name.hasSuffix(" (Example)") })
}

@MainActor
@Test func duplicatingExampleMakesEditableCopy() throws {
    let suite = "liner.tests.example.duplicatingExampleMakesEditableCopy"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let model = exampleModel(defaults, dir: dir)
    model.taggingMode = .audiobooks
    let example = try #require(model.exampleSavedEdit)

    let first = try #require(model.duplicateActionGroup(example.id))
    let second = try #require(model.duplicateActionGroup(example.id))

    #expect(model.actionGroups.map(\.name).prefix(2) == [
        "Audiobook cleanup 2",
        "Audiobook cleanup",
    ])
    #expect(model.actionGroups[0].id == second)
    #expect(model.actionGroups[1].id == first)
    #expect(Set([first, second, example.id]).count == 3)
    for copy in model.actionGroups.prefix(2) {
        #expect(copy.actions.map(\.action) == example.actions.map(\.action))
        #expect(Set(copy.actions.map(\.id)).isDisjoint(with: example.actions.map(\.id)))
    }
    let stored = ActionGroupStore(fileURL: dir.appendingPathComponent("groups.json")).load()
    #expect(stored.map(\.name).prefix(2) == ["Audiobook cleanup 2", "Audiobook cleanup"])
}

@MainActor
@Test func exampleCannotBeChangedOrDeleted() throws {
    let suite = "liner.tests.example.exampleCannotBeChangedOrDeleted"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let model = exampleModel(defaults, dir: dir)
    model.taggingMode = .music
    let example = try #require(model.exampleSavedEdit)

    model.deleteActionGroup(example.id)
    #expect(model.exampleSavedEdit == example)

    var renamed = example
    renamed.name = "Hacked"
    model.upsertActionGroup(renamed)
    #expect(model.actionGroups.isEmpty)
    #expect(model.exampleSavedEdit == example)
}

@MainActor
@Test func runningAudiobookExampleWritesTags() async throws {
    let suite = "liner.tests.example.runningAudiobookExampleWritesTags"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "song.mp3")
    let model = exampleModel(defaults, dir: dir)
    model.taggingMode = .audiobooks
    let example = try #require(model.exampleSavedEdit)

    await model.loadFiles([url])
    model.selection = [url]
    model.setField(TagKey.comment, value: "old note")
    await model.saveChanges()
    #expect(TagStore.read(url: url)?.tags.first(TagKey.comment) == "old note")

    await model.runActionGroup(example)
    await model.saveChanges()

    let tags = try #require(TagStore.read(url: url)?.tags)
    #expect(tags.first(TagKey.genre) == "Audiobook")
    #expect(tags.first(TagKey.comment) == nil)
    #expect(model.alert == nil) // no cover step, so no "couldn't import a cover" error
}

@MainActor
@Test func loadActionGroupsDropsStoredExampleIds() throws {
    let suite = "liner.tests.example.loadActionGroupsDropsStoredExampleIds"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let model = exampleModel(defaults, dir: dir)
    let mine = ActionGroup(name: "Mine", actions: [.removeField(key: TagKey.comment)])
    try model.actionGroupStore.save([TaggingMode.music.exampleSavedEdit, mine])

    model.loadActionGroups()
    #expect(model.actionGroups.map(\.name) == ["Mine"])
}

// MARK: - M8 menu / sheet / Undo seams

@MainActor
@Test func presentRequiresFiles() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let model = Harness.model(backupIn: dir)
    model.present(.rename)
    #expect(model.activeSheet == nil)

    let url = try Harness.copy("sample.mp3", to: dir, named: "song.mp3")
    await model.loadFiles([url])
    model.present(.rename)
    #expect(model.activeSheet == .rename)
}

@MainActor
@Test func savedEditsPanelOpensWithoutFiles() throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let model = Harness.model(backupIn: dir)
    model.taggingMode = .music
    model.openPanel(.savedEdits)
    #expect(model.openPanels == [.savedEdits])
    model.panelDidClose(.savedEdits)

    // Refused while a sheet is open.
    model.activeSheet = .rename
    model.openPanel(.savedEdits)
    #expect(model.openPanels.isEmpty)
    model.activeSheet = nil

    model.setLoadingForTesting(true)
    model.openPanel(.savedEdits)
    #expect(model.openPanels.isEmpty)
    model.setLoadingForTesting(false)

    let suite = "liner.tests.saved-edits.savedEditsPanelOpensWithoutFiles"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let fresh = onboardingModel(defaults)
    fresh.openPanel(.savedEdits)
    #expect(fresh.openPanels.isEmpty)
}

@MainActor
@Test func commandsDisabledWhileSheetOpen() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let model = Harness.model(backupIn: dir)
    let url = try Harness.copy("sample.mp3", to: dir, named: "song.mp3")
    await model.loadFiles([url])
    model.activeSheet = .rename
    #expect(!model.canRunCommands)
    model.present(.tagSource)
    #expect(model.activeSheet == .rename)
    model.openPanel(.quickActions)
    #expect(model.openPanels.isEmpty)
}

@MainActor
@Test func requestRunConfirmsWithNoSelection() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let model = Harness.model(backupIn: dir)
    let url = try Harness.copy("sample.mp3", to: dir, named: "song.mp3")
    await model.loadFiles([url])
    let group = ActionGroup(name: "Set", actions: [.setValue(key: TagKey.comment, value: "hello")])

    model.selection = []
    await model.requestRun(group)
    #expect(model.pendingWholeListRun?.id == group.id)
    #expect(!model.hasUnsavedChanges)

    model.selection = [url]
    await model.requestRun(group)
    #expect(model.hasUnsavedChanges)
}

@MainActor
@Test func undoEnablement() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let model = Harness.model(backupIn: dir)
    let url = try Harness.copy("sample.mp3", to: dir, named: "song.mp3")
    await model.loadFiles([url])
    model.selection = [url]
    #expect(!model.undoMenuEnabled)
    #expect(!model.redoMenuEnabled)

    model.setField(TagKey.comment, value: "x")
    #expect(model.undoMenuEnabled)

    model.undo()
    #expect(model.redoMenuEnabled)
    #expect(!model.undoMenuEnabled)

    model.libraryWindowIsKey = false
    #expect(model.undoMenuEnabled)
    #expect(model.redoMenuEnabled)
}

@MainActor
@Test func reloadAsksWhenUnsaved() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = try Harness.copy("sample.flac", to: dir, named: "a.flac")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([a])
    model.selection = [a]
    model.requestReload()
    #expect(!model.confirmingReload)
    model.setField(TagKey.title, value: "Edited", targets: [a])
    model.requestReload()
    #expect(model.confirmingReload)
    #expect(model.isDirty(a))
}

@MainActor
@Test func undoMenuFollowsPendingEdit() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = try Harness.copy("sample.flac", to: dir, named: "a.flac")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([a])
    model.selection = [a]
    model.libraryWindowIsKey = true
    #expect(!model.undoMenuEnabled)
    #expect(!model.redoMenuEnabled)
    model.notePendingFieldEdit(TagKey.title, value: "Typing")
    #expect(model.undoMenuEnabled)
    #expect(model.redoMenuEnabled)
}

// MARK: M8 states and feedback (flash, loading gate, duplicate names, error text)

@MainActor
@Test func saveFlashOnlyOnSuccess() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.flac", to: dir, named: "song.flac")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]
    model.setField("ARTIST", value: "Typed")
    await model.saveChanges()
    #expect(model.flash == "Saved 1 file.")
    #expect(model.flashKind == .success)
    #expect(model.statusText == model.flash)

    model.flashDuration = .milliseconds(50)
    model.showFlash("Saved 1 file.")
    try await Task.sleep(for: .milliseconds(300))
    #expect(model.flash == nil)
    await model.saveChanges() // nothing to save: no flash
    #expect(model.flash == nil)
}

@MainActor
@Test func flashClearsAfterDuration() async throws {
    let model = LibraryModel()
    model.flashDuration = .milliseconds(150)
    model.showFlash("A")
    #expect(model.flash == "A")
    try await Task.sleep(for: .milliseconds(900))
    #expect(model.flash == nil)

    model.flashDuration = .milliseconds(600)
    model.showFlash("A")
    try await Task.sleep(for: .milliseconds(360))
    model.showFlash("B") // restarts the timer
    try await Task.sleep(for: .milliseconds(360))
    #expect(model.flash == "B")
    try await Task.sleep(for: .milliseconds(1200))
    #expect(model.flash == nil)
}

@MainActor
@Test func applyFlashCountsFiles() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = try Harness.copy("sample.flac", to: dir, named: "a.flac")
    let b = try Harness.copy("sample.flac", to: dir, named: "b.flac")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([a, b])
    model.selection = [a, b]
    model.applyFieldEdits([
        (url: a, key: "COMMENT", values: ["x"]),
        (url: b, key: "COMMENT", values: ["x"]),
    ])
    #expect(model.flash == "Applied to 2 files — review, then Save.")

    model.applyFieldEdits([(url: a, key: "COMMENT", values: ["y"])])
    #expect(model.flash == "Applied to 1 file — review, then Save.")
}

@MainActor
@Test func commandsDisabledWhileLoading() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.flac", to: dir, named: "song.flac")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    #expect(model.canRunCommands)
    model.setLoadingForTesting(true)
    #expect(!model.canRunCommands)
    model.showFlash("Saved 1 file.")
    #expect(model.statusText == "Loading…") // loading beats flash
    model.setLoadingForTesting(false)
    #expect(model.canRunCommands)
    #expect(model.statusText == "Saved 1 file.")
}

@MainActor
@Test func numberFlashCountsChangedFiles() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = try Harness.copy("sample.mp3", to: dir, named: "01 A.mp3")
    let b = try Harness.copy("sample.mp3", to: dir, named: "02 B.mp3")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([a, b])
    let options = TrackNumberOptions(padding: 2)
    let proposals = model.previewTrackNumbers(options)
    #expect(model.trackNumberChangeCount(proposals, options: options) == 2)
    model.applyTrackNumbers(proposals, options: options)
    #expect(model.flash == "Applied to 2 files — review, then Save.")
    #expect(model.trackNumberChangeCount(proposals, options: options) == 0)

    model.flashDuration = .milliseconds(20)
    model.showFlash("x")
    try await Task.sleep(for: .milliseconds(200))
    model.applyTrackNumbers(proposals, options: options) // nothing changes now
    #expect(model.flash == nil)
}

@MainActor
@Test func duplicateUserSavedEditNumbers() throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let model = Harness.model(backupIn: dir)
    model.actionGroupStore = ActionGroupStore(fileURL: dir.appendingPathComponent("groups.json"))
    let tidy = ActionGroup(name: "Tidy", actions: [.setValue(key: "COMMENT", value: "x")])
    model.upsertActionGroup(tidy)
    _ = try #require(model.duplicateActionGroup(tidy.id))
    _ = try #require(model.duplicateActionGroup(tidy.id))
    #expect(model.actionGroups.map(\.name) == ["Tidy", "Tidy 2", "Tidy 3"])
}

@Test func sourceErrorMessages() {
    func text(_ error: Error) -> String {
        SourceErrorMessage.text(for: error, sourceName: "MusicBrainz")
    }
    #expect(text(SourceError.notFound) == "No results from MusicBrainz.")
    #expect(text(SourceError.decode) == "MusicBrainz sent a response Liner couldn't read.")
    #expect(text(SourceError.http(401)).contains("credentials"))
    #expect(text(SourceError.http(404)) == "MusicBrainz refused the request (404).")
    #expect(text(SourceError.http(503))
        == "MusicBrainz had a server error (503). Try again later.")
    #expect(text(SourceError.offline)
        == "Couldn't reach MusicBrainz. Check your internet connection.")
    #expect(text(SourceError.rateLimited)
        == "MusicBrainz is busy. Wait a moment and try again.")
    #expect(text(URLError(.badURL)) == "Couldn't reach MusicBrainz.")
}

// MARK: - Tool panels

@MainActor
@Test func openPanelUsesTodaysOpenRules() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let model = Harness.model(backupIn: dir)
    model.taggingMode = .music
    var calls: [ToolPanel] = []
    model.panelPresenter = { calls.append($0) }

    // No files: quickActions and numbering refused, savedEdits allowed.
    model.openPanel(.quickActions)
    model.openPanel(.numbering)
    #expect(model.openPanels.isEmpty)
    #expect(calls.isEmpty)
    model.openPanel(.savedEdits)
    #expect(model.openPanels == [.savedEdits])
    #expect(calls == [.savedEdits])
    model.panelDidClose(.savedEdits)

    // Loading: all refused.
    let url = try Harness.copy("sample.mp3", to: dir, named: "a.mp3")
    await model.loadFiles([url])
    model.setLoadingForTesting(true)
    for panel in ToolPanel.allCases {
        model.openPanel(panel)
    }
    #expect(model.openPanels.isEmpty)
    model.setLoadingForTesting(false)

    // Rename sheet showing: all refused.
    model.activeSheet = .rename
    for panel in ToolPanel.allCases {
        model.openPanel(panel)
    }
    #expect(model.openPanels.isEmpty)
    model.activeSheet = nil
    #expect(calls == [.savedEdits])

    // Onboarding model: savedEdits refused.
    let suite = "liner.tests.panels.openPanelUsesTodaysOpenRules"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let fresh = onboardingModel(defaults)
    var freshCalls: [ToolPanel] = []
    fresh.panelPresenter = { freshCalls.append($0) }
    fresh.openPanel(.savedEdits)
    #expect(fresh.openPanels.isEmpty)
    #expect(freshCalls.isEmpty)
}

@MainActor
@Test func openPanelTwiceBringsForwardWithoutDuplicating() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "a.mp3")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    var calls: [ToolPanel] = []
    model.panelPresenter = { calls.append($0) }
    model.openPanel(.quickActions)
    model.openPanel(.quickActions)
    #expect(calls == [.quickActions, .quickActions])
    #expect(model.openPanels == [.quickActions])
    model.panelDidClose(.quickActions)
    #expect(model.openPanels.isEmpty)
}

@MainActor
@Test func toolApplyBlockReasonOrder() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let model = Harness.model(backupIn: dir)
    #expect(model.toolApplyBlockReason() == "Open a folder first.")
    #expect(model.toolApplyBlockReason(requiresFiles: false) == nil)

    let url = try Harness.copy("sample.mp3", to: dir, named: "a.mp3")
    await model.loadFiles([url])
    #expect(model.toolApplyBlockReason() == nil)

    model.activeSheet = .tagSource
    #expect(model.toolApplyBlockReason() == "Close Get Tags first.")
    model.activeSheet = .rename
    #expect(model.toolApplyBlockReason() == "Close Rename first.")
    model.setLoadingForTesting(true)
    #expect(model.toolApplyBlockReason() == "Wait for the folder to finish loading.")
}

@MainActor
@Test func runSavedEditClearsRunningFlag() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "a.mp3")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]
    let group = ActionGroup(name: "Set", actions: [.setValue(key: "ALBUM", value: "Panel Album")])
    await model.runSavedEdit(group)
    #expect(!model.isRunningSavedEdit)
    #expect(model.isDirty(url))
    #expect(model.tracks.first { $0.url == url }?.tags.first("ALBUM") == "Panel Album")
}

/// M8: a second Run while a saved edit is still running from the panel is ignored, so the
/// edit is not applied twice. The importCover step makes the first run suspend (cover load
/// off the main actor) after applying its field edits, which is when a second Run can start;
/// a run with no suspension finishes before another can begin.
@MainActor
@Test func savedEditFromPanelIgnoresSecondRunWhileRunning() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "song.mp3")
    try Harness.png.write(to: dir.appendingPathComponent("cover.png"))
    let model = Harness.model(backupIn: dir)
    model.actionGroupStore = ActionGroupStore(fileURL: dir.appendingPathComponent("g.json"))
    await model.loadFiles([url])
    model.selection = [url]
    model.setField(TagKey.title, value: "a")

    let group = ActionGroup(name: "Double", actions: [
        .findReplace(
            key: TagKey.title, find: "a", replace: "aa",
            regex: false, caseInsensitive: false, groupReferences: false
        ),
        .importCover(filename: "cover.png"),
    ])
    async let first: Void = model.runSavedEdit(group)
    async let second: Void = model.runSavedEdit(group)
    _ = await (first, second)

    #expect(model.tracks.first { $0.url == url }?.tags.first(TagKey.title) == "aa")
    #expect(!model.isRunningSavedEdit)
}

// MARK: Unsaved-changes guard (#50)

/// Two folders side by side (`a/` with one edited file, `b/` with one clean file) and a
/// model that has `a/` open with an unsaved Title edit. Backups go to `dir/backups`, outside
/// both folders, so scanning a folder never picks them up.
@MainActor
private struct GuardSetup {
    let dir: URL
    let folderB: URL
    let edited: URL
    let other: URL
    let model: LibraryModel

    static func make(edit: Bool = true) async throws -> GuardSetup {
        let dir = try Harness.tempDir()
        let folderA = dir.appendingPathComponent("a")
        let folderB = dir.appendingPathComponent("b")
        try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folderB, withIntermediateDirectories: true)
        let edited = try Harness.copy("sample.flac", to: folderA, named: "edited.flac")
        let other = try Harness.copy("sample.flac", to: folderB, named: "other.flac")
        let model = Harness.model(backupIn: dir)
        await model.loadFiles([edited], selectingAll: true)
        if edit {
            model.setField(TagKey.title, value: "Unsaved", targets: [edited])
        }
        return GuardSetup(dir: dir, folderB: folderB, edited: edited, other: other, model: model)
    }

    var names: [String] {
        model.tracks.map(\.url.lastPathComponent).sorted()
    }

    func titleOnDisk(_ url: URL) -> String? {
        TagStore.read(url: url)?.tags.first(TagKey.title)
    }
}

/// Records what the model hands back to the app for quit and window close, and how often
/// it asked the app to show the prompt.
@MainActor
private final class FinishLog {
    var calls: [(action: UnsavedChangesAction, proceed: Bool)] = []
    var prompts = 0
    func attach(to model: LibraryModel) {
        model.unsavedActionFinished = { [weak self] in self?.calls.append(($0, $1)) }
        model.unsavedPromptPresenter = { [weak self] in self?.prompts += 1 }
    }
}

/// Polls `condition` for up to about two seconds. Yields before each sleep, so a task
/// just started on the main actor runs its first part before the next check.
@MainActor
private func waitUntil(_ condition: () -> Bool) async {
    for _ in 0 ..< 400 {
        if condition() {
            return
        }
        await Task.yield()
        if condition() {
            return
        }
        try? await Task.sleep(for: .milliseconds(5))
    }
}

/// Every file under `dir`, recursively.
private func fileCount(under dir: URL) -> Int {
    let items = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)?
        .compactMap { $0 as? URL } ?? []
    return items.filter { !$0.hasDirectoryPath }.count
}

@MainActor
@Test func openFolderWithUnsavedEditsAsksAndKeepsEdits() async throws {
    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    await s.model.requestOpenFolder(s.folderB)
    #expect(s.model.pendingUnsavedAction == .openFolder(s.folderB))
    #expect(s.names == ["edited.flac"])
    #expect(s.model.isDirty(s.edited))
}

@MainActor
@Test func openFolderCancelKeepsEdits() async throws {
    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    await s.model.requestOpenFolder(s.folderB)
    await s.model.resolveUnsavedPrompt(.cancel)
    #expect(s.model.pendingUnsavedAction == nil)
    #expect(s.names == ["edited.flac"])
    #expect(s.model.isDirty(s.edited))
}

@MainActor
@Test func openFolderDontSaveLoadsNewFolder() async throws {
    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let before = s.titleOnDisk(s.edited)
    await s.model.requestOpenFolder(s.folderB)
    await s.model.resolveUnsavedPrompt(.discard)
    #expect(s.model.pendingUnsavedAction == nil)
    #expect(s.names == ["other.flac"])
    #expect(!s.model.canSave)
    #expect(s.titleOnDisk(s.edited) == before)
}

/// The Tag Panel boxes reset (drop focus, show the new value) when Don't Save replaces
/// the folder, so typed text from the old folder doesn't stay in a focused box.
@MainActor
@Test func openFolderDontSaveResetsTagPanelBoxes() async throws {
    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    s.model.notePendingFieldEdit(TagKey.title, value: "Typed")
    let before = s.model.tagPanelResetCount
    await s.model.requestOpenFolder(s.folderB)
    await s.model.resolveUnsavedPrompt(.discard)
    #expect(s.model.tagPanelResetCount > before)
    #expect(s.model.pendingFieldEdit == nil)
}

/// Undo and Redo reset the Tag Panel boxes too, so a focused box shows the restored value.
@MainActor
@Test func undoRedoResetTagPanelBoxes() async throws {
    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let before = s.model.tagPanelResetCount
    s.model.undo()
    #expect(s.model.tagPanelResetCount == before + 1)
    #expect(!s.model.canSave)
    s.model.redo()
    #expect(s.model.tagPanelResetCount == before + 2)
    #expect(s.model.canSave)
}

@MainActor
@Test func openFolderSaveWritesThenLoads() async throws {
    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    await s.model.requestOpenFolder(s.folderB)
    await s.model.resolveUnsavedPrompt(.save)
    #expect(s.titleOnDisk(s.edited) == "Unsaved")
    #expect(s.names == ["other.flac"])
    #expect(!s.model.canSave)
}

@MainActor
@Test func openFolderWithoutEditsRunsAtOnce() async throws {
    let s = try await GuardSetup.make(edit: false)
    defer { try? FileManager.default.removeItem(at: s.dir) }
    await s.model.requestOpenFolder(s.folderB)
    #expect(s.model.pendingUnsavedAction == nil)
    #expect(s.names == ["other.flac"])
}

@MainActor
@Test func pendingFieldEditCountsAsUnsaved() async throws {
    let s = try await GuardSetup.make(edit: false)
    defer { try? FileManager.default.removeItem(at: s.dir) }
    s.model.notePendingFieldEdit(TagKey.title, value: "Typed")
    await s.model.requestOpenFolder(s.folderB)
    #expect(s.model.pendingUnsavedAction == .openFolder(s.folderB))
    await s.model.resolveUnsavedPrompt(.save)
    #expect(s.titleOnDisk(s.edited) == "Typed")
    #expect(s.names == ["other.flac"])
}

@MainActor
@Test func dropWithUnsavedEditsAsks() async throws {
    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    await s.model.requestDrop([s.other])
    #expect(s.model.pendingUnsavedAction == .drop([s.other]))
    #expect(s.names == ["edited.flac"])
    #expect(s.model.isDirty(s.edited))

    await s.model.resolveUnsavedPrompt(.cancel)
    #expect(s.model.pendingUnsavedAction == nil)
    #expect(s.names == ["edited.flac"])
    #expect(s.model.isDirty(s.edited))
}

/// M8 PR 3b: a drop with no supported audio is refused — no prompt, no reload.
@MainActor
@Test func dropWithoutAudioIsRefused() async throws {
    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let notes = s.dir.appendingPathComponent("notes.txt")
    try Data("x".utf8).write(to: notes)
    let emptyFolder = s.dir.appendingPathComponent("empty")
    try FileManager.default.createDirectory(at: emptyFolder, withIntermediateDirectories: true)

    #expect(!s.model.acceptsDrop([notes]))
    #expect(!s.model.acceptsDrop([emptyFolder]))
    #expect(s.model.acceptsDrop([s.other]))
    #expect(s.model.acceptsDrop([s.folderB]))

    await s.model.requestDrop([notes, emptyFolder])
    #expect(s.model.pendingUnsavedAction == nil) // no Save / Don't Save prompt
    #expect(s.names == ["edited.flac"])
    #expect(s.model.isDirty(s.edited)) // edits kept
}

/// With nothing unsaved, a no-audio drop used to reload and reselect every file. Now
/// nothing happens: the list, selection and guide state stay as they were.
@MainActor
@Test func dropWithoutAudioAndNoEditsDoesNotReload() async throws {
    let s = try await GuardSetup.make(edit: false)
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let notes = s.dir.appendingPathComponent("notes.txt")
    try Data("x".utf8).write(to: notes)
    s.model.selection = []
    s.model.guideHiddenForFolder = true // a reload of a dropped folder resets this

    #expect(!s.model.canAcceptDrop([notes]))
    await s.model.requestDrop([notes])
    #expect(s.names == ["edited.flac"])
    #expect(s.model.selection.isEmpty) // a reload would select every file
    #expect(s.model.guideHiddenForFolder)
    #expect(s.model.pendingUnsavedAction == nil)
}

/// A drop that arrives while the prompt is up is ignored, so the handler refuses it.
@MainActor
@Test func dropIsRefusedWhileThePromptIsUp() async throws {
    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    #expect(s.model.canAcceptDrop([s.other]))
    await s.model.requestDrop([s.other])
    #expect(s.model.pendingUnsavedAction == .drop([s.other]))
    #expect(!s.model.canAcceptDrop([s.other])) // prompt is up
    await s.model.resolveUnsavedPrompt(.cancel)
    #expect(s.model.canAcceptDrop([s.other]))
}

/// #94: a drop while the app is busy (a sheet open, a load, a rename or a restore)
/// would start a second load racing the first, so it is refused, as Open Folder is.
@MainActor
@Test func dropIsRefusedWhileBusy() async throws {
    let s = try await GuardSetup.make(edit: false)
    defer { try? FileManager.default.removeItem(at: s.dir) }
    s.model.activeSheet = .rename
    #expect(s.model.isBusy)
    #expect(!s.model.canAcceptDrop([s.other]))
    await s.model.requestDrop([s.other])
    #expect(s.names == ["edited.flac"])
    s.model.activeSheet = nil
    #expect(s.model.canAcceptDrop([s.other]))
}

/// #94 (hand check): a refused drop says why in the status bar; macOS only slides the
/// icon back.
@MainActor
@Test func refusedDropSaysWhy() async throws {
    let s = try await GuardSetup.make(edit: false)
    defer { try? FileManager.default.removeItem(at: s.dir) }
    s.model.activeSheet = .rename
    #expect(!s.model.handleDrop([s.other]))
    #expect(s.model.flash == "Finish or cancel the open window first, then drop again.")
    #expect(s.model.flashKind == .refused)
    s.model.activeSheet = nil

    let notes = s.dir.appendingPathComponent("notes.txt")
    try Data("x".utf8).write(to: notes)
    #expect(!s.model.handleDrop([notes]))
    #expect(s.model.flash == "That drop has no audio files Liner can open.")
    #expect(s.model.flashKind == .refused)

    #expect(s.model.handleDrop([s.other]))
    await waitUntil { s.names.count == 2 }
    #expect(s.names == ["edited.flac", "other.flac"])
}

@MainActor
@Test func dropDontSaveMergesAndDropsEdits() async throws {
    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    await s.model.requestDrop([s.other])
    await s.model.resolveUnsavedPrompt(.discard)
    #expect(s.names == ["edited.flac", "other.flac"])
    #expect(!s.model.canSave)
    #expect(s.titleOnDisk(s.edited) != "Unsaved")
}

@MainActor
@Test func dropSaveWritesThenMerges() async throws {
    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    await s.model.requestDrop([s.other])
    await s.model.resolveUnsavedPrompt(.save)
    #expect(s.titleOnDisk(s.edited) == "Unsaved")
    #expect(s.names == ["edited.flac", "other.flac"])
    #expect(!s.model.canSave)
}

@MainActor
@Test func dropWithoutEditsMergesAtOnce() async throws {
    let s = try await GuardSetup.make(edit: false)
    defer { try? FileManager.default.removeItem(at: s.dir) }
    await s.model.requestDrop([s.other])
    #expect(s.model.pendingUnsavedAction == nil)
    #expect(s.names == ["edited.flac", "other.flac"])
}

@MainActor
@Test func saveFailureInPromptKeepsEditsAndDoesNotLoad() async throws {
    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    await s.model.requestOpenFolder(s.folderB)
    try FileManager.default.removeItem(at: s.edited) // force the write to fail
    await s.model.resolveUnsavedPrompt(.save)
    #expect(s.model.pendingUnsavedAction == nil)
    #expect(s.model.alert?.title == "Couldn't Save")
    #expect(s.model.isDirty(s.edited))
    #expect(s.names == ["edited.flac"])
}

@MainActor
@Test func quitAsksOnlyWhenUnsaved() async throws {
    let clean = try await GuardSetup.make(edit: false)
    defer { try? FileManager.default.removeItem(at: clean.dir) }
    #expect(clean.model.terminationDecision() == .now)
    #expect(clean.model.pendingUnsavedAction == nil)

    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let log = FinishLog()
    log.attach(to: s.model)
    #expect(s.model.terminationDecision() == .later)
    #expect(s.model.pendingUnsavedAction == .quit)
    // A second Quit while the prompt is up doesn't start another one.
    #expect(s.model.terminationDecision() == .cancel)

    await s.model.resolveUnsavedPrompt(.cancel)
    #expect(log.calls.map(\.proceed) == [false])
    #expect(log.calls.map(\.action) == [.quit])
    #expect(s.model.isDirty(s.edited))

    #expect(s.model.terminationDecision() == .later)
    await s.model.resolveUnsavedPrompt(.discard)
    #expect(log.calls.map(\.proceed) == [false, true])
    #expect(s.titleOnDisk(s.edited) != "Unsaved")
}

@MainActor
@Test func quitSaveWritesThenQuits() async throws {
    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let log = FinishLog()
    log.attach(to: s.model)
    #expect(s.model.terminationDecision() == .later)
    await s.model.resolveUnsavedPrompt(.save)
    #expect(s.titleOnDisk(s.edited) == "Unsaved")
    #expect(log.calls.map(\.proceed) == [true])
}

@MainActor
@Test func quitSaveFailureCancelsQuit() async throws {
    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let log = FinishLog()
    log.attach(to: s.model)
    #expect(s.model.terminationDecision() == .later)
    try FileManager.default.removeItem(at: s.edited)
    await s.model.resolveUnsavedPrompt(.save)
    #expect(log.calls.map(\.proceed) == [false])
    #expect(s.model.alert?.title == "Couldn't Save")
    #expect(s.model.isDirty(s.edited))
}

@MainActor
@Test func closeWindowAsksOnlyWhenUnsaved() async throws {
    let clean = try await GuardSetup.make(edit: false)
    defer { try? FileManager.default.removeItem(at: clean.dir) }
    #expect(clean.model.requestCloseWindow())
    #expect(clean.model.pendingUnsavedAction == nil)

    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let log = FinishLog()
    log.attach(to: s.model)
    #expect(!s.model.requestCloseWindow())
    #expect(s.model.pendingUnsavedAction == .closeWindow)
    await s.model.resolveUnsavedPrompt(.cancel)
    #expect(log.calls.map(\.proceed) == [false])
    #expect(s.model.isDirty(s.edited))

    #expect(!s.model.requestCloseWindow())
    await s.model.resolveUnsavedPrompt(.save)
    #expect(log.calls.map(\.proceed) == [false, true])
    #expect(log.calls.map(\.action) == [.closeWindow, .closeWindow])
    #expect(s.titleOnDisk(s.edited) == "Unsaved")
}

/// The model outlives the window, so Don't Save on close must drop the edits for real.
@MainActor
@Test func closeWindowDontSaveDropsEdits() async throws {
    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let log = FinishLog()
    log.attach(to: s.model)
    #expect(!s.model.requestCloseWindow())
    await s.model.resolveUnsavedPrompt(.discard)
    #expect(log.calls.map(\.proceed) == [true])
    #expect(!s.model.canSave)
    #expect(s.names == ["edited.flac"])
    #expect(s.model.tracks.first?.tags.first(TagKey.title) != "Unsaved")
    #expect(s.titleOnDisk(s.edited) != "Unsaved")
}

/// Two saves started together write each file once; the second waits for the first.
@MainActor
@Test func concurrentSavesRunOneAtATime() async throws {
    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    async let first = s.model.saveChanges()
    async let second = s.model.saveChanges()
    let results = await (first, second)
    #expect(results == (true, true))
    #expect(s.titleOnDisk(s.edited) == "Unsaved")
    #expect(!s.model.canSave)
    // Without the one-at-a-time rule, both saves see the file as dirty and back it up
    // (and write it) twice.
    #expect(fileCount(under: s.dir.appendingPathComponent("backups")) == 1)
}

/// The UI path: the prompt (here a stand-in for the NSAlert) answers through
/// `answerUnsavedPrompt`, the function the alert's completion handler calls.
@MainActor
@Test func promptAnswerFromUIRunsTheAction() async throws {
    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    var prompts = 0
    s.model.unsavedPromptPresenter = { [weak model = s.model] in
        prompts += 1
        model?.answerUnsavedPrompt(.save)
    }
    await s.model.requestOpenFolder(s.folderB)
    await waitUntil { s.names == ["other.flac"] }
    #expect(prompts == 1)
    #expect(s.names == ["other.flac"])
    #expect(s.titleOnDisk(s.edited) == "Unsaved")
    #expect(s.model.pendingUnsavedAction == nil)
}

/// Review I1: ⌘W, Don't Save, then ⌘Q at once must not ask again (and so can't save the
/// edits the user just declined).
@MainActor
@Test func dontSaveOnCloseThenQuitDoesNotAskAgain() async throws {
    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let log = FinishLog()
    log.attach(to: s.model)
    #expect(!s.model.requestCloseWindow())
    await s.model.resolveUnsavedPrompt(.discard)
    #expect(s.model.terminationDecision() == .now)
    #expect(log.prompts == 1)
    #expect(s.titleOnDisk(s.edited) != "Unsaved")
}

/// Review M4: a request that arrives while a prompt is pending doesn't replace it.
@MainActor
@Test func requestsWhilePromptPendingAreIgnored() async throws {
    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let log = FinishLog()
    log.attach(to: s.model)
    #expect(s.model.terminationDecision() == .later)
    await s.model.requestOpenFolder(s.folderB)
    await s.model.requestDrop([s.other])
    #expect(!s.model.requestCloseWindow())
    #expect(s.model.pendingUnsavedAction == .quit)
    #expect(s.names == ["edited.flac"])
    #expect(log.prompts == 1)
    await s.model.resolveUnsavedPrompt(.cancel)
    #expect(log.calls.map(\.action) == [.quit])

    // A Quit while another prompt is pending is cancelled at once; that prompt stays.
    await s.model.requestOpenFolder(s.folderB)
    #expect(s.model.terminationDecision() == .cancel)
    #expect(s.model.pendingUnsavedAction == .openFolder(s.folderB))
    #expect(log.prompts == 2)
}

/// Review M5: Quit during a save, with nothing else unsaved, waits for the save and then
/// quits without asking.
@MainActor
@Test func quitDuringSaveWaitsWithoutPrompt() async throws {
    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let log = FinishLog()
    log.attach(to: s.model)
    let save = Task { await s.model.saveChanges() }
    await waitUntil { s.model.saveInFlight != nil }
    try #require(s.model.saveInFlight != nil)
    #expect(s.model.terminationDecision() == .later)
    #expect(s.model.pendingUnsavedAction == nil)
    #expect(s.model.terminationDecision() == .cancel) // already waiting
    _ = await save.value
    await waitUntil { !log.calls.isEmpty }
    #expect(log.calls.map(\.proceed) == [true])
    #expect(log.prompts == 0)
    #expect(s.titleOnDisk(s.edited) == "Unsaved")
}

/// #94: Quit during a rename waits for the files to be moved, then quits without asking,
/// so no file is left under a temporary name and the batch isn't half done.
@MainActor
@Test func quitDuringRenameWaitsForIt() async throws {
    let s = try await GuardSetup.make(edit: false)
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let log = FinishLog()
    log.attach(to: s.model)
    let rename = Task { await s.model.performRename(pattern: "renamed") }
    await waitUntil { s.model.runningFileMove != nil }
    try #require(s.model.runningFileMove != nil)
    #expect(s.model.terminationDecision() == .later)
    #expect(s.model.statusText == "Quitting after the rename finishes.")
    #expect(s.model.terminationDecision() == .cancel) // already waiting
    await rename.value
    await waitUntil { !log.calls.isEmpty }
    #expect(log.calls.map(\.proceed) == [true])
    #expect(log.prompts == 0)
    #expect(FileManager.default.fileExists(
        atPath: s.edited.deletingLastPathComponent().appendingPathComponent("renamed.flac").path
    ))
}

/// #94: Quit during a restore waits for it, so no hidden restore file is left behind.
@MainActor
@Test func quitDuringRestoreWaitsForIt() async throws {
    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    await s.model.saveChanges()
    let target = try #require(s.model.restoreTarget)
    let backup = try #require(s.model.backups(for: target).first)
    let log = FinishLog()
    log.attach(to: s.model)
    let restore = Task { await s.model.restoreBackup(backup, to: target) }
    await waitUntil { s.model.runningFileMove != nil }
    try #require(s.model.runningFileMove != nil)
    #expect(s.model.terminationDecision() == .later)
    #expect(s.model.statusText == "Quitting after the restore finishes.")
    await restore.value
    await waitUntil { !log.calls.isEmpty }
    #expect(log.calls.map(\.proceed) == [true])
    #expect(s.titleOnDisk(s.edited) != "Unsaved") // the backup from before the save is back
    let hidden = try FileManager.default.contentsOfDirectory(
        atPath: s.edited.deletingLastPathComponent().path
    ).filter { $0.hasPrefix(".") }
    #expect(hidden.isEmpty)
}

/// Review M5: if the running save fails, the edits are still unsaved, so Quit asks.
@MainActor
@Test func quitDuringFailingSaveAsksAfterward() async throws {
    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let log = FinishLog()
    log.attach(to: s.model)
    try FileManager.default.removeItem(at: s.edited)
    let save = Task { await s.model.saveChanges() }
    await waitUntil { s.model.saveInFlight != nil }
    try #require(s.model.saveInFlight != nil)
    #expect(s.model.terminationDecision() == .later)
    _ = await save.value
    await waitUntil { s.model.pendingUnsavedAction != nil }
    #expect(s.model.pendingUnsavedAction == .quit)
    #expect(log.prompts == 1)
    #expect(log.calls.isEmpty)
}

/// Review M5: Quit during a Saved Edits panel run waits for it, then asks because the run
/// left unsaved changes.
@MainActor
@Test func quitDuringSavedEditRunAsksAfterItFinishes() async throws {
    let s = try await GuardSetup.make(edit: false)
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let folderA = s.edited.deletingLastPathComponent()
    try Harness.png.write(to: folderA.appendingPathComponent("cover.png"))
    s.model.actionGroupStore = ActionGroupStore(fileURL: s.dir.appendingPathComponent("g.json"))
    let log = FinishLog()
    log.attach(to: s.model)
    let group = ActionGroup(name: "Slow", actions: [
        .setValue(key: TagKey.title, value: "From Run"),
        .importCover(filename: "cover.png"),
    ])
    let run = Task { await s.model.runSavedEdit(group) }
    await waitUntil { s.model.isRunningSavedEdit }
    try #require(s.model.isRunningSavedEdit)
    #expect(s.model.terminationDecision() == .later)
    #expect(log.prompts == 0)
    await run.value
    await waitUntil { s.model.pendingUnsavedAction != nil }
    #expect(s.model.pendingUnsavedAction == .quit)
    #expect(log.prompts == 1)
}

/// Re-review N1: while Quit waits for a Saved Edits run, closing the window is refused
/// (no second prompt), the status bar says why nothing happened yet, and once the run ends
/// Quit asks on its own.
@MainActor
@Test func closeWhileQuitWaitsIsRefused() async throws {
    let s = try await GuardSetup.make(edit: false)
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let folderA = s.edited.deletingLastPathComponent()
    try Harness.png.write(to: folderA.appendingPathComponent("cover.png"))
    s.model.actionGroupStore = ActionGroupStore(fileURL: s.dir.appendingPathComponent("g.json"))
    let log = FinishLog()
    log.attach(to: s.model)
    let group = ActionGroup(name: "Slow", actions: [
        .setValue(key: TagKey.title, value: "From Run"),
        .importCover(filename: "cover.png"),
    ])
    let run = Task { await s.model.runSavedEdit(group) }
    await waitUntil { s.model.isRunningSavedEdit }
    try #require(s.model.isRunningSavedEdit)
    #expect(s.model.terminationDecision() == .later)
    #expect(s.model.statusText == "Quitting after the saved edit finishes.")
    #expect(!s.model.requestCloseWindow())
    #expect(s.model.pendingUnsavedAction == nil)
    #expect(log.prompts == 0)

    await run.value
    await waitUntil { s.model.pendingUnsavedAction != nil }
    #expect(s.model.pendingUnsavedAction == .quit)
    #expect(log.prompts == 1)
    #expect(s.model.statusText != "Quitting after the saved edit finishes.")
    await s.model.resolveUnsavedPrompt(.discard)
    #expect(log.calls.map(\.action) == [.quit])
    #expect(log.calls.map(\.proceed) == [true])
}

/// Re-review N2: Quit during a save names the save in the status bar, even though the
/// save itself shows "Loading…".
@MainActor
@Test func quitDuringSaveShowsWaitNotice() async throws {
    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let log = FinishLog()
    log.attach(to: s.model)
    let save = Task { await s.model.saveChanges() }
    await waitUntil { s.model.saveInFlight != nil }
    try #require(s.model.saveInFlight != nil)
    #expect(s.model.terminationDecision() == .later)
    #expect(s.model.statusText == "Quitting after the save finishes.")
    _ = await save.value
    await waitUntil { !log.calls.isEmpty }
    #expect(s.model.statusText != "Quitting after the save finishes.")
}

/// Don't Save lets a save that already started finish first, then drops only what is
/// left. Without the wait, the edits are dropped in memory while the save still writes
/// them, and the list no longer matches the files.
@MainActor
@Test func dontSaveWaitsForRunningSave() async throws {
    let s = try await GuardSetup.make()
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let log = FinishLog()
    log.attach(to: s.model)
    let save = Task { await s.model.saveChanges() }
    await waitUntil { s.model.saveInFlight != nil }
    try #require(s.model.saveInFlight != nil)
    #expect(!s.model.requestCloseWindow())
    await s.model.resolveUnsavedPrompt(.discard)
    _ = await save.value
    #expect(log.calls.map(\.proceed) == [true])
    #expect(s.titleOnDisk(s.edited) == "Unsaved")
    #expect(s.model.tracks.first?.tags.first(TagKey.title) == "Unsaved")
    #expect(!s.model.canSave)
}

/// #65: a name longer than macOS allows is left out of the rename with a clear reason
/// (instead of failing in the file system), and "Shorten long names" renames it to fit.
@MainActor
@Test func renameFlagsOrShortensANameOverTheLimit() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "book-02.mp3")
    let longTitle = String(repeating: "Chapter title ", count: 22) // 308 bytes
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]
    model.setField(TagKey.title, value: longTitle)
    await model.saveChanges()

    #expect(model.previewRename(pattern: "%title%").first?.nameTooLong == true)
    await model.performRename(pattern: "%title%")
    #expect(model.alert?.message.contains("name too long") == true)
    #expect(FileManager.default.fileExists(atPath: url.path)) // left in place

    model.alert = nil
    model.selection = [url]
    await model.performRename(pattern: "%title%", shortenLongNames: true)
    #expect(model.alert == nil)
    let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        .filter { $0.hasSuffix(".mp3") }
    #expect(names.count == 1)
    let name = try #require(names.first)
    #expect(name.hasPrefix("Chapter title Chapter title"))
    #expect(name.utf8.count <= 255)
}

/// #74: with several files selected, the model says when their covers differ or some
/// have none, counting staged changes and covers on disk.
@MainActor
@Test func coverMixReportsDifferentAndMissingCovers() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = try Harness.copy("sample.m4a", to: dir, named: "a.m4a")
    let b = try Harness.copy("sample.m4a", to: dir, named: "b.m4a")
    let c = try Harness.copy("sample.m4a", to: dir, named: "c.m4a")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([a, b, c])
    for url in [a, b, c] {
        model.selection = [url]
        model.removeCoverArt()
    }
    await model.saveChanges()

    // On disk: only a has a cover.
    model.selection = [a]
    model.setCover(Harness.png)
    await model.saveChanges()
    model.selection = [a, b, c]
    await model.refreshCoverPreview()
    #expect(model.displayedCover == Harness.png)
    #expect(model.coverMix == .someMissing)

    // Staged: b gets a different cover.
    let rep = try #require(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    ))
    let other = try #require(rep.representation(using: .png, properties: [:]))
    model.selection = [b]
    model.setCover(other)
    model.selection = [a, b, c]
    await model.refreshCoverPreview()
    #expect(model.coverMix == .differ)

    // One cover for all: no note.
    model.setCover(Harness.png)
    #expect(model.coverMix == nil)
    await model.refreshCoverPreview()
    #expect(model.coverMix == nil)

    // None selected has a cover: no note either.
    model.removeCoverArt()
    await model.refreshCoverPreview()
    #expect(model.coverMix == nil)

    // One file: no note.
    model.selection = [a]
    await model.refreshCoverPreview()
    #expect(model.coverMix == nil)
}

@MainActor private func firstTable(in view: NSView) -> NSTableView? {
    if let table = view as? NSTableView {
        return table
    }
    return view.subviews.lazy.compactMap { firstTable(in: $0) }.first
}

/// EDIT-03 (#53): after typing into a Track cell and pressing Return, the cell shows the
/// new value. Editing starts the way a click does (focusing the cell's text field), typed
/// one key at a time, in the real library window.
@MainActor
@Test func inlineTrackEditShowsNewValueAfterReturn() async throws {
    var found: NSWindow?
    for _ in 0 ..< 100 {
        found = LibraryWindowMarker.window
        if found != nil {
            break
        }
        try await Task.sleep(for: .milliseconds(100))
    }
    let window = try #require(found)
    let model = try #require((window.delegate as? LibraryWindowCloseGuard)?.model)
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let realBackups = model.backupStore
    model.backupStore = BackupStore(root: dir.appendingPathComponent("backups"))
    defer { model.backupStore = realBackups }
    let urls = try ["a", "b", "c"]
        .map { try Harness.copy("sample.m4a", to: dir, named: "\($0).m4a") }
    await model.loadFiles(urls)
    model.selectAllFiles()
    model.setField(TagKey.track, value: "1")
    await model.saveChanges()
    // The live window's model has the real settings: its backups must not reach them.
    #expect(model.backupStore.root.path.hasPrefix(dir.path))
    model.selection = [urls[0]]
    try await Task.sleep(for: .milliseconds(300))

    let content = try #require(window.contentView)
    let table = try #require(firstTable(in: content))
    let column = try #require(model.columns.firstIndex { $0.id == TagKey.track })
    func cellText() -> String? {
        (table.view(atColumn: column, row: 0, makeIfNecessary: false) as? NSTableCellView)?
            .textField?.stringValue
    }
    let field = try #require(
        (table.view(atColumn: column, row: 0, makeIfNecessary: true) as? NSTableCellView)?.textField
    )
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(field)
    try await Task.sleep(for: .milliseconds(200))
    let editor = try #require(window.firstResponder as? NSTextView)
    editor.selectAll(nil)
    for key in ["1", "2"] {
        editor.insertText(key, replacementRange: editor.selectedRange())
        try await Task.sleep(for: .milliseconds(150))
    }
    editor.insertNewline(nil)
    try await Task.sleep(for: .milliseconds(300))

    #expect(model.tracks.first { $0.url == urls[0] }?.tags.first(TagKey.track) == "12")
    #expect(cellText() == "12")
    await model.loadFiles([])
}

/// AG-05 (#28): Export writes a file that Import adds back as new saved edits; a taken
/// name gets " 2". A file that isn't saved edits is reported and changes nothing.
@MainActor
@Test func exportThenImportAddsSavedEditsWithUniqueNames() throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let model = Harness.model(backupIn: dir)
    model.actionGroupStore = ActionGroupStore(fileURL: dir.appendingPathComponent("groups.json"))
    let group = ActionGroup(name: "Clean", actions: [.setValue(key: "GENRE", value: "Rock")])
    model.upsertActionGroup(group)

    let file = dir.appendingPathComponent("Clean.json")
    model.exportActionGroup(group, to: file)
    #expect(model.alert == nil)
    let imported = model.importActionGroups(from: file)
    #expect(imported.count == 1)
    #expect(model.actionGroups.map(\.name) == ["Clean", "Clean 2"])
    #expect(model.actionGroups[1].id == imported[0])
    #expect(model.actionGroups[1].actions.map(\.action) == group.actions.map(\.action))
    #expect(ActionGroupStore(fileURL: dir.appendingPathComponent("groups.json")).load().count == 2)

    let bad = dir.appendingPathComponent("bad.json")
    try Data("not saved edits".utf8).write(to: bad)
    #expect(model.importActionGroups(from: bad).isEmpty)
    #expect(model.alert?.title == "Couldn't Import Saved Edits")
    #expect(model.actionGroups.count == 2)
}

/// #5 step 1: the "Backups to keep" setting persists and limits each file's backups.
@MainActor
@Test func backupsToKeepLimitsBackupsPerFile() async throws {
    let suite = "liner.tests.backups.backupsToKeepLimitsBackupsPerFile"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "a.mp3")
    let model = onboardingModel(defaults)
    #expect(model.backupsToKeep == LibraryModel.defaultBackupsToKeep)
    model.backupsToKeep = 1
    #expect(onboardingModel(defaults).backupsToKeep == 1) // persisted
    model.backupStore = BackupStore(root: dir.appendingPathComponent("backups"))

    await model.loadFiles([url], selectingAll: true)
    for title in ["One", "Two", "Three"] {
        model.setField(TagKey.title, value: title)
        await model.saveChanges()
    }
    let backups = model.backupStore.backups(for: url)
    #expect(backups.count == 1)
}

/// #5 step 2: restoring a backup puts the old tags back, reloads, and keeps the
/// replaced version as a new backup.
@MainActor
@Test func restoreBackupPutsOldTagsBack() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "a.mp3")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url], selectingAll: true)
    let original = model.tracks.first?.tags.first(TagKey.title)
    model.setField(TagKey.title, value: "Changed")
    await model.saveChanges()
    let target = try #require(model.restoreTarget)
    let backup = try #require(model.backups(for: target).first)

    model.setField(TagKey.title, value: "Unsaved")
    await model.restoreBackup(backup, to: target)
    #expect(model.alert?.title == "Save First") // unsaved edits block it
    model.alert = nil
    model.undo()

    let changes = try #require(await model.restoreChanges(restoring: backup, to: target))
    #expect(changes == [RestoreChange(field: "Title", now: "Changed", restored: original ?? "")])

    await model.restoreBackup(backup, to: target)
    #expect(model.alert == nil)
    #expect(model.tracks.first?.tags.first(TagKey.title) == original)
    #expect(model.backups(for: target).count == 2) // the "Changed" version was backed up
}

@Test func restoreChangesDescribeCoverAndMissingFields() {
    let now = TrackTags(fields: ["TITLE": ["A"], "ARTIST": ["X"]])
    let restored = TrackTags(fields: ["TITLE": ["A"], "ALBUM": ["B"]])
    let image = Data([1]), other = Data([2])
    #expect(LibraryModel.changes(from: now, image, to: restored, other) == [
        RestoreChange(field: "Album", now: "", restored: "B"),
        RestoreChange(field: "Artist", now: "X", restored: ""),
        RestoreChange(field: "Cover", now: "Image", restored: "Different image"),
    ])
    #expect(LibraryModel.changes(from: now, nil, to: now, image)
        == [RestoreChange(field: "Cover", now: "None", restored: "Image")])
    #expect(LibraryModel.changes(from: now, image, to: now, image).isEmpty)
}

// #85: backups can be turned off, and their folder chosen; both persist.
@MainActor
@Test func backupsCanBeTurnedOffOrMoved() async throws {
    let suite = "liner.tests.backupsettings.backupsCanBeTurnedOffOrMoved"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "a.mp3")
    let model = onboardingModel(defaults)
    #expect(model.backupsEnabled)
    #expect(model.backupFolder == nil)
    #expect(model.activeBackupStore.root == BackupStore.defaultRoot())

    let chosen = dir.appendingPathComponent("chosen", isDirectory: true)
    model.backupFolder = chosen
    #expect(model.activeBackupStore.root == chosen)
    await model.loadFiles([url], selectingAll: true)
    model.setField(TagKey.title, value: "One")
    await model.saveChanges()
    #expect(model.backups(for: url).count == 1)
    #expect(model.activeBackupStore.totalSize() > 0)

    model.backupsEnabled = false
    model.setField(TagKey.title, value: "Two")
    await model.saveChanges()
    #expect(model.backups(for: url).count == 1) // no new backup while off
    #expect(model.tracks.first?.tags.first(TagKey.title) == "Two") // the save still happened

    let reopened = onboardingModel(defaults)
    #expect(!reopened.backupsEnabled)
    #expect(reopened.backupFolder?.path == chosen.path)
    #expect(reopened.activeBackupStore.root.path == chosen.path)
    reopened.backupFolder = nil
    #expect(reopened.activeBackupStore.root == BackupStore.defaultRoot())
}

// #85: the "Delete backups older than" ages.
@Test func backupAgeCutoffs() {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    #expect(BackupAge.week.cutoff(from: now) == now.addingTimeInterval(-7 * 86400))
    #expect(BackupAge.year.cutoff(from: now) < BackupAge.threeMonths.cutoff(from: now))
    #expect(BackupAge.threeMonths.cutoff(from: now) < BackupAge.month.cutoff(from: now))
    #expect(BackupAge.any.cutoff(from: now) > now) // every backup, even one made just now
}

// MARK: Quick Actions on filenames and format patterns (#5, #7)

/// QA-01: Change Case on filenames renames on disk, keeps extensions, backs up each
/// original, and reloads the list from the new names.
@MainActor
@Test func filenameQuickActionRenamesWithBackups() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = try Harness.copy("sample.mp3", to: dir, named: "01 the first day.mp3")
    let b = try Harness.copy("sample.flac", to: dir, named: "02 the second day.flac")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([a, b])

    let titleCase: (String) -> String = { TextTransform.changeCase($0, to: .title) }
    #expect(model.previewFilenameEdit(titleCase).map(\.destinationName) ==
        ["01 The First Day.mp3", "02 The Second Day.flac"])
    await model.performFilenameEdit(titleCase)

    let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        .filter { $0.hasSuffix(".mp3") || $0.hasSuffix(".flac") }.sorted()
    #expect(names == ["01 The First Day.mp3", "02 The Second Day.flac"])
    #expect(model.tracks.map(\.fileName).sorted() == names)
    // One backup per original, as in Rename.
    let backups = FileManager.default.enumerator(
        at: dir.appendingPathComponent("backups"), includingPropertiesForKeys: nil
    )?.allObjects.compactMap { $0 as? URL }.filter { $0.lastPathComponent.contains(".bak") }
    #expect(backups?.count == 2)
}

/// Renaming reloads from disk, so it is refused while there are unsaved edits.
@MainActor
@Test func filenameQuickActionWaitsForSave() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = try Harness.copy("sample.mp3", to: dir, named: "song.mp3")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([a])
    model.selection = [a]
    model.applyFieldEdits([(url: a, key: TagKey.title, values: ["Changed"])])
    #expect(model.canSave)

    await model.performFilenameEdit { $0.uppercased() }
    #expect(FileManager.default.fileExists(atPath: a.path))
    #expect(model.alert?.title == "Save First")
}

/// AG-02: a Saved Edit's Set Value with %tokens% fills the value from each file's fields.
@MainActor
@Test func savedEditSetValuePatternSavesToDisk() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = try Harness.copy("sample.mp3", to: dir, named: "a.mp3")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([a])
    model.selection = [a]
    await model.runActionGroup(ActionGroup(name: "p", actions: [
        .setValue(key: TagKey.comment, value: "%artist% - %album%"),
    ]))
    await model.saveChanges()
    #expect(TagStore.read(url: a)?.tags.first(TagKey.comment) == "Test Artist - Test Album")
}

// MARK: Field choices (CST-01/02, #4) and subfolders (LIB-01, #6)

/// CST-02: standard Tag Panel fields can be hidden and shown again; custom fields can be
/// removed. Both survive a relaunch.
@MainActor
@Test func tagPanelFieldsCanBeHiddenAndRemoved() throws {
    let suite = "liner.tests.fields.tagPanelFieldsCanBeHiddenAndRemoved"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let model = onboardingModel(defaults)
    #expect(model.tagPanelFieldKeys == ColumnSpec.candidates.map(\.key))

    model.setTagPanelField(TagKey.comment, shown: false)
    model.addCustomField("narrator")
    model.addCustomField("mood")
    model.setTagPanelField("MOOD", shown: false) // removes an added field
    #expect(!model.tagPanelFieldKeys.contains(TagKey.comment))
    #expect(model.tagPanelFieldKeys.last == "NARRATOR")
    #expect(!model.customFieldKeys.contains("MOOD"))

    let reopened = onboardingModel(defaults)
    #expect(reopened.tagPanelFieldKeys == model.tagPanelFieldKeys)

    // Adding a hidden standard field by name shows it again.
    reopened.addCustomField("comment")
    #expect(reopened.isTagPanelFieldShown(TagKey.comment))
    #expect(!reopened.customFieldKeys.contains(TagKey.comment))
}

/// #47: adding a field reports what happened, so the Tag Panel can say a field already
/// exists (names are capitalized: "My=Key" and "MY=KEY" are the same) or was shown again.
@MainActor
@Test func addingAFieldReportsWhatHappened() throws {
    let suite = "liner.tests.addfield.addingAFieldReportsWhatHappened"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let model = onboardingModel(defaults)

    #expect(model.addCustomField("My=Key") == .added("MY=KEY"))
    #expect(model.addCustomField(" MY=KEY ") == .alreadyShown("MY=KEY"))
    #expect(model.customFieldKeys.filter { $0 == "MY=KEY" }.count == 1)

    #expect(model.addCustomField("title") == .alreadyShown(TagKey.title)) // standard, shown
    model.setTagPanelField(TagKey.comment, shown: false)
    #expect(model.addCustomField("Comment") == .shownAgain(TagKey.comment))
    #expect(model.addCustomField("   ") == .empty)
}

/// CST-01: a custom field can be a column, shows its values, and stays in the Columns
/// menu after it is removed from the Tag Panel, so the column can still be hidden.
@MainActor
@Test func customFieldCanBeAColumn() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "a.mp3")
    let model = Harness.model(backupIn: dir)
    model.addCustomField("narrator")
    #expect(model.columnFieldKeys.contains("NARRATOR"))

    await model.loadFiles([url], selectingAll: true)
    model.setField("NARRATOR", value: "Nora Reader")
    model.toggleColumn(key: "NARRATOR", title: "Narrator")
    let column = try #require(model.columns.first { $0.id == "NARRATOR" })
    #expect(column.displayTitle == "Narrator")
    #expect(try column.value(for: #require(model.visibleTracks.first)) == "Nora Reader")

    model.removeCustomField("NARRATOR")
    #expect(model.columnFieldKeys.contains("NARRATOR"))
    model.toggleColumn(key: "NARRATOR", title: "Narrator")
    #expect(!model.columnFieldKeys.contains("NARRATOR"))
}

/// LIB-01: with "Include subfolders" off, opening or dropping a folder takes only the
/// files directly inside it; the choice persists.
@MainActor
@Test func openingAFolderCanSkipSubfolders() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let top = try Harness.copy("sample.mp3", to: dir, named: "top.mp3")
    let sub = dir.appendingPathComponent("Disc 2")
    try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
    _ = try Harness.copy("sample.flac", to: sub, named: "inner.flac")
    let model = Harness.model(backupIn: dir)
    #expect(model.includesSubfolders)

    await model.openFolder(dir)
    #expect(model.tracks.count == 2)

    model.includesSubfolders = false
    await model.openFolder(dir)
    #expect(model.tracks.map(\.fileName) == [top.lastPathComponent])

    // A drop follows the same choice; a folder holding audio only in a subfolder is refused.
    await model.loadFiles([])
    await model.addDropped([dir])
    #expect(model.tracks.map(\.fileName) == ["top.mp3"])
    #expect(model.acceptsDrop([sub]))
    try FileManager.default.removeItem(at: top)
    #expect(!model.acceptsDrop([dir]))
}

/// The "Include subfolders" choice survives a relaunch.
@MainActor
@Test func includeSubfoldersPersists() throws {
    let suite = "liner.tests.subfolders.includeSubfoldersPersists"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let model = onboardingModel(defaults)
    #expect(model.includesSubfolders)
    model.includesSubfolders = false
    #expect(!onboardingModel(defaults).includesSubfolders)
}

// MARK: Saved rename patterns (REN-05, #10)

/// The Rename sheet starts from the last pattern used to rename, across launches; a rename
/// refused for unsaved edits doesn't count.
@MainActor
@Test func lastRenamePatternIsRemembered() async throws {
    let suite = "liner.tests.renamepattern.lastRenamePatternIsRemembered"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "a.mp3")
    let model = onboardingModel(defaults)
    model.backupStore = BackupStore(root: dir.appendingPathComponent("backups"))
    model.taggingMode = .music
    await model.loadFiles([url], selectingAll: true)

    await model.performRename(pattern: "%album% - %title%")
    #expect(model.renameStartPattern == "%album% - %title%")

    model.setField(TagKey.title, value: "Unsaved")
    await model.performRename(pattern: "%title% only")
    #expect(model.renameStartPattern == "%album% - %title%")

    #expect(onboardingModel(defaults).renameStartPattern == "%album% - %title%")
}

/// Patterns saved under a name: same name replaces, rename refuses blank or taken names,
/// delete removes; all kept across launches.
@MainActor
@Test func savedRenamePatterns() throws {
    let suite = "liner.tests.savedpatterns.savedRenamePatterns"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    let model = onboardingModel(defaults)

    model.saveRenamePattern(name: "By album", pattern: "%album%/%track% %title%")
    model.saveRenamePattern(name: "Short", pattern: "%title%")
    model.saveRenamePattern(name: " ", pattern: "%title%") // blank name: ignored
    model.saveRenamePattern(name: "by ALBUM", pattern: "%album% - %title%") // replaces
    #expect(model.savedRenamePatterns.map(\.name) == ["by ALBUM", "Short"])
    #expect(model.savedRenamePatterns.first?.pattern == "%album% - %title%")
    #expect(model.hasSavedRenamePattern(named: "short"))

    #expect(!model.renameSavedRenamePattern(at: 1, to: "By Album")) // taken
    #expect(!model.renameSavedRenamePattern(at: 1, to: "  ")) // blank
    #expect(model.renameSavedRenamePattern(at: 1, to: "Title only"))
    model.deleteSavedRenamePattern(at: 0)
    #expect(model.savedRenamePatterns == [SavedRenamePattern(
        name: "Title only",
        pattern: "%title%"
    )])

    #expect(onboardingModel(defaults).savedRenamePatterns == model.savedRenamePatterns)
}

/// #31: the reload after a rename puts back an edit typed while the rename ran (here the
/// file is moved by hand, then the model reloads the way `performRenames` does).
@MainActor
@Test func editTypedDuringRenameSurvivesTheReload() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let old = try Harness.copy("sample.flac", to: dir, named: "old.flac")
    let new = dir.appendingPathComponent("new.flac")

    let model = Harness.model(backupIn: dir)
    await model.loadFiles([old])
    model.selection = [old]
    try FileManager.default.moveItem(at: old, to: new)
    model.setField(TagKey.title, value: "Typed During Rename")
    await model.loadFiles([new], keepingEdits: [old.standardizedFileURL: new])

    #expect(model.isDirty(new))
    #expect(model.tracks.first?.tags.first(TagKey.title) == "Typed During Rename")
    await model.saveChanges()
    #expect(TagStore.read(url: new)?.tags.first(TagKey.title) == "Typed During Rename")
}

/// #31: a plain reload (Open Folder, Reload) still starts clean.
@MainActor
@Test func plainReloadDropsUnsavedEdits() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.flac", to: dir, named: "song.flac")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]
    model.setField(TagKey.title, value: "Dropped")
    await model.loadFiles([url])
    #expect(!model.hasUnsavedChanges)
}

/// #34: typing `\\` in a field saves separate values, and an unchanged multi-value field
/// committed again changes nothing.
@MainActor
@Test func doubleBackslashSavesSeparateValues() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.flac", to: dir, named: "song.flac")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]

    model.setField(TagKey.artist, value: "Alice\\\\Bob")
    await model.saveChanges()
    #expect(TagStore.read(url: url)?.tags.all(TagKey.artist) == ["Alice", "Bob"])

    await model.loadFiles([url])
    model.selection = [url]
    #expect(model.fieldState(TagKey.artist) == .uniform("Alice\\\\Bob"))
    model.notePendingFieldEdit(TagKey.artist, value: "Alice\\\\Bob")
    model.commitPendingFieldEdit()
    #expect(!model.hasUnsavedChanges)
}

/// #45: after a rename, Restore from Backup lists the backups made under the file's
/// earlier name too (the tag-edit backup and the one taken before the rename), also when
/// the rename moved the file into a new folder.
@MainActor
@Test(arguments: ["%title%", "%artist%/%title%"])
func restoreListsBackupsFromBeforeARename(pattern: String) async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.mp3", to: dir, named: "old.mp3")

    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url])
    model.selection = [url]
    model.setField("TITLE", value: "New Name")
    model.setField("ARTIST", value: "Band")
    #expect(await model.saveChanges()) // backup 1, under old.mp3
    #expect(model.backups(for: url).count == 1)

    await model.performRename(pattern: pattern) // backup 2, under old.mp3
    let renamed = pattern == "%title%"
        ? dir.appendingPathComponent("New Name.mp3")
        : dir.appendingPathComponent("Band/New Name.mp3")
    #expect(FileManager.default.fileExists(atPath: renamed.path))
    #expect(model.backups(for: renamed).count == 2)
}

/// #52: a value with a line break, a tab and a direction mark is shown whole, with symbols,
/// in the list and the Tag Panel; editing another field leaves it unchanged, and editing
/// the shown text keeps the characters it stands for.
@MainActor
@Test func invisibleCharactersAreShownAndKept() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = try Harness.copy("sample.flac", to: dir, named: "a.flac")
    let raw = "Line one\nLine two\tTab\u{202E}3pm"

    try TagWriter.update(path: url.path, backup: nil) { $0.setValues([raw], forKey: TagKey.title) }

    let model = Harness.model(backupIn: dir)
    await model.loadFiles([url], selectingAll: true)
    let shown = "Line one⏎Line two⇥Tab⟨RLO⟩3pm"
    #expect(model.fieldState(TagKey.title).uniformValue == shown) // Tag Panel
    let column = try #require(ColumnSpec.defaults.first { $0.id == TagKey.title })
    #expect(try column.value(for: #require(model.visibleTracks.first)) == shown) // list

    // Typing the shown text back unchanged is no edit.
    model.notePendingFieldEdit(TagKey.title, value: shown)
    #expect(model.pendingFieldEdit == nil)

    // Editing another field leaves the title as it was.
    model.setField(TagKey.album, value: "Album")
    #expect(await model.saveChanges())
    #expect(TagStore.read(url: url)?.tags.first(TagKey.title) == raw)

    // Editing the shown title keeps the characters the symbols stand for.
    model.setField(TagKey.title, value: shown + " (edit)")
    #expect(await model.saveChanges())
    #expect(TagStore.read(url: url)?.tags.first(TagKey.title) == raw + " (edit)")
}

/// The version online sources see in the `User-Agent` is the app's own version.
@Test func userAgentVersionMatchesTheApp() {
    let appVersion = Bundle.main
        .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    #expect(appVersion == MetaCore.version)
}

/// The app carries its licence (GPL-3.0) and TagLib's LGPL notice.
@Test func appBundlesItsLicenceTexts() throws {
    let licence = try #require(Bundle.main.url(forResource: "LICENSE", withExtension: nil))
    #expect(try String(contentsOf: licence, encoding: .utf8).contains("GNU GENERAL PUBLIC LICENSE"))
    let notices = try #require(Bundle.main.url(
        forResource: "THIRD-PARTY-NOTICES",
        withExtension: "txt"
    ))
    #expect(try String(contentsOf: notices, encoding: .utf8)
        .contains("GNU LESSER GENERAL PUBLIC LICENSE"))
}

// MARK: - #99 smaller gaps

/// A Saved Edit whose cover step reads a file, so the run is still going when checked.
@MainActor
private func slowSavedEdit(_ s: GuardSetup) throws -> ActionGroup {
    try Harness.png
        .write(to: s.edited.deletingLastPathComponent().appendingPathComponent("cover.png"))
    s.model.actionGroupStore = ActionGroupStore(fileURL: s.dir.appendingPathComponent("g.json"))
    return ActionGroup(name: "Slow", actions: [
        .setValue(key: TagKey.title, value: "From Run"),
        .importCover(filename: "cover.png"),
    ])
}

/// #99: a Saved Edit run from the menus or toolbar is tracked like a panel run, so
/// Quit, Save and Don't Save wait for its cover step.
@MainActor
@Test func menuRunOfASavedEditIsTracked() async throws {
    let s = try await GuardSetup.make(edit: false)
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let group = try slowSavedEdit(s)
    let run = Task { await s.model.requestRun(group) }
    await waitUntil { s.model.isRunningSavedEdit }
    #expect(s.model.isRunningSavedEdit)
    await run.value
    #expect(!s.model.isRunningSavedEdit)
}

/// #99: the run-on-all prompt's Run is tracked too.
@MainActor
@Test func wholeListRunAfterTheQuestionIsTracked() async throws {
    let s = try await GuardSetup.make(edit: false)
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let group = try slowSavedEdit(s)
    s.model.selection = []
    await s.model.requestRun(group)
    #expect(s.model.pendingWholeListRun?.id == group.id)
    let run = Task { await s.model.confirmWholeListRun() }
    await waitUntil { s.model.isRunningSavedEdit }
    #expect(s.model.isRunningSavedEdit)
    await run.value
    #expect(s.model.pendingWholeListRun == nil)
    #expect(TagStore.readCover(url: s.edited) == nil) // staged, not saved
    #expect(s.model.canSave)
}

/// #99: while a Saved Edit runs, Reload, Open Folder and drops wait (the list is busy),
/// and Save waits for the run, so its cover is saved with the rest.
@MainActor
@Test func aRunningSavedEditKeepsTheListBusyAndSaveWaits() async throws {
    let s = try await GuardSetup.make(edit: false)
    defer { try? FileManager.default.removeItem(at: s.dir) }
    let group = try slowSavedEdit(s)
    let run = Task { await s.model.runSavedEdit(group) }
    await waitUntil { s.model.isRunningSavedEdit }
    try #require(s.model.isRunningSavedEdit)
    #expect(s.model.isBusy)
    #expect(!s.model.canAcceptDrop([s.other]))
    let saved = await s.model.saveChanges()
    #expect(saved)
    await run.value
    #expect(!s.model.canSave)
    #expect(s.titleOnDisk(s.edited) == "From Run")
    #expect(TagStore.readCover(url: s.edited) != nil)
}

/// #99: a tool panel can't apply while Restore from Backup is open; a filename Quick
/// Action would rename the file the restore is about to write.
@MainActor
@Test func toolPanelsWaitWhileRestoreIsOpen() async throws {
    let s = try await GuardSetup.make(edit: false)
    defer { try? FileManager.default.removeItem(at: s.dir) }
    s.model.activeSheet = .restoreBackup
    #expect(s.model.toolApplyBlockReason() == "Close Restore from Backup first.")
}

/// #99: with nothing selected, actions reach only the files the filter shows, as the
/// filter promises, and the scope label says so.
@MainActor
@Test func withNothingSelectedActionsSkipFilesTheFilterHides() async throws {
    let dir = try Harness.tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let urls = try ["a.flac", "b.flac", "c.flac"].map {
        try Harness.copy("sample.flac", to: dir, named: $0)
    }
    let model = Harness.model(backupIn: dir)
    await model.loadFiles(urls, selectingAll: true)
    let byName = Dictionary(uniqueKeysWithValues: model.tracks.map { (
        $0.url.lastPathComponent,
        $0.url
    ) })
    let a = try #require(byName["a.flac"]), b = try #require(byName["b.flac"]),
        c = try #require(byName["c.flac"])
    model.setField(TagKey.title, value: "Alpha One", targets: [a])
    model.setField(TagKey.title, value: "Alpha Two", targets: [b])
    model.setField(TagKey.title, value: "Beta", targets: [c])
    model.selection = []
    model.filterText = "Alpha"
    #expect(Set(model.actionTargets.map(\.url)) == [a, b])
    #expect(model.targetScopeLabel(model.actionTargets.count) == "all 2 shown files")
    model.filterText = ""
    #expect(model.actionTargets.count == 3)
    #expect(model.targetScopeLabel(model.actionTargets.count) == "all 3 files")
}

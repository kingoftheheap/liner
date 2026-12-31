import AudioSplit
import Foundation
import MetaCore
import TagKit
import TagSources
import Testing
@testable import Liner

/// Split by chapters through the app's model (SPL-01..06, #61), on the generated book in
/// Fixtures/split: 4 files whose ends don't match the 4 chapters.
@MainActor @Suite(.serialized) struct SplitChaptersTests {
    private struct Setup {
        let dir: URL
        let files: [URL]
        let model: LibraryModel
        let release: SourceRelease
        let plan: MatchPlan
    }

    private func setUp(_ kind: String, titles: [String] = ["Opening", "One", "Two", "Three"])
        async throws -> Setup
    {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("liner-split-\(UUID().uuidString)")
        let holding = dir.appendingPathComponent("Originals")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try fm.copyItem(
            at: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("../Fixtures/split/\(kind)").standardizedFileURL,
            to: holding
        )
        let files = try fm.contentsOfDirectory(at: holding, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("Part") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for (index, url) in files.enumerated() {
            try TagWriter.update(path: url.path, backup: nil) { file in
                file.setValues(["Part \(index + 1)"], forKey: TagKey.title)
                file.setValues(["\(index + 1)/4"], forKey: TagKey.track)
                file.setValues(["1"], forKey: TagKey.disc)
                file.setValues(["Fiction"], forKey: TagKey.genre)
                file.setValues(["Kept"], forKey: TagKey.artist)
                file.setValues(["-3 dB"], forKey: "REPLAYGAIN_TRACK_GAIN")
            }
        }
        let model = LibraryModel()
        let defaults = try #require(UserDefaults(suiteName: "liner.tests.split"))
        defaults.removePersistentDomain(forName: "liner.tests.split")
        model.sourceDefaults = defaults
        model.backupStore = BackupStore(root: dir.appendingPathComponent("backups"))
        await model.openFolder(holding)
        let lengths = [3000, 14000, 5000, 8000]
        let release = SourceRelease(
            id: "x", title: "Test Book", artist: "Test Author", date: "2026-01-02",
            tracks: zip(titles, lengths).enumerated().map {
                SourceTrack(position: $0.offset + 1, title: $0.element.0, artist: nil,
                            discNumber: 1, durationMs: $0.element.1)
            },
            coverArtAvailable: false, narrators: ["Test Narrator"], isAudiobook: true
        )
        return Setup(dir: dir, files: files, model: model, release: release,
                     plan: ReleaseMatcher.plan(release: release, files: model.actionTargets))
    }

    @Test(arguments: [("mono", "mp3"), ("stereo", "m4b")])
    func newFilesAreTaggedAndOpened(kind: String, ext: String) async throws {
        let s = try await setUp(kind, titles: ["Opening", "One", "", "Three"])
        defer { try? FileManager.default.removeItem(at: s.dir) }
        let before = try s.files.map { try Data(contentsOf: $0) }
        #expect(LibraryModel.canSplit(s.release, plan: s.plan))
        let split = try await s.model.planSplit(s.release, files: s.plan.orderedFiles) { _ in }
        let folder = LibraryModel.splitFolder(for: s.release, files: s.plan.orderedFiles)
        var fields = LibraryModel.ReleaseFieldOptions()
        fields.artist = false // an unticked field keeps the original's value
        try await s.model.performSplit(split, release: s.release, fields: fields,
                                       cover: TestImage.png, folder: folder) { _ in }

        let tracks = s.model.tracks.sorted { $0.fileName < $1.fileName }
        #expect(folder.lastPathComponent == "Test Book – Chapters")
        #expect(tracks.map(\.fileName)
            == ["01 Opening.\(ext)", "02 One.\(ext)", "03.\(ext)", "04 Three.\(ext)"])
        #expect(tracks.map { $0.tags.first(TagKey.title) } == ["Opening", "One", nil, "Three"])
        #expect(tracks.map { $0.tags.first(TagKey.track) } == ["1", "2", "3", "4"])
        for track in tracks {
            #expect(track.tags.first(TagKey.album) == "Test Book")
            #expect(track.tags.first(TagKey.artist) == "Kept")
            #expect(track.tags.first(TagKey.composer) == "Test Narrator")
            #expect(track.tags.first(TagKey.genre) == "Fiction")
            #expect(track.tags.first(TagKey.disc) == nil)
            #expect(track.tags.first("REPLAYGAIN_TRACK_GAIN") == nil)
            #expect(TagStore.readCover(url: track.url)?.data == TestImage.png)
        }
        #expect(!s.model.canSave)
        #expect(s.model.completedGuideSteps.isSuperset(of: [.getTags, .save]))
        #expect(try s.files.map { try Data(contentsOf: $0) } == before)
        // Now one file per chapter, so a split is no longer offered.
        let again = ReleaseMatcher.plan(release: s.release, files: s.model.actionTargets)
        #expect(!LibraryModel.canSplit(s.release, plan: again))
    }

    @Test func unsavedEditsAndAnUnclearOrderAreRefused() async throws {
        let s = try await setUp("mono")
        defer { try? FileManager.default.removeItem(at: s.dir) }
        await #expect(throws: SplitRefusal.orderUnclear) {
            _ = try await s.model.planSplit(s.release, files: s.files.reversed()) { _ in }
        }
        s.model.setField(TagKey.genre, value: "Other")
        await #expect(throws: SplitRefusal.unsavedEdits) {
            _ = try await s.model.planSplit(s.release, files: s.files) { _ in }
        }
    }

    @Test func theOrderIsKnownFromTrackTags() async throws {
        let s = try await setUp("mono")
        defer { try? FileManager.default.removeItem(at: s.dir) }
        // Random names, as in a folder whose files were renamed.
        let names = ["kuoemkqv", "ceqlsmek", "oisxtjbn", "rksufdkj"]
        let renamed = zip(s.files, names).map { file, name in
            file.deletingLastPathComponent().appendingPathComponent("\(name).mp3")
        }
        for (old, new) in zip(s.files, renamed) {
            try FileManager.default.moveItem(at: old, to: new)
        }
        await s.model.openFolder(renamed[0].deletingLastPathComponent())
        let tagged = ReleaseMatcher.plan(release: s.release, files: s.model.actionTargets)
        #expect(tagged.orderedFiles.map(\.lastPathComponent) == names.map { "\($0).mp3" })
        #expect(s.model.fileOrderIsKnown(tagged.orderedFiles))

        for url in renamed {
            try TagWriter.update(path: url.path, backup: nil) { file in
                file.setValues([], forKey: TagKey.track)
            }
        }
        await s.model.openFolder(renamed[0].deletingLastPathComponent())
        let untagged = ReleaseMatcher.plan(release: s.release, files: s.model.actionTargets)
        #expect(untagged.orderedFiles.map(\.lastPathComponent) == names.sorted()
            .map { "\($0).mp3" })
        #expect(!s.model.fileOrderIsKnown(untagged.orderedFiles))
    }

    /// Renames the parts to random names (parts 1, 3, 4, 2 in name order) and clears Track.
    private func scramble(_ s: Setup,
                          names: [String] = ["kuoemkqv", "ceqlsmek", "oisxtjbn", "rksufdkj"])
        async throws -> [URL]
    {
        let parts = [2, 0, 3, 1]
        var renamed = [URL](repeating: s.files[0], count: 4)
        for (name, part) in zip(names, parts) {
            let folder = s.files[part].deletingLastPathComponent()
            let new = folder.appendingPathComponent("\(name).mp3")
            try FileManager.default.moveItem(at: s.files[part], to: new)
            try TagWriter.update(path: new.path, backup: nil) { file in
                file.setValues([], forKey: TagKey.track)
            }
            renamed[part] = new
        }
        await s.model.openFolder(renamed[0].deletingLastPathComponent())
        return renamed
    }

    @Test func scrambledPartsGetASuggestedOrder() async throws {
        let s = try await setUp("mono")
        defer { try? FileManager.default.removeItem(at: s.dir) }
        let inOrder = try await scramble(s)
        let files = ReleaseMatcher.plan(release: s.release, files: s.model.actionTargets)
            .orderedFiles
        #expect(!s.model.fileOrderIsKnown(files))
        let suggested = try await s.model.suggestSplitOrder(s.release, files: files) { _ in }
        #expect(suggested?.files.map(\.lastPathComponent) == inOrder.map(\.lastPathComponent))
        let order = try #require(suggested?.files)
        let plan = try await s.model.planSplit(s.release, files: order) { _ in }
        #expect(plan.parts.count == 4)
    }

    @Test func aKnownOrderGetsNoSuggestion() async throws {
        let s = try await setUp("mono")
        defer { try? FileManager.default.removeItem(at: s.dir) }
        let suggested = try await s.model.suggestSplitOrder(s.release, files: s.files) { _ in }
        #expect(suggested == nil)
    }

    @Test func unsavedEditsRefuseTheSuggestion() async throws {
        let s = try await setUp("mono")
        defer { try? FileManager.default.removeItem(at: s.dir) }
        _ = try await scramble(s)
        let files = ReleaseMatcher.plan(release: s.release, files: s.model.actionTargets)
            .orderedFiles
        s.model.setField(TagKey.title, value: "Changed", targets: [files[0]])
        #expect(s.model.canSave)
        await #expect(throws: SplitRefusal.unsavedEdits) {
            _ = try await s.model.suggestSplitOrder(s.release, files: files) { _ in }
        }
    }

    @Test func namesEndingInDifferentNumbersGetNoSuggestion() async throws {
        let s = try await setUp("mono")
        defer { try? FileManager.default.removeItem(at: s.dir) }
        let renamed = try await scramble(s, names: ["a3", "b1", "c4", "d2"])
        let scrambled = Array(renamed.reversed()) // 4, 3, 2, 1 by their numbers
        let suggested = try await s.model.suggestSplitOrder(s.release, files: scrambled) { _ in }
        #expect(suggested == nil)
    }

    /// Unique numbers that don't count ("x4821") give no order, so they neither refuse the
    /// split nor stop the suggestion (#98).
    @Test func namesEndingInNumbersThatDontCountCanBeSplit() async throws {
        let s = try await setUp("mono")
        defer { try? FileManager.default.removeItem(at: s.dir) }
        let inOrder = try await scramble(s, names: ["x4821", "x1937", "x7302", "x5550"])
        let files = ReleaseMatcher.plan(release: s.release, files: s.model.actionTargets)
            .orderedFiles
        #expect(!s.model.fileOrderIsKnown(files))
        let suggested = try await s.model.suggestSplitOrder(s.release, files: files) { _ in }
        #expect(suggested?.files.map(\.lastPathComponent) == inOrder.map(\.lastPathComponent))
        let plan = try await s.model.planSplit(s.release, files: inOrder.reversed()) { _ in }
        #expect(plan.parts.count == 4)
    }

    /// With no order from tags or names, the split screen lists the files by name, as it says,
    /// not in the order the length match left them (#98).
    @Test func anUnknownOrderIsSortedByName() async throws {
        let s = try await setUp("mono")
        defer { try? FileManager.default.removeItem(at: s.dir) }
        let renamed = try await scramble(s, names: ["b10", "b2x", "a", "b9"])
        #expect(s.model.splitOrder(renamed).map(\.lastPathComponent)
            == ["a.mp3", "b2x.mp3", "b9.mp3", "b10.mp3"])
        // Track tags give the order, so it is kept.
        for (index, url) in renamed.enumerated() {
            try TagWriter.update(path: url.path, backup: nil) { file in
                file.setValues(["\(index + 1)"], forKey: TagKey.track)
            }
        }
        await s.model.openFolder(renamed[0].deletingLastPathComponent())
        let loaded = try renamed.map { file in
            try #require(s.model.tracks.first { $0.fileName == file.lastPathComponent }).url
        }
        #expect(s.model.splitOrder(loaded) == loaded)
    }

    /// Tags that describe the original recording, not the book, aren't copied onto every new
    /// file (#98).
    @Test func perRecordingTagsAreNotCopied() {
        var tags = TrackTags()
        for key in ["ALBUM", "GENRE", "TITLESORT", "SUBTITLE", "DISCSUBTITLE", "LYRICS",
                    "LYRICS:ENG", "ISRC", "MUSICBRAINZ_TRACKID", "MUSICBRAINZ_RELEASETRACKID",
                    "ACOUSTID_ID", "ACOUSTID_FINGERPRINT"]
        {
            tags.setValues(["v"], forKey: key)
        }
        #expect(Set(LibraryModel.tagsKept(tags).fields.keys) == ["ALBUM", "GENRE"])
    }

    @Test func moreThanEightFilesGetNoSuggestion() async throws {
        let s = try await setUp("mono")
        defer { try? FileManager.default.removeItem(at: s.dir) }
        let renamed = try await scramble(s)
        let folder = renamed[0].deletingLastPathComponent()
        let nine = renamed + (0 ..< 5).map { folder.appendingPathComponent("missing\($0).mp3") }
        let suggested = try await s.model.suggestSplitOrder(s.release, files: nine) { _ in }
        #expect(suggested == nil)
    }

    @Test func splitIsOfferedOnlyForAudiobooksWithChapterLengths() async throws {
        let s = try await setUp("mono")
        defer { try? FileManager.default.removeItem(at: s.dir) }
        func release(isAudiobook: Bool, lengths: Bool) -> SourceRelease {
            SourceRelease(
                id: "x", title: "T", artist: "A", date: nil,
                tracks: s.release.tracks.map {
                    SourceTrack(position: $0.position, title: $0.title, artist: nil, discNumber: 1,
                                durationMs: lengths ? $0.durationMs : nil)
                },
                coverArtAvailable: false, isAudiobook: isAudiobook
            )
        }
        #expect(LibraryModel.canSplit(release(isAudiobook: true, lengths: true), plan: s.plan))
        #expect(!LibraryModel.canSplit(release(isAudiobook: false, lengths: true), plan: s.plan))
        #expect(!LibraryModel.canSplit(release(isAudiobook: true, lengths: false), plan: s.plan))
    }

    @Test func quittingDuringASplitStopsItAndCleansUp() async throws {
        let s = try await setUp("mono")
        defer { try? FileManager.default.removeItem(at: s.dir) }
        let split = try await s.model.planSplit(s.release, files: s.files) { _ in }
        let folder = LibraryModel.splitFolder(for: s.release, files: s.files)
        let work = Task {
            try await s.model.performSplit(split, release: s.release, fields: .init(), cover: nil,
                                           folder: folder)
            { _ in
                // Hold the split after its first file until Quit has cancelled it.
                let limit = Date().addingTimeInterval(10)
                while !Task.isCancelled, Date() < limit { usleep(1000) }
            }
        }
        while s.model.runningSplit == nil { await Task.yield() }
        #expect(s.model.terminationDecision() == .later)
        #expect(s.model.statusText == "Stopping the split, then quitting.")
        await #expect(throws: CancellationError.self) { try await work.value }
        let left = try FileManager.default.contentsOfDirectory(atPath: s.dir.path)
        #expect(Set(left).subtracting(["backups"]) == ["Originals"])
    }
}

/// 1x1 PNG.
private enum TestImage {
    static let png =
        Data(
            base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
        ) ??
        Data()
}

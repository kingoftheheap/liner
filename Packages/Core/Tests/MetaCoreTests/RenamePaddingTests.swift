import Foundation
import Testing
@testable import MetaCore

private func track(_ path: String, _ fields: [String: [String]]) -> LoadedTrack {
    LoadedTrack(url: URL(fileURLWithPath: path), tags: TrackTags(fields: fields))
}

@Test func plannerPadsTrackToBatchWidth() {
    func files(_ n: Int) -> [LoadedTrack] {
        (1 ... n).map { track("/b/f\($0).mp3", ["TRACKNUMBER": ["\($0)"], "TITLE": ["T"]]) }
    }
    #expect(RenamePlanner.plan(files(9), pattern: RenamePattern("%track%")).first?.destination.lastPathComponent == "01.mp3")
    #expect(RenamePlanner.plan(files(27), pattern: RenamePattern("%track%")).last?.destination.lastPathComponent == "27.mp3")
    #expect(RenamePlanner.plan(files(100), pattern: RenamePattern("%track%")).first?.destination.lastPathComponent == "001.mp3")
}

@Test func trackSlashTotalUsesNumberPart() {
    #expect(RenamePattern("%track%").render(tags: TrackTags(fields: ["TRACKNUMBER": ["8/27"]]), trackWidth: 2) == "08")
}

@Test func paddingIgnoresMissingAndNonNumericTracks() {
    let ts = [track("/b/a.mp3", ["TRACKNUMBER": ["A1"]]), track("/b/b.mp3", [:]), track("/b/c.mp3", ["TRACKNUMBER": ["3"]])]
    #expect(RenamePlanner.trackWidth(for: ts) == 2)
    #expect(RenamePattern("%track%").render(tags: ts[0].tags, trackWidth: 2) == "A1")
    #expect(RenamePattern("x%track%").render(tags: ts[1].tags, trackWidth: 2) == "x")
}

@Test func colonSpaceBecomesDash() {
    let tags = TrackTags(fields: ["TITLE": ["Introduction: Getting Started"], "ALBUM": ["A:B"]])
    #expect(RenamePattern("%title%").render(tags: tags) == "Introduction - Getting Started")
    #expect(RenamePattern("%album%").render(tags: tags) == "A_B")
}

@Test func chapterTitleConvertsLeadingNumber() {
    func r(_ t: String) -> String {
        RenamePattern("%chaptertitle%").render(tags: TrackTags(fields: ["TITLE": [t]]))
    }
    #expect(r("1. The First Day") == "Chapter 1 - The First Day")
    #expect(r("12. Free from the Inside") == "Chapter 12 - Free from the Inside")
    #expect(r("Prologue") == "Prologue")
    #expect(r("Part One: Early Years") == "Part One - Early Years")
    #expect(RenamePattern("%title%").render(tags: TrackTags(fields: ["TITLE": ["1. The First Day"]])) == "1. The First Day")
}

@Test func chapterTitleLeavesBareNumberAlone() {
    #expect(RenamePattern("%chaptertitle%").render(tags: TrackTags(fields: ["TITLE": ["3."]])) == "3.")
}

@Test func audiobookPresetOnSampleTitles() {
    let ts = [("1", "Opening Credits"), ("8", "1. The First Day"), ("27", "Credits")].map {
        track("/b/x-\($0.0).mp3", ["TRACKNUMBER": [$0.0], "TITLE": [$0.1]])
    }
    let names = RenamePlanner.plan(ts, pattern: RenamePattern("%track%. %chaptertitle%")).map(\.destination.lastPathComponent)
    #expect(names == ["01. Opening Credits.mp3", "08. Chapter 1 - The First Day.mp3", "27. Credits.mp3"])
}

@Test func audiobookPresetWithoutTrackHasNoLeadingDot() {
    let ts = [track("/b/x.mp3", ["TITLE": ["Opening Credits"]])]
    let names = RenamePlanner.plan(ts, pattern: RenamePattern("%track%. %chaptertitle%")).map(\.destination.lastPathComponent)
    #expect(names == ["Opening Credits.mp3"])
}

@Test func emptyFolderComponentIsDropped() {
    let ts = [track("/b/x.mp3", ["TITLE": ["Title"]])]
    let dest = RenamePlanner.plan(ts, pattern: RenamePattern("%album%/%track%. %title%")).first?.destination.path
    #expect(dest == "/b/Title.mp3")
}

@Test func paddingWidthIsPerFolder() {
    let a = (1 ... 9).map { track("/a/f\($0).mp3", ["TRACKNUMBER": ["\($0)"]]) }
    let b = (1 ... 120).map { track("/b/f\($0).mp3", ["TRACKNUMBER": ["\($0)"]]) }
    let names = RenamePlanner.plan(a + b, pattern: RenamePattern("%track%")).map(\.destination.lastPathComponent)
    #expect(names.first == "01.mp3")
    #expect(names[8] == "09.mp3")
    #expect(names[9] == "001.mp3")
    #expect(names.last == "120.mp3")
}

@Test func paddingUsesNumericValueNotStringLength() {
    let ts = (1 ... 9).map { track("/b/f\($0).mp3", ["TRACKNUMBER": [$0 == 1 ? "001" : "\($0)"]]) }
    #expect(RenamePlanner.trackWidth(for: ts) == 2)
    #expect(RenamePlanner.plan(ts, pattern: RenamePattern("%track%")).first?.destination.lastPathComponent == "01.mp3")
}

// MARK: Bounded width and APFS-style collisions (#33 QA)

private func renameTempDir() throws -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("rename-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

private func touch(_ url: URL) throws {
    try "x".write(to: url, atomically: true, encoding: .utf8)
}

@Test func hugeTrackValueDoesNotWidenOtherFiles() throws {
    let d = try renameTempDir(); defer { try? FileManager.default.removeItem(at: d) }
    let a = d.appendingPathComponent("a.mp3"), b = d.appendingPathComponent("b.mp3")
    try touch(a); try touch(b)
    let tracks = [
        LoadedTrack(url: a, tags: TrackTags(fields: ["TRACKNUMBER": [String(repeating: "9", count: 300)], "TITLE": ["Big"]])),
        LoadedTrack(url: b, tags: TrackTags(fields: ["TRACKNUMBER": ["1"], "TITLE": ["One"]])),
    ]
    #expect(RenamePlanner.trackWidth(for: tracks) == 2)
    let plan = RenamePlanner.plan(tracks, pattern: RenamePattern("%track%. %title%"))
    #expect(plan[1].destination.lastPathComponent == "01. One.mp3")
    let result = RenameExecutor.execute([plan[1]], backup: nil)
    #expect(result.failures.isEmpty && result.moved.count == 1)
}

@Test func fourDigitTrackStillWidens() {
    let ts = [track("/b/a.mp3", ["TRACKNUMBER": ["1000"]]), track("/b/b.mp3", ["TRACKNUMBER": ["12345"]])]
    #expect(RenamePlanner.trackWidth(for: ts) == 4)
}

@Test func caseOnlyDifferingTitlesCollide() throws {
    let d = try renameTempDir(); defer { try? FileManager.default.removeItem(at: d) }
    let a = d.appendingPathComponent("a.mp3"), b = d.appendingPathComponent("b.mp3")
    try touch(a); try touch(b)
    let tracks = [
        LoadedTrack(url: a, tags: TrackTags(fields: ["TITLE": ["Intro"]])),
        LoadedTrack(url: b, tags: TrackTags(fields: ["TITLE": ["intro"]])),
    ]
    let plan = RenamePlanner.plan(tracks, pattern: RenamePattern("%title%"))
    #expect(plan.map(\.destinationName) == ["Intro.mp3", "intro (1).mp3"])
    for p in plan {
        let result = RenameExecutor.execute([p], backup: nil)
        #expect(result.failures.isEmpty && result.moved.count == 1)
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: d.path).count == 2)
}

@Test func caseOnlyRenameOfSameFileIsNotACollision() throws {
    let d = try renameTempDir(); defer { try? FileManager.default.removeItem(at: d) }
    let a = d.appendingPathComponent("my song.mp3")
    try touch(a)
    let t = LoadedTrack(url: a, tags: TrackTags(fields: ["TITLE": ["My Song"]]))
    let plan = RenamePlanner.plan([t], pattern: RenamePattern("%title%"))
    #expect(plan[0].destination.lastPathComponent == "My Song.mp3")
    #expect(plan[0].changes)
    let result = RenameExecutor.execute([plan[0]], backup: nil)
    #expect(result.failures.isEmpty && result.moved.count == 1)
    #expect(try FileManager.default.contentsOfDirectory(atPath: d.path) == ["My Song.mp3"])
}

@Test func trackTitlePresetRenamesOddlyNamedFiles() {
    let preset = RenamePattern.presets.first { $0.name == "Track. Title" }
    #expect(preset?.pattern == "%track%. %title%")
    let ts = [
        track("/b/track 01.mp3", ["TRACKNUMBER": ["1"], "TITLE": ["Come Together"]]),
        track("/b/random-name.mp3", ["TRACKNUMBER": ["2/17"], "TITLE": ["Something"]]),
    ]
    let names = RenamePlanner.plan(ts, pattern: RenamePattern(preset?.pattern ?? ""))
        .map(\.destination.lastPathComponent)
    #expect(names == ["01. Come Together.mp3", "02. Something.mp3"])
}

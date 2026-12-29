import Foundation
import MetaCore
import Testing
@testable import TagSources

// After a search, the first results' song lists are compared with the open files, so each
// result can say how many of the files it names.

private let songs = ["It's Not Over", "Used To", "Home", "Over You", "Crashed"]
private let files = songs.sorted().map {
    LoadedTrack(url: URL(fileURLWithPath: "/m/\($0).mp3"), tags: TrackTags())
}

@Test func countsTheFilesAReleaseNamesWhateverTheirOrder() {
    let album = release("album", songs + ["Sorry"])
    let hits = release("hits", ["Home", "Crashed", "Something Else"])

    #expect(ReleaseMatcher.filesFoundByName(release: album, files: files) == 5)
    #expect(ReleaseMatcher.filesFoundByName(release: hits, files: files) == 2)
    #expect(ReleaseMatcher.filesFoundByName(release: release("none", ["Other"]), files: files) == 0)
}

@Test @MainActor func editionCheckReportsEachResultInOrderUpToTheLimit() async {
    let source = FakeSource(releases: [
        "a": release("a", songs), "b": release("b", ["Home"]), "c": release("c", songs),
    ])
    let reports = Reports()
    await EditionCheck.run(
        resultIDs: ["a", "b", "c"], source: source, files: files, limit: 2
    ) { id, _, found in reports.add(id, found) }

    #expect(reports.all == [Report(id: "a", found: 5), Report(id: "b", found: 1)])
    #expect(source.requested == ["a", "b"])
}

@Test @MainActor func editionCheckStopsAtTheFirstFailedLookup() async {
    let source = FakeSource(releases: ["a": release("a", songs), "c": release("c", songs)])
    let reports = Reports()
    await EditionCheck.run(
        resultIDs: ["a", "missing", "c"], source: source, files: files, limit: 10
    ) { id, _, found in reports.add(id, found) }

    #expect(reports.all == [Report(id: "a", found: 5)])
    #expect(source.requested == ["a", "missing"])
}

private struct Report: Equatable {
    let id: String
    let found: Int
}

@MainActor private final class Reports {
    var all: [Report] = []
    func add(_ id: String, _ found: Int) {
        all.append(Report(id: id, found: found))
    }
}

private final class FakeSource: TagSource, @unchecked Sendable {
    let releases: [String: SourceRelease]
    private let lock = NSLock()
    private var _requested: [String] = []
    var requested: [String] {
        lock.withLock { _requested }
    }

    init(releases: [String: SourceRelease]) {
        self.releases = releases
    }

    var id: String {
        "fake"
    }

    var displayName: String {
        "Fake"
    }

    func search(_: String) async throws -> [SourceSearchResult] {
        []
    }

    func release(_ id: String) async throws -> SourceRelease {
        lock.withLock { _requested.append(id) }
        guard let release = releases[id] else { throw SourceError.notFound }
        return release
    }

    func coverArt(releaseID _: String) async throws -> Data? {
        nil
    }
}

private func release(_ id: String, _ titles: [String]) -> SourceRelease {
    SourceRelease(
        id: id, title: "X", artist: "A", date: nil,
        tracks: titles.enumerated().map {
            SourceTrack(position: $0.offset + 1, title: $0.element, artist: nil, discNumber: 1)
        },
        coverArtAvailable: false
    )
}

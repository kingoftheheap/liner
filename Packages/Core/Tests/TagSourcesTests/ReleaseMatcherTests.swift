import Foundation
import MetaCore
import Testing
@testable import TagSources

@Test func matchesByTrackNumberWhenPresent() {
    let files = [track("/m/b.mp3", ["TITLE": ["Hello"], "TRACKNUMBER": ["2"]]),
                 track("/m/a.mp3", ["TITLE": ["Intro"], "TRACKNUMBER": ["1"]])]
    let release = SourceRelease(id: "r", title: "X", artist: "A", date: "2015",
                                tracks: [st(1, "Intro"), st(2, "Hello")], coverArtAvailable: false)
    let plan = ReleaseMatcher.plan(release: release, files: files)
    #expect(plan.pairs.first { $0.fileURL.lastPathComponent == "a.mp3" }?.track.position == 1)
    #expect(plan.pairs.first { $0.fileURL.lastPathComponent == "b.mp3" }?.track.position == 2)
    #expect(plan.unmatchedFiles.isEmpty && plan.unmatchedTracks.isEmpty)
}

@Test func matchesByTrackNumberWithTotal() {
    let files = [track("/m/b.mp3", ["TITLE": ["Hello"], "TRACKNUMBER": ["2/2"]]),
                 track("/m/a.mp3", ["TITLE": ["Intro"], "TRACKNUMBER": ["1/2"]])]
    let release = SourceRelease(id: "r", title: "X", artist: "A", date: "2015",
                                tracks: [st(1, "Intro"), st(2, "Hello")], coverArtAvailable: false)
    let plan = ReleaseMatcher.plan(release: release, files: files)
    #expect(plan.pairs.first { $0.fileURL.lastPathComponent == "a.mp3" }?.track.position == 1)
    #expect(plan.pairs.first { $0.fileURL.lastPathComponent == "b.mp3" }?.track.position == 2)
    #expect(plan.orderedFiles.map(\.lastPathComponent) == ["a.mp3", "b.mp3"])
}

@Test func matchesByOrderWhenNoTrackNumbers() {
    let files = [track("/m/1.mp3", ["TITLE": ["A"]]), track("/m/2.mp3", ["TITLE": ["B"]])]
    let release = SourceRelease(id: "r", title: "X", artist: "A", date: nil,
                                tracks: [st(1, "A"), st(2, "B")], coverArtAvailable: false)
    #expect(ReleaseMatcher.plan(release: release, files: files).pairs.count == 2)
}

@Test func reportsUnmatchedOnCountMismatch() {
    let files = [track("/m/1.mp3", ["TITLE": ["A"]])]
    let release = SourceRelease(id: "r", title: "X", artist: "A", date: nil,
                                tracks: [st(1, "A"), st(2, "B")], coverArtAvailable: false)
    let plan = ReleaseMatcher.plan(release: release, files: files)
    #expect(plan.pairs.count == 1)
    #expect(plan.unmatchedTracks.map(\.position) == [2])
}

@Test func fallsBackToOrderWhenTrackNumbersDuplicate() {
    let files = [track("/m/a.mp3", ["TITLE": ["Intro"], "TRACKNUMBER": ["1"]]),
                 track("/m/b.mp3", ["TITLE": ["Hello"], "TRACKNUMBER": ["1"]])]
    let release = SourceRelease(id: "r", title: "X", artist: "A", date: "2015",
                                tracks: [st(1, "Intro"), st(2, "Hello")], coverArtAvailable: false)
    let plan = ReleaseMatcher.plan(release: release, files: files)
    #expect(plan.pairs.count + plan.unmatchedFiles.count == files.count)
    let pairedURLs = Set(plan.pairs.map(\.fileURL))
    let allAccountedFor = Set(plan.unmatchedFiles).union(pairedURLs)
    #expect(allAccountedFor.count == files.count)
    #expect(files.allSatisfy { allAccountedFor.contains($0.url) })
}

@Test func disambiguatesDuplicatePositionsAcrossDiscsByTitle() {
    let files = [track("/m/1.mp3", ["TITLE": ["Hello"], "TRACKNUMBER": ["1"]]),
                 track("/m/2.mp3", ["TITLE": ["Water"], "TRACKNUMBER": ["2"]])]
    let release = SourceRelease(
        id: "r", title: "X", artist: "A", date: "2015",
        tracks: [
            SourceTrack(position: 1, title: "Hello", artist: nil, discNumber: 1),
            SourceTrack(position: 2, title: "Water", artist: nil, discNumber: 1),
            SourceTrack(position: 1, title: "Live Hello", artist: nil, discNumber: 2),
            SourceTrack(position: 2, title: "Live Water", artist: nil, discNumber: 2),
        ],
        coverArtAvailable: false
    )
    let plan = ReleaseMatcher.plan(release: release, files: files)

    #expect(plan.pairs.count == 2)
    let pairedURLs = plan.pairs.map(\.fileURL)
    #expect(Set(pairedURLs).count == 2)

    let file1Pair = plan.pairs.first { $0.fileURL.lastPathComponent == "1.mp3" }
    let file2Pair = plan.pairs.first { $0.fileURL.lastPathComponent == "2.mp3" }
    #expect(file1Pair?.track.title == "Hello")
    #expect(file1Pair?.track.discNumber == 1)
    #expect(file2Pair?.track.title == "Water")
    #expect(file2Pair?.track.discNumber == 1)

    #expect(plan.unmatchedTracks.count == 2)
    #expect(plan.unmatchedTracks.allSatisfy { $0.discNumber == 2 })
}

@Test func lowTitleSimilarityLowersConfidence() {
    let files = [track("/m/1.mp3", ["TITLE": ["Totally Different"]])]
    let release = SourceRelease(id: "r", title: "X", artist: "A", date: nil,
                                tracks: [st(1, "Hello")], coverArtAvailable: false)
    #expect(ReleaseMatcher.plan(release: release, files: files).pairs[0].confidence < 0.5)
}

/// Builds a `LoadedTrack` at `path` with the given uppercase tag fields.
private func track(_ path: String, _ fields: [String: [String]]) -> LoadedTrack {
    LoadedTrack(url: URL(fileURLWithPath: path), tags: TrackTags(fields: fields))
}

/// Builds a `SourceTrack` at `position` with `title`, no artist, disc 1.
private func st(_ position: Int, _ title: String) -> SourceTrack {
    SourceTrack(position: position, title: title, artist: nil, discNumber: 1)
}

// MARK: Multi-disc releases (#92)

/// Four tracks: two discs, each numbered from 1, as MusicBrainz and iTunes give them.
private let twoDiscRelease = SourceRelease(
    id: "r", title: "X", artist: "A", date: nil,
    tracks: [
        SourceTrack(position: 1, title: "Alpha", artist: nil, discNumber: 1),
        SourceTrack(position: 2, title: "Bravo", artist: nil, discNumber: 1),
        SourceTrack(position: 1, title: "Charlie", artist: nil, discNumber: 2),
        SourceTrack(position: 2, title: "Delta", artist: nil, discNumber: 2),
    ],
    coverArtAvailable: false
)

private func pairedTrack(_ plan: MatchPlan, _ name: String) -> SourceTrack? {
    plan.pairs.first { $0.fileURL.lastPathComponent == name }?.track
}

/// #92: files paired in list order take a multi-disc release disc by disc, not
/// d1t1, d2t1, d1t2, ….
@Test func listOrderTakesMultiDiscTracksDiscByDisc() {
    let files = ["01", "02", "03", "04"].map { track("/m/\($0).mp3", [:]) }
    let plan = ReleaseMatcher.plan(release: twoDiscRelease, files: files)
    #expect(pairedTrack(plan, "01.mp3")?.title == "Alpha")
    #expect(pairedTrack(plan, "02.mp3")?.title == "Bravo")
    #expect(pairedTrack(plan, "03.mp3")?.title == "Charlie")
    #expect(pairedTrack(plan, "04.mp3")?.title == "Delta")
    #expect(plan.pairs.map(\.track.title) == ["Alpha", "Bravo", "Charlie", "Delta"])
}

/// #92: a file's Disc tag picks the track on that disc when track numbers match.
@Test func trackNumberMatchingPrefersTheFilesDisc() {
    let files = [track("/m/a.mp3", ["TRACKNUMBER": ["1"], "DISCNUMBER": ["2"]]),
                 track("/m/b.mp3", ["TRACKNUMBER": ["2"], "DISCNUMBER": ["2/2"]])]
    let plan = ReleaseMatcher.plan(release: twoDiscRelease, files: files)
    #expect(pairedTrack(plan, "a.mp3")?.title == "Charlie")
    #expect(pairedTrack(plan, "b.mp3")?.title == "Delta")
    #expect(pairedTrack(plan, "b.mp3")?.discNumber == 2)
}

/// #92: with both discs open, Track numbers repeat across discs; Disc and Track
/// together still give every file its track, whatever the list order.
@Test func bothDiscsOpenMatchByDiscAndTrack() {
    let files = [track("/m/a.mp3", ["TRACKNUMBER": ["1"], "DISCNUMBER": ["2"]]),
                 track("/m/b.mp3", ["TRACKNUMBER": ["1"], "DISCNUMBER": ["1"]]),
                 track("/m/c.mp3", ["TRACKNUMBER": ["2"], "DISCNUMBER": ["2"]]),
                 track("/m/d.mp3", ["TRACKNUMBER": ["2"], "DISCNUMBER": ["1"]])]
    let plan = ReleaseMatcher.plan(release: twoDiscRelease, files: files)
    #expect(pairedTrack(plan, "a.mp3")?.title == "Charlie")
    #expect(pairedTrack(plan, "b.mp3")?.title == "Alpha")
    #expect(pairedTrack(plan, "c.mp3")?.title == "Delta")
    #expect(pairedTrack(plan, "d.mp3")?.title == "Bravo")
    #expect(plan.orderedFiles.map(\.lastPathComponent) == ["b.mp3", "d.mp3", "a.mp3", "c.mp3"])
}

import Foundation
import MetaCore
import Testing
@testable import TagSources

// Music files with no Track tags are paired with the track whose title matches their
// Title tag, or their file name when they have no Title.

private let album = [
    "It's Not Over",
    "Used To",
    "Home",
    "Over You",
    "Crashed",
    "Feels Like Tonight",
    "What I Want",
    "Breakdown",
    "Gone",
    "There And Back Again",
    "All These Lives",
    "What About Now",
]

@Test func untaggedFilesNamedForTheirSongsPairByName() {
    // Listed by name, which is not the album's order.
    let files = album.sorted().map { untagged("/m/\($0).mp3") }
    let plan = ReleaseMatcher.plan(release: release(album), files: files)

    #expect(plan.mode == .byTagsOrOrder)
    #expect(plan.pairs.count == album.count)
    for pair in plan.pairs {
        #expect(pair.fileURL.deletingPathExtension().lastPathComponent == pair.track.title)
        #expect(pair.confidence >= 0.6)
    }
    #expect(plan.unmatchedFiles.isEmpty && plan.unmatchedTracks.isEmpty)
    #expect(plan.orderedFiles.map { $0.deletingPathExtension().lastPathComponent } == album)
}

@Test func nameMatchIgnoresLeadingNumbersArtistAndPunctuation() {
    let files = [untagged("/m/Daughtry - Crashed.mp3"),
                 untagged("/m/07 - home.mp3"),
                 untagged("/m/it\u{2019}s not over.mp3")]
    let plan = ReleaseMatcher.plan(
        release: release(["It's Not Over", "Home", "Crashed"]),
        files: files
    )

    #expect(title(of: "Daughtry - Crashed.mp3", in: plan) == "Crashed")
    #expect(title(of: "07 - home.mp3", in: plan) == "Home")
    #expect(title(of: "it\u{2019}s not over.mp3", in: plan) == "It's Not Over")
    #expect(plan.pairs.allSatisfy { $0.confidence >= 0.6 })
}

@Test func titleTagIsMatchedBeforeTheFileName() {
    let files = [LoadedTrack(url: URL(fileURLWithPath: "/m/Gone.mp3"),
                             tags: TrackTags(fields: ["TITLE": ["Home"]])),
                 untagged("/m/x.mp3")]
    let plan = ReleaseMatcher.plan(release: release(["Gone", "Home"]), files: files)

    #expect(title(of: "Gone.mp3", in: plan) == "Home")
    #expect(title(of: "x.mp3", in: plan) == "Gone")
}

@Test func filesWhoseNamesMatchNothingTakeTheTracksLeftInOrder() throws {
    let files = [untagged("/m/Home.mp3"), untagged("/m/zz1.mp3"), untagged("/m/zz2.mp3")]
    let plan = ReleaseMatcher.plan(
        release: release(["It's Not Over", "Home", "Gone"]),
        files: files
    )

    #expect(title(of: "Home.mp3", in: plan) == "Home")
    #expect(title(of: "zz1.mp3", in: plan) == "It's Not Over")
    #expect(title(of: "zz2.mp3", in: plan) == "Gone")
    #expect(try #require(plan.pairs.first { $0.fileURL.lastPathComponent == "zz1.mp3" }?
            .confidence) < 0.6)
}

@Test func whenNoNameMatchesFilesKeepListOrder() {
    let files = [untagged("/m/b.mp3"), untagged("/m/a.mp3")]
    let plan = ReleaseMatcher.plan(release: release(["Intro", "Hello"]), files: files)

    #expect(title(of: "b.mp3", in: plan) == "Intro")
    #expect(title(of: "a.mp3", in: plan) == "Hello")
    #expect(plan.pairs.allSatisfy { $0.confidence < 0.6 })
}

@Test func trackNumberedFileWithNoTitleIsScoredByItsName() {
    let file = LoadedTrack(url: URL(fileURLWithPath: "/m/01 Home.mp3"),
                           tags: TrackTags(fields: ["TRACKNUMBER": ["1"]]))
    let plan = ReleaseMatcher.plan(release: release(["Home"]), files: [file])

    #expect(plan.pairs.first?.confidence ?? 0 >= 0.6)
}

@Test func audiobookWithoutLengthsStillPairsByListOrder() {
    // Audiobook Track numbers come from list position, so names must not reorder titles.
    let files = [untagged("/b/Part B.mp3"), untagged("/b/Part A.mp3")]
    let book = SourceRelease(id: "r", title: "X", artist: "A", date: nil,
                             tracks: [st(1, "Part B"), st(2, "Part A")],
                             coverArtAvailable: false, isAudiobook: true)
    let plan = ReleaseMatcher.plan(release: book, files: files)

    #expect(title(of: "Part A.mp3", in: plan) == "Part B")
    #expect(title(of: "Part B.mp3", in: plan) == "Part A")
}

private func untagged(_ path: String) -> LoadedTrack {
    LoadedTrack(url: URL(fileURLWithPath: path), tags: TrackTags())
}

private func st(_ position: Int, _ title: String) -> SourceTrack {
    SourceTrack(position: position, title: title, artist: nil, discNumber: 1)
}

private func release(_ titles: [String]) -> SourceRelease {
    SourceRelease(id: "r", title: "X", artist: "A", date: nil,
                  tracks: titles.enumerated().map { st($0.offset + 1, $0.element) },
                  coverArtAvailable: false)
}

private func title(of fileName: String, in plan: MatchPlan) -> String? {
    plan.pairs.first { $0.fileURL.lastPathComponent == fileName }?.track.title
}

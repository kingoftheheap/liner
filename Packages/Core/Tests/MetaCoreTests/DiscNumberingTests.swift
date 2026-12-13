import Foundation
import Testing
@testable import MetaCore

// NUM-02 (#3) disc numbers and NUM-03 (#9) typed totals in Number Tracks.

private func track(_ path: String, title: String? = nil) -> LoadedTrack {
    var fields: [String: [String]] = [:]
    if let title { fields["TITLE"] = [title] }
    return LoadedTrack(url: URL(fileURLWithPath: "/book/\(path)"), tags: TrackTags(fields: fields))
}

private func texts(_ plan: [TrackNumberProposal], _ options: TrackNumberOptions) -> [String] {
    plan.map { proposal in
        let track = TrackNumberPlanner.trackText(proposal, options: options)
        guard let disc = TrackNumberPlanner.discText(proposal) else { return track }
        return "\(disc) \(track)"
    }
}

@Test func keepModeLeavesDiscAlone() {
    let plan = TrackNumberPlanner.plan([track("a.mp3"), track("b.mp3")])
    #expect(plan.map(\.disc) == [nil, nil])
    #expect(plan.allSatisfy { TrackNumberPlanner.discText($0) == nil })
}

@Test func sameDiscForAllNumbersTracksStraightThrough() {
    let tracks = [track("CD1/a.mp3"), track("CD2/b.mp3"), track("CD2/c.mp3")]
    let options = TrackNumberOptions(padding: 0, includeTotal: true, discMode: .same, disc: 2)
    #expect(texts(TrackNumberPlanner.plan(tracks, options: options), options) ==
        ["2 1/3", "2 2/3", "2 3/3"])

    // A disc total appears only when one is typed: there is nothing to count it from.
    var withTotal = options
    withTotal.includeDiscTotal = true
    #expect(texts(TrackNumberPlanner.plan(tracks, options: withTotal), withTotal).first == "2 1/3")
    withTotal.discTotal = 3
    #expect(texts(TrackNumberPlanner.plan(tracks, options: withTotal), withTotal)
        .first == "2/3 1/3")
}

@Test func perFolderMakesEachFolderADiscAndRestartsTracks() {
    // Folders in the order their first file appears, even when the list interleaves them.
    let tracks = [
        track("CD2/x.mp3"), track("CD1/a.mp3"), track("CD2/y.mp3"),
        track("CD1/b.mp3"), track("CD1/c.mp3"),
    ]
    let options = TrackNumberOptions(
        padding: 2, includeTotal: true, discMode: .perFolder, includeDiscTotal: true
    )
    let plan = TrackNumberPlanner.plan(tracks, options: options)
    #expect(plan.map(\.fileName) == ["x.mp3", "y.mp3", "a.mp3", "b.mp3", "c.mp3"])
    #expect(texts(plan, options) == ["1/2 01/2", "1/2 02/2", "2/2 01/3", "2/2 02/3", "2/2 03/3"])
}

@Test func perFolderReordersByDetectedChaptersWithinEachDisc() {
    let tracks = [
        track("CD1/b.mp3", title: "Chapter 2"), track("CD1/a.mp3", title: "Prologue"),
        track("CD2/d.mp3", title: "Epilogue"), track("CD2/c.mp3", title: "Chapter 3"),
    ]
    let options = TrackNumberOptions(padding: 0, reorderByDetected: true, discMode: .perFolder)
    let plan = TrackNumberPlanner.plan(tracks, options: options)
    #expect(plan.map(\.fileName) == ["a.mp3", "b.mp3", "c.mp3", "d.mp3"])
    #expect(texts(plan, options) == ["1 1", "1 2", "2 1", "2 2"])
}

@Test func typedTotalsReplaceTheCounts() {
    let tracks = [track("CD1/a.mp3"), track("CD1/b.mp3"), track("CD2/c.mp3")]
    let options = TrackNumberOptions(
        padding: 0, includeTotal: true, trackTotal: 12,
        discMode: .perFolder, includeDiscTotal: true, discTotal: 4
    )
    #expect(texts(TrackNumberPlanner.plan(tracks, options: options), options) ==
        ["1/4 1/12", "1/4 2/12", "2/4 1/12"])
}

@Test func typedTrackTotalAppliesWithoutDiscs() {
    let options = TrackNumberOptions(padding: 2, includeTotal: true, trackTotal: 10)
    let plan = TrackNumberPlanner.plan([track("a.mp3"), track("b.mp3")], options: options)
    #expect(texts(plan, options) == ["01/10", "02/10"])
}

import Foundation
import Testing
@testable import Liner
@testable import TagSources

// #97: the Get Tags sheet's small gaps: a cancelled lookup changes nothing, and a ticked
// "Include cover art" box always has a cover fetched (or says why not).

private func release(cover: Bool) -> SourceRelease {
    SourceRelease(id: "r", title: "T", artist: "A", date: nil, tracks: [],
                  coverArtAvailable: cover)
}

@MainActor
@Test func aCancelledLookupIsRecognised() {
    #expect(TagSourceSheet.isCancellation(CancellationError()))
    #expect(TagSourceSheet.isCancellation(URLError(.cancelled)))
    #expect(!TagSourceSheet.isCancellation(URLError(.timedOut)))
    #expect(!TagSourceSheet.isCancellation(SourceError.offline))
}

@MainActor
@Test func aTickedCoverBoxFetchesTheCover() {
    // Ticked again after picking another release with the box off: fetch it now.
    #expect(TagSourceSheet.needsCoverFetch(includeCover: true, cover: nil,
                                           release: release(cover: true), fetching: false))
    #expect(!TagSourceSheet.needsCoverFetch(includeCover: true, cover: Data([1]),
                                            release: release(cover: true), fetching: false))
    #expect(!TagSourceSheet.needsCoverFetch(includeCover: false, cover: nil,
                                            release: release(cover: true), fetching: false))
    #expect(!TagSourceSheet.needsCoverFetch(includeCover: true, cover: nil,
                                            release: release(cover: false), fetching: false))
    #expect(!TagSourceSheet.needsCoverFetch(includeCover: true, cover: nil,
                                            release: release(cover: true), fetching: true))
}

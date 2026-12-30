import Foundation
import Testing
@testable import TagSources

// Requests carry the Discogs token in a header, and a custom source can put its secret in
// the URL, so no response may be cached on disk, where the request is stored with it (#87).

@Test func theNetworkClientKeepsNoCache() {
    #expect(URLSessionHTTPClient.uncachedSession.configuration.urlCache == nil)
    #expect(URLSessionHTTPClient.uncachedSession.configuration.requestCachePolicy
        == .reloadIgnoringLocalCacheData)
}

@Test func theOldDiskCacheIsRemovedAndOtherFilesKept() throws {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("liner-cache-\(UUID().uuidString)")
    try FileManager.default.createDirectory(
        at: dir.appendingPathComponent("fsCachedData"), withIntermediateDirectories: true
    )
    defer { try? FileManager.default.removeItem(at: dir) }
    for name in ["Cache.db", "Cache.db-shm", "Cache.db-wal", "fsCachedData/A1", "Other.plist"] {
        try Data("x".utf8).write(to: dir.appendingPathComponent(name))
    }

    HTTPDiskCache.remove(in: dir)

    let left = try FileManager.default.contentsOfDirectory(atPath: dir.path)
    #expect(left == ["Other.plist"])
}

@Test func removingTheDiskCacheFromAMissingFolderDoesNothing() {
    HTTPDiskCache.remove(in: URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)"))
}

/// #97: a request cancelled by a newer search reports a cancellation, not a network
/// failure, so the sheet doesn't show "Couldn't reach …" over the new results.
@Test func cancelledRequestIsACancellation() {
    #expect(URLSessionHTTPClient.translated(URLError(.cancelled)) is CancellationError)
    #expect(URLSessionHTTPClient.translated(URLError(.notConnectedToInternet)) as? SourceError
        == .offline)
    #expect((URLSessionHTTPClient.translated(URLError(.timedOut)) as? URLError)?.code == .timedOut)
}

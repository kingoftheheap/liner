import Foundation

/// A pluggable source of metadata and cover art — Discogs, MusicBrainz, or a
/// user-defined custom source (SRC-01..03). Concrete clients implement the
/// async surface below (SRC-04..06).
public protocol TagSource: Sendable {
    /// Stable identifier used to persist source selection and credentials.
    var id: String { get }
    /// Human-readable name shown in the Tag Sources UI.
    var displayName: String { get }

    /// Searches for candidate releases matching a free-text query (SRC-02).
    func search(_ query: String) async throws -> [SourceSearchResult]
    /// Fetches the full track listing for a specific release.
    func release(_ id: String) async throws -> SourceRelease
    /// Fetches cover art bytes for a release, or `nil` if none is available.
    func coverArt(releaseID: String) async throws -> Data?
}

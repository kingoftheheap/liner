// Portable, source-agnostic metadata models returned by any `TagSource`
// (Discogs, MusicBrainz, or a custom source). These are plain, Sendable
// value types decoded from a specific provider's response shape by that
// provider's decoder (e.g. `MusicBrainzResponse`).

/// One candidate release from a search query (SRC-02).
public struct SourceSearchResult: Sendable, Equatable {
    public let id: String
    public let title: String
    public let artist: String
    public let date: String?
    public let trackCount: Int?

    public init(
        id: String,
        title: String,
        artist: String,
        date: String?,
        trackCount: Int?
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.date = date
        self.trackCount = trackCount
    }
}

/// One track within a `SourceRelease`.
public struct SourceTrack: Sendable, Equatable {
    public let position: Int
    public let title: String
    public let artist: String?
    public let discNumber: Int
    /// Length of this track in milliseconds, when the source knows it
    /// (audiobook chapters).
    public let durationMs: Int?

    public init(
        position: Int,
        title: String,
        artist: String?,
        discNumber: Int,
        durationMs: Int? = nil
    ) {
        self.position = position
        self.title = title
        self.artist = artist
        self.discNumber = discNumber
        self.durationMs = durationMs
    }
}

/// Branded intro/outro lengths a source reports for an audiobook, used to
/// reconcile chapter durations against ripped files.
public struct DurationTrim: Sendable, Equatable {
    public let introMs: Int
    public let outroMs: Int

    public init(introMs: Int, outroMs: Int) {
        self.introMs = introMs
        self.outroMs = outroMs
    }
}

/// A full release with its track listing, as fetched after a search.
public struct SourceRelease: Sendable, Equatable {
    public let id: String
    public let title: String
    public let artist: String
    public let date: String?
    public let tracks: [SourceTrack]
    public let coverArtAvailable: Bool
    public let narrators: [String]
    public let isAudiobook: Bool
    public let durationTrim: DurationTrim?

    public init(
        id: String,
        title: String,
        artist: String,
        date: String?,
        tracks: [SourceTrack],
        coverArtAvailable: Bool,
        narrators: [String] = [],
        isAudiobook: Bool = false,
        durationTrim: DurationTrim? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.date = date
        self.tracks = tracks
        self.coverArtAvailable = coverArtAvailable
        self.narrators = narrators
        self.isAudiobook = isAudiobook
        self.durationTrim = durationTrim
    }
}

/// Errors surfaced by a `TagSource` client.
public enum SourceError: Error, Equatable {
    case offline
    case rateLimited
    case http(Int)
    case decode
    case notFound
}

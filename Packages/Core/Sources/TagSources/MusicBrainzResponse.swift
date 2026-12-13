import Foundation

/// Decodes MusicBrainz `/ws/2/release` JSON (`fmt=json`) into the portable
/// `SourceSearchResult` / `SourceRelease` models (SRC-02). Kept separate from
/// the models themselves so a future Discogs decoder can live alongside it
/// without the two providers' DTOs bleeding into each other.
public enum MusicBrainzResponse {
    /// Decodes a `GET /ws/2/release?query=…&fmt=json` search response body.
    public static func searchResults(from data: Data) throws -> [SourceSearchResult] {
        let search: SearchDTO
        do {
            search = try JSONDecoder().decode(SearchDTO.self, from: data)
        } catch {
            throw SourceError.decode
        }
        return search.releases.map { release in
            SourceSearchResult(
                id: release.id,
                title: release.title,
                artist: joinedArtist(release.artistCredit),
                date: release.date,
                trackCount: release.trackCount
            )
        }
    }

    /// Decodes a `GET /ws/2/release/{id}?inc=recordings+artist-credits&fmt=json` response body.
    public static func release(from data: Data) throws -> SourceRelease {
        let detail: ReleaseDetailDTO
        do {
            detail = try JSONDecoder().decode(ReleaseDetailDTO.self, from: data)
        } catch {
            throw SourceError.decode
        }
        var tracks: [SourceTrack] = []
        for (index, medium) in detail.media.enumerated() {
            let discNumber = index + 1
            for track in medium.tracks {
                tracks.append(SourceTrack(
                    position: track.position,
                    title: track.title,
                    artist: track.artistCredit.map(joinedArtist),
                    discNumber: discNumber
                ))
            }
        }
        return SourceRelease(
            id: detail.id,
            title: detail.title,
            artist: joinedArtist(detail.artistCredit),
            date: detail.date,
            tracks: tracks,
            coverArtAvailable: detail.coverArtArchive?.front ?? false
        )
    }

    /// Joins an `artist-credit` array into one display name: each entry's
    /// `name` followed by its `joinphrase` (default ""), concatenated and
    /// trimmed of trailing whitespace.
    private static func joinedArtist(_ credits: [ArtistCreditDTO]) -> String {
        let joined = credits.reduce(into: "") { partial, credit in
            partial += credit.name + (credit.joinphrase ?? "")
        }
        var trimmed = joined
        while trimmed.hasSuffix(" ") {
            trimmed.removeLast()
        }
        return trimmed
    }
}

private struct ArtistCreditDTO: Decodable {
    let name: String
    let joinphrase: String?
}

private struct SearchDTO: Decodable {
    let releases: [SearchReleaseDTO]
}

private struct SearchReleaseDTO: Decodable {
    let id: String
    let title: String
    let date: String?
    let trackCount: Int?
    let artistCredit: [ArtistCreditDTO]

    enum CodingKeys: String, CodingKey {
        case id, title, date
        case trackCount = "track-count"
        case artistCredit = "artist-credit"
    }
}

private struct ReleaseDetailDTO: Decodable {
    let id: String
    let title: String
    let date: String?
    let artistCredit: [ArtistCreditDTO]
    let media: [MediumDTO]
    let coverArtArchive: CoverArtArchiveDTO?

    enum CodingKeys: String, CodingKey {
        case id, title, date, media
        case artistCredit = "artist-credit"
        case coverArtArchive = "cover-art-archive"
    }
}

private struct MediumDTO: Decodable {
    let tracks: [TrackDTO]
}

private struct TrackDTO: Decodable {
    let position: Int
    let title: String
    let artistCredit: [ArtistCreditDTO]?

    enum CodingKeys: String, CodingKey {
        case position, title
        case artistCredit = "artist-credit"
    }
}

private struct CoverArtArchiveDTO: Decodable {
    let front: Bool?
}

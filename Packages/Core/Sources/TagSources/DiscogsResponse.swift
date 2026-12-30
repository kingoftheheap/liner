import Foundation

/// Decodes Discogs `/database/search` and `/releases/{id}` JSON into the
/// portable `SourceSearchResult` / `SourceRelease` models (SRC-01). Kept
/// separate from the models themselves so this provider's DTOs don't bleed
/// into `MusicBrainzResponse` or the shared types.
public enum DiscogsResponse {
    /// Decodes a `GET /database/search` response body.
    public static func searchResults(from data: Data) throws -> [SourceSearchResult] {
        let search: SearchDTO
        do {
            search = try JSONDecoder().decode(SearchDTO.self, from: data)
        } catch {
            throw SourceError.decode
        }
        return search.results.map { result in
            let (artist, title) = splitArtistTitle(result.title)
            return SourceSearchResult(
                id: String(result.id),
                title: title,
                artist: artist,
                date: result.year,
                trackCount: nil
            )
        }
    }

    /// Decodes a `GET /releases/{id}` response body.
    public static func release(from data: Data) throws -> SourceRelease {
        let detail: ReleaseDTO
        do {
            detail = try JSONDecoder().decode(ReleaseDTO.self, from: data)
        } catch {
            throw SourceError.decode
        }
        let keptTracks = detail.tracklist.filter { track in
            if let type = track.type_ {
                return type == "track"
            }
            return !track.position.isEmpty
        }
        // Each disc's tracks are numbered from 1 within it ("2-3" is disc 2, track 3),
        // as MusicBrainz numbers them, so a disc's Track tags match (#92). Positions
        // without a disc ("A1", "B2", "7") are all disc 1, numbered straight through.
        var countOnDisc: [Int: Int] = [:]
        let tracks = keptTracks.map { track in
            let disc = discNumber(from: track.position)
            countOnDisc[disc, default: 0] += 1
            return SourceTrack(
                position: countOnDisc[disc] ?? 1,
                title: track.title,
                artist: nil,
                discNumber: disc
            )
        }
        return SourceRelease(
            id: String(detail.id),
            title: detail.title,
            artist: detail.artists.map { stripDiscogsSuffix($0.name) }.joined(separator: ", "),
            date: detail.year.map(String.init),
            tracks: tracks,
            coverArtAvailable: !(detail.images ?? []).isEmpty
        )
    }

    /// Extracts the first image's URL from a `/releases/{id}` response body,
    /// or nil if decoding fails or there are no images.
    public static func coverURL(from data: Data) -> URL? {
        guard let detail = try? JSONDecoder().decode(ReleaseDTO.self, from: data) else {
            return nil
        }
        guard let firstImage = detail.images?.first else {
            return nil
        }
        return URL(string: firstImage.resourceUrl)
    }

    /// Splits a search result's "Artist - Title" string on the first
    /// " - "; if there's no separator, artist is empty and title is the
    /// whole string.
    private static func splitArtistTitle(_ combined: String) -> (artist: String, title: String) {
        guard let range = combined.range(of: " - ") else {
            return ("", combined)
        }
        let artist = String(combined[combined.startIndex ..< range.lowerBound])
        let title = String(combined[range.upperBound...])
        return (artist, title)
    }

    /// Strips a trailing Discogs disambiguation suffix like " (2)" from an
    /// artist name.
    private static func stripDiscogsSuffix(_ name: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"\s\(\d+\)$"#) else {
            return name
        }
        let range = NSRange(name.startIndex ..< name.endIndex, in: name)
        return regex.stringByReplacingMatches(in: name, range: range, withTemplate: "")
    }

    /// Parses the leading disc number from a tracklist position like
    /// "2-3" or "CD2-3" (→ 2); defaults to 1 when there's no "-"-separated prefix.
    private static func discNumber(from position: String) -> Int {
        guard let dashIndex = position.firstIndex(of: "-") else {
            return 1
        }
        let prefix = position[position.startIndex ..< dashIndex].drop { $0.isLetter }
        return Int(prefix).map { max($0, 1) } ?? 1
    }
}

private struct SearchDTO: Decodable {
    let results: [SearchResultDTO]
}

private struct SearchResultDTO: Decodable {
    let id: Int
    let title: String
    let year: String?
}

private struct ArtistDTO: Decodable {
    let name: String
}

private struct ImageDTO: Decodable {
    let resourceUrl: String

    enum CodingKeys: String, CodingKey {
        case resourceUrl = "resource_url"
    }
}

private struct TrackDTO: Decodable {
    let position: String
    let title: String
    let type_: String?
}

private struct ReleaseDTO: Decodable {
    let id: Int
    let title: String
    let year: Int?
    let artists: [ArtistDTO]
    let images: [ImageDTO]?
    let tracklist: [TrackDTO]
}

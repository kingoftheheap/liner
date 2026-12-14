import Foundation
import MetaCore

/// `TagSource` backed by the MusicBrainz web service, reached through an
/// injected `HTTPClient` so tests never touch the network (SRC-02/06). Every
/// request is spaced by `rateLimiter` to respect MusicBrainz's 1 req/sec
/// policy, and every request carries an identifying `User-Agent`.
public struct MusicBrainzSource: TagSource {
    private static let baseURL = "https://musicbrainz.org/ws/2/release"
    private static let coverArtBaseURL = "https://coverartarchive.org/release"

    private let client: HTTPClient
    private let rateLimiter: RateLimiter

    public var id: String {
        "musicbrainz"
    }

    public var displayName: String {
        "MusicBrainz"
    }

    public init(client: HTTPClient, rateLimiter: RateLimiter = RateLimiter(interval: 1.0)) {
        self.client = client
        self.rateLimiter = rateLimiter
    }

    public func search(_ query: String) async throws -> [SourceSearchResult] {
        guard var components = URLComponents(string: Self.baseURL) else {
            throw SourceError.decode
        }
        components.queryItems = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "fmt", value: "json"),
        ]
        // `URLComponents` percent-encodes queryItem values but renders a
        // literal space as `+`, which MusicBrainz would read back as `+`
        // rather than a space escape. Force `%20` so round-tripping the raw
        // query string back to its original characters is unambiguous.
        components.percentEncodedQuery = components.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else {
            throw SourceError.decode
        }
        let data = try await fetch(url)
        return try MusicBrainzResponse.searchResults(from: data)
    }

    public func release(_ id: String) async throws -> SourceRelease {
        guard let url = URL(string: "\(Self.baseURL)/\(id)?inc=recordings+artist-credits&fmt=json")
        else {
            throw SourceError.decode
        }
        let data = try await fetch(url)
        return try MusicBrainzResponse.release(from: data)
    }

    public func coverArt(releaseID: String) async throws -> Data? {
        guard let url = URL(string: "\(Self.coverArtBaseURL)/\(releaseID)/front") else {
            throw SourceError.decode
        }
        let (data, response) = try await client.get(
            url, limiter: rateLimiter, maxBytes: ResponseLimit.cover
        )
        if response.statusCode == 404 {
            return nil
        }
        try SourceError.check(response)
        return data
    }

    /// The two JSON endpoints share the same "200 or throw" contract.
    private func fetch(_ url: URL) async throws -> Data {
        let (data, response) = try await client.get(url, limiter: rateLimiter)
        try SourceError.check(response)
        return data
    }
}

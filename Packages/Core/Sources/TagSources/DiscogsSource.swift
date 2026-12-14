import Foundation
import MetaCore

/// `TagSource` backed by the Discogs web API, reached through an injected
/// `HTTPClient` so tests never touch the network (SRC-01/06). Requests are
/// spaced by `rateLimiter`, tagged with an identifying `User-Agent`, and
/// (when a token is available) authenticated via Discogs's token scheme.
public struct DiscogsSource: TagSource {
    private static let baseURL = "https://api.discogs.com"

    private let client: HTTPClient
    private let token: @Sendable () -> String?
    private let rateLimiter: RateLimiter

    public var id: String {
        "discogs"
    }

    public var displayName: String {
        "Discogs"
    }

    public init(
        client: HTTPClient,
        token: @escaping @Sendable () -> String?,
        rateLimiter: RateLimiter = RateLimiter(interval: 1.0)
    ) {
        self.client = client
        self.token = token
        self.rateLimiter = rateLimiter
    }

    public func search(_ query: String) async throws -> [SourceSearchResult] {
        guard var components = URLComponents(string: "\(Self.baseURL)/database/search") else {
            throw SourceError.decode
        }
        components.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "type", value: "release"),
            URLQueryItem(name: "per_page", value: "25"),
        ]
        guard let url = components.url else {
            throw SourceError.decode
        }
        let data = try await send(url)
        return try DiscogsResponse.searchResults(from: data)
    }

    public func release(_ id: String) async throws -> SourceRelease {
        guard let url = URL(string: "\(Self.baseURL)/releases/\(id)") else {
            throw SourceError.decode
        }
        let data = try await send(url)
        return try DiscogsResponse.release(from: data)
    }

    public func coverArt(releaseID: String) async throws -> Data? {
        guard let url = URL(string: "\(Self.baseURL)/releases/\(releaseID)") else {
            throw SourceError.decode
        }
        let data = try await send(url)
        guard let imageURL = DiscogsResponse.coverURL(from: data) else {
            return nil
        }
        // The token isn't needed to fetch images from Discogs's CDN (least
        // privilege), and the CDN URL can go stale — treat a 404 there as "no
        // cover" rather than an error, matching MusicBrainzSource's behavior.
        do {
            return try await send(imageURL, authenticated: false, maxBytes: ResponseLimit.cover)
        } catch SourceError.http(404) {
            return nil
        }
    }

    /// Shared GET path for all endpoints: rate-limit, tag the request with the
    /// `User-Agent` and (if available and `authenticated`) a token
    /// `Authorization` header, then translate the response status into
    /// `SourceError` or return the body.
    private func send(
        _ url: URL, authenticated: Bool = true, maxBytes: Int = ResponseLimit.data
    ) async throws -> Data {
        let secret = authenticated ? token() : nil
        let (data, response) = try await client.get(
            url,
            headers: secret.map { [("Authorization", "Discogs token=\($0)")] } ?? [],
            limiter: rateLimiter,
            maxBytes: maxBytes
        )
        try SourceError.check(response)
        return data
    }
}

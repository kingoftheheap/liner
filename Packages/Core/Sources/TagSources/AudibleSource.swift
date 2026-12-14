import Foundation
import MetaCore

/// `TagSource` for audiobooks: Audible's public catalog API for search, and
/// the community Audnexus API for book details, chapters and cover. Both
/// are reached through the injected `HTTPClient` and rate-limited
/// independently. No credentials are needed.
public struct AudibleSource: TagSource {
    private static let searchURL = "https://api.audible.com/1.0/catalog/products"
    private static let audnexusURL = "https://api.audnex.us/books"

    private let client: HTTPClient
    private let audibleLimiter: RateLimiter
    private let audnexusLimiter: RateLimiter

    public var id: String {
        "audible"
    }

    public var displayName: String {
        "Audible (audiobooks)"
    }

    public init(
        client: HTTPClient,
        audibleLimiter: RateLimiter = RateLimiter(interval: 1.0),
        audnexusLimiter: RateLimiter = RateLimiter(interval: 1.0)
    ) {
        self.client = client
        self.audibleLimiter = audibleLimiter
        self.audnexusLimiter = audnexusLimiter
    }

    /// Longest search text sent to Audible, in characters.
    private static let maxQueryLength = 200

    public func search(_ query: String) async throws -> [SourceSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let keywords = String(trimmed.prefix(Self.maxQueryLength))
        guard var components = URLComponents(string: Self.searchURL) else {
            throw SourceError.decode
        }
        components.queryItems = [
            URLQueryItem(name: "keywords", value: keywords),
            URLQueryItem(name: "num_results", value: "20"),
            URLQueryItem(name: "response_groups", value: "contributors,product_attrs,media"),
        ]
        // Force `%20`/`%2B` so spaces and plus signs in the query survive.
        components.percentEncodedQuery = components.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else {
            throw SourceError.decode
        }
        let (data, response) = try await client.get(url, limiter: audibleLimiter)
        try Self.check(response)
        return try AudibleResponse.searchResults(from: data)
    }

    public func release(_ id: String) async throws -> SourceRelease {
        guard AudibleResponse.isValidASIN(id) else { throw SourceError.notFound }
        let book = try await fetchBook(id)
        // A 404 (no chapter list for this book) is not fatal: the book still
        // maps, with zero tracks. Any other failure is surfaced so a
        // temporary error is never shown as "no chapters".
        var chaptersData: Data?
        if let url = URL(string: "\(Self.audnexusURL)/\(id)/chapters?region=us") {
            let (data, response) = try await client.get(url, limiter: audnexusLimiter)
            if response.statusCode != 404 {
                try Self.check(response)
                chaptersData = data
            }
        }
        return try AudibleResponse.release(book: book, chaptersData: chaptersData)
    }

    public func coverArt(releaseID: String) async throws -> Data? {
        guard AudibleResponse.isValidASIN(releaseID) else { throw SourceError.notFound }
        let book = try await fetchBook(releaseID)
        guard let url = AudibleResponse.coverURL(book.image) else {
            return nil
        }
        let (data, response) = try await client.get(
            url,
            limiter: nil,
            maxBytes: ResponseLimit.cover
        )
        if response.statusCode == 404 {
            return nil
        }
        try SourceError.check(response)
        return data
    }

    private func fetchBook(_ id: String) async throws -> AudibleResponse.Book {
        guard let url = URL(string: "\(Self.audnexusURL)/\(id)?region=us") else {
            throw SourceError.decode
        }
        let (data, response) = try await client.get(url, limiter: audnexusLimiter)
        try Self.check(response)
        return try AudibleResponse.book(from: data)
    }

    /// The shared mapping, plus 404 as `.notFound`.
    private static func check(_ response: HTTPURLResponse) throws {
        if response.statusCode == 404 { throw SourceError.notFound }
        try SourceError.check(response)
    }
}

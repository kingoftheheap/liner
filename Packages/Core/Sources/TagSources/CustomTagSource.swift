import Foundation
import MetaCore

/// `TagSource` that executes a user-authored, declarative `SourceDefinition` (M7c, SRC-03) —
/// the runtime that turns a definition into live HTTP requests, reached through an injected
/// `HTTPClient` so tests never touch the network (SRC-06). Mirrors `DiscogsSource`'s shape:
/// the secret is read live per request via a closure, never captured at init.
public struct CustomTagSource: TagSource {
    public static let maxResponseBytes = 10 * 1024 * 1024
    private static let maxCoverBytes = 5 * 1024 * 1024
    private static let unreservedCharacters: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~")
        return set
    }()

    private let definition: SourceDefinition
    private let client: HTTPClient
    private let secret: @Sendable () -> String?
    private let rateLimiter: RateLimiter

    public var id: String {
        definition.id
    }

    public var displayName: String {
        definition.displayName
    }

    public init(
        definition: SourceDefinition,
        client: HTTPClient,
        secret: @escaping @Sendable () -> String?,
        rateLimiter: RateLimiter? = nil
    ) {
        self.definition = definition
        self.client = client
        self.secret = secret
        self
            .rateLimiter = rateLimiter ??
            RateLimiter(interval: Self.effectiveInterval(for: definition))
    }

    /// A definition can request any `minRequestInterval`, including one below what
    /// `SourceDefinitionValidator` allows — the validator only reports that, it can't clamp.
    /// This is the one place a `RateLimiter` actually gets built from the definition, so it's
    /// the only place the clamp can take effect.
    static func effectiveInterval(for definition: SourceDefinition) -> TimeInterval {
        max(definition.minRequestInterval, SourceDefinitionValidator.minimumRequestInterval)
    }

    public func search(_ query: String) async throws -> [SourceSearchResult] {
        let json = try await requestJSON(
            spec: definition.search, placeholder: "query", value: query
        )
        let items = Self.filteredItems(
            definition.search.resultsPath.map { $0.resolveArray(json) } ?? [json],
            filter: definition.search.resultsFilter
        )
        return items.compactMap { Self.searchResult(from: $0, fields: definition.search.fields) }
    }

    public func release(_ id: String) async throws -> SourceRelease {
        let json = try await requestJSON(spec: definition.release, placeholder: "id", value: id)
        return releaseModel(id: id, json: json)
    }

    public func coverArt(releaseID: String) async throws -> Data? {
        guard let cover = definition.cover else {
            return nil
        }
        switch cover {
        case let .path(coverPath):
            let json = try await requestJSON(
                spec: definition.release, placeholder: "id", value: releaseID
            )
            guard let urlString = resolvedCoverURL(coverPath, json: json) else {
                return nil
            }
            return try await fetchCover(urlString: urlString)
        case let .template(template):
            return try await fetchCover(urlString: Self.substitute(
                template,
                placeholder: "id",
                value: releaseID
            ))
        }
    }

    // MARK: - release / search field resolution

    /// One search-result item as a candidate. "id" drives every later lookup (release/cover),
    /// so an item that can't produce one is useless rather than merely incomplete — it's
    /// dropped (`nil`) instead of becoming a `SourceSearchResult` with a blank id.
    public static func searchResult(
        from item: Any, fields: [String: FieldMapping]
    ) -> SourceSearchResult? {
        guard let id = resolvedString("id", fields: fields, in: item) else {
            return nil
        }
        return SourceSearchResult(
            id: id,
            title: resolvedString("title", fields: fields, in: item) ?? "",
            artist: resolvedString("artist", fields: fields, in: item) ?? "",
            date: resolvedString("date", fields: fields, in: item),
            trackCount: resolvedString("trackCount", fields: fields, in: item).flatMap(Int.init)
        )
    }

    private func releaseModel(id: String, json: Any) -> SourceRelease {
        let fields = definition.release.fields
        let title = Self.resolvedString("title", fields: fields, in: json) ?? ""
        let artist = Self.resolvedString("artist", fields: fields, in: json) ?? ""
        let date = Self.resolvedString("date", fields: fields, in: json)
        let items = Self.filteredItems(
            definition.release.resultsPath.map { $0.resolveArray(json) } ?? [],
            filter: definition.release.resultsFilter
        )
        let tracks = items.enumerated().map { index, item -> SourceTrack in
            let trackTitle = Self.resolvedString("track.title", fields: fields, in: item) ?? ""
            let trackArtist = Self.resolvedString("track.artist", fields: fields, in: item)
            let position = Self.resolvedString("track.position", fields: fields, in: item)
                .flatMap(Int.init) ?? (index + 1)
            let discNumber = Self.resolvedString("track.disc", fields: fields, in: item)
                .flatMap(Int.init) ?? 1
            return SourceTrack(
                position: position,
                title: trackTitle,
                artist: trackArtist,
                discNumber: discNumber
            )
        }
        return SourceRelease(
            id: id, title: title, artist: artist, date: date, tracks: tracks,
            coverArtAvailable: coverAvailable(json: json)
        )
    }

    private func coverAvailable(json: Any) -> Bool {
        guard let cover = definition.cover else {
            return false
        }
        switch cover {
        case let .path(coverPath):
            return resolvedCoverURL(coverPath, json: json) != nil
        case .template:
            return true
        }
    }

    /// A flat AND-list filter over `resultsPath`'s resolved array, applied *before* any
    /// index-based fallback (e.g. `track.position`'s sequential default) sees the array — an
    /// index computed against the pre-filter array would land on the wrong element once a
    /// leading/interspersed non-track entry (e.g. iTunes' lookup response mixing an album
    /// header into the track list) is discarded.
    public static func filteredItems(_ items: [Any], filter: [FilterCondition]) -> [Any] {
        guard !filter.isEmpty else {
            return items
        }
        return items.filter { item in
            filter.allSatisfy { condition in
                let elementValue = stringValue(condition.path.resolve(item)) ?? ""
                switch condition.op {
                case .equals:
                    return elementValue == condition.value
                case .notEquals:
                    return elementValue != condition.value
                }
            }
        }
    }

    /// Resolves a `.path` cover's URL and runs it through the transform pipeline, then enforces
    /// the URL invariant: scheme/host/port must be unchanged from the pre-transform URL, and the
    /// scheme must be https. A cover transform produces a URL the app then fetches — a different
    /// risk class than a `FieldMapping` transform, which only ever produces a tag value — so a
    /// definition can't rewrite an API-returned artwork URL to an arbitrary host. Failing the
    /// invariant makes the cover absent (`nil`), never a request to the rewritten host.
    private func resolvedCoverURL(_ coverPath: CoverPathSpec, json: Any) -> String? {
        guard let raw = Self.stringValue(coverPath.path.resolve(json)) else {
            return nil
        }
        let transformed = ValueTransform.apply(coverPath.transforms, to: raw)
        guard let originalURL = URL(string: raw), let transformedURL = URL(string: transformed)
        else {
            return nil
        }
        guard originalURL.scheme?.lowercased() == transformedURL.scheme?.lowercased(),
              originalURL.host?.caseInsensitiveCompare(transformedURL.host ?? "") == .orderedSame,
              originalURL.port == transformedURL.port,
              transformedURL.scheme?.lowercased() == "https"
        else {
            return nil
        }
        return transformed
    }

    /// Resolves one field by key: missing path, `null`, or a non-scalar value are all
    /// "absent" and fall through to `fallback` (or `nil` if there isn't one) — never an empty
    /// string. A present-but-blank value (`""` in the source JSON) is treated the same way, so
    /// a blank value never silently reaches the model.
    private static func resolvedString(_ key: String, fields: [String: FieldMapping],
                                       in json: Any) -> String?
    {
        fields[key].flatMap { resolvedString($0, in: json) }
    }

    /// One mapping's final value: path, then transforms, then the fallback rule above.
    public static func resolvedString(_ mapping: FieldMapping, in json: Any) -> String? {
        let raw = stringValue(mapping.path.resolve(json))
        let transformed = raw.map { ValueTransform.apply(mapping.transforms, to: $0) }
        if let transformed, !transformed.isEmpty {
            return transformed
        }
        return mapping.fallback
    }

    /// A JSON scalar as text: strings as-is, numbers via `NSNumber`, anything else `nil`.
    public static func stringValue(_ raw: Any?) -> String? {
        switch raw {
        case let string as String:
            string
        case let number as NSNumber:
            number.stringValue
        default:
            nil
        }
    }

    // MARK: - requests

    private func requestJSON(
        spec: RequestSpec, placeholder: String, value: String
    ) async throws -> Any {
        let data = try await sendRequest(spec: spec, placeholder: placeholder, value: value)
        guard let json = try? JSONSerialization.jsonObject(with: data) else {
            throw SourceError.decode
        }
        return json
    }

    private func sendRequest(
        spec: RequestSpec, placeholder: String, value: String
    ) async throws -> Data {
        let builtURL = try Self.buildURL(
            template: spec.urlTemplate,
            placeholder: placeholder,
            value: value
        )
        try Self.requireSecureScheme(builtURL)
        let (url, authHeader) = try Self.applyAuth(definition.auth, to: builtURL, secret: secret)
        let (data, response) = try await client.get(
            url, headers: Self.requestHeaders(spec, auth: authHeader), limiter: rateLimiter
        )
        try Self.checkCap(response: response, data: data, maxBytes: Self.maxResponseBytes)
        try SourceError.check(response)
        return data
    }

    private func fetchCover(urlString: String) async throws -> Data? {
        guard let builtURL = URL(string: urlString) else {
            return nil
        }
        try Self.requireSecureScheme(builtURL)
        // A `.path` cover URL comes from the API response body, and a `.template` one is
        // still user-authored but arbitrary — either way, the server (or, if a definition is
        // ever shared, its author) picks the host. Only attach the secret when that host
        // matches the release endpoint's own host, so a cover URL pointed at a foreign host
        // can't walk off with it — the same reasoning `DiscogsSource` applies by withholding
        // its token from the Discogs image CDN.
        let (url, authHeader): (URL, (name: String, value: String)?) =
            if isSameHost(builtURL, asTemplate: definition.release.urlTemplate) {
                try Self.applyAuth(definition.auth, to: builtURL, secret: secret)
            } else {
                (builtURL, nil)
            }
        let (data, response) = try await client.get(
            url, headers: authHeader.map { [$0] } ?? [], limiter: rateLimiter
        )
        if response.statusCode == 404 {
            return nil
        }
        try Self.checkCap(response: response, data: data, maxBytes: Self.maxCoverBytes)
        try SourceError.check(response)
        // Not checked as an image here: the app decodes every cover through
        // `CGImageSource` before staging it, and skips bytes that don't decode.
        return data
    }

    /// Static headers first, then the auth header, so the auth header wins over a static
    /// header of the same name.
    public static func requestHeaders(
        _ spec: RequestSpec, auth authHeader: (name: String, value: String)?
    ) -> [(name: String, value: String)] {
        spec.headers.map { (name: $0.key, value: $0.value) } + (authHeader.map { [$0] } ?? [])
    }

    /// Injects the definition's secret (a personal access token, read live so a Keychain
    /// update takes effect on the next request) as a header or query parameter. `secret` is
    /// called only when `auth` is set, so a source without auth never reads the Keychain
    /// (#48). A `required` secret that's missing throws `.http(401)`, before any request is
    /// built — the secret itself is never logged or included in any thrown error.
    public static func applyAuth(
        _ auth: AuthSpec?, to url: URL, secret: () -> String?
    ) throws -> (url: URL, header: (name: String, value: String)?) {
        guard let auth else {
            return (url, nil)
        }
        guard let secretValue = secret() else {
            if auth.required {
                throw SourceError.http(401)
            }
            return (url, nil)
        }
        let formatted = auth.format.replacingOccurrences(of: "{secret}", with: secretValue)
        switch auth.placement {
        case .header:
            return (url, (auth.name, formatted))
        case .query:
            guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
                throw SourceError.decode
            }
            var items = components.queryItems ?? []
            items.append(URLQueryItem(name: auth.name, value: formatted))
            components.queryItems = items
            guard let updated = components.url else {
                throw SourceError.decode
            }
            return (updated, nil)
        }
    }

    public static func requireSecureScheme(_ url: URL) throws {
        guard url.scheme?.lowercased() == "https" else {
            throw SourceError.decode
        }
    }

    private func isSameHost(_ url: URL, asTemplate urlTemplate: String) -> Bool {
        guard let templateHost = URL(string: urlTemplate)?.host else {
            return false
        }
        return url.host?.caseInsensitiveCompare(templateHost) == .orderedSame
    }

    /// Rejects an oversized response once it's already fully in memory — checked against both
    /// the advertised `Content-Length` and the actual byte count read, since the header is
    /// advisory and a hostile or broken server can omit or lie about it. This is a processing
    /// guard, not a download guard: `HTTPClient.fetch` has already read the whole body into
    /// memory by the time this runs, so a hostile server can still force that much memory use
    /// before the oversized response gets rejected here. Aborting mid-transfer would need
    /// streaming support in the `HTTPClient` protocol itself — a separate, larger change.
    public static func checkCap(response: HTTPURLResponse, data: Data, maxBytes: Int) throws {
        if let lengthHeader = response.value(forHTTPHeaderField: "Content-Length"),
           let declaredLength = Int(lengthHeader), declaredLength > maxBytes
        {
            throw SourceError.decode
        }
        guard data.count <= maxBytes else {
            throw SourceError.decode
        }
    }

    // MARK: - URL building

    private static func buildURL(template: String, placeholder: String, value: String) throws -> URL {
        guard let url = URL(string: substitute(template, placeholder: placeholder, value: value))
        else {
            throw SourceError.decode
        }
        return url
    }

    /// Percent-encodes `value` (unreserved characters only) and puts it in place of
    /// `{placeholder}` in `template`.
    public static func substitute(
        _ template: String, placeholder: String, value: String
    ) -> String {
        let encoded = value
            .addingPercentEncoding(withAllowedCharacters: Self.unreservedCharacters) ?? value
        return template.replacingOccurrences(of: "{\(placeholder)}", with: encoded)
    }
}

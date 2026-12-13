import Foundation
import MetaCore

/// Thin seam over the network so `TagSource` clients (Discogs, MusicBrainz) can
/// be tested against a fake without touching `URLSession`.
public protocol HTTPClient: Sendable {
    func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

extension HTTPClient {
    /// The GET every source sends: wait on `limiter` (if any), tag the request with Liner's
    /// `User-Agent`, then set `headers` in order (a later header replaces an earlier one of
    /// the same name). Returns the raw response so each source applies its own status rules.
    public func get(
        _ url: URL, headers: [(name: String, value: String)] = [], limiter: RateLimiter?
    ) async throws -> (Data, HTTPURLResponse) {
        try await limiter?.waitTurn()
        var request = URLRequest(url: url)
        request.setValue(
            "Liner/\(MetaCore.version) ( https://github.com/kingoftheheap/liner )",
            forHTTPHeaderField: "User-Agent"
        )
        for header in headers {
            request.setValue(header.value, forHTTPHeaderField: header.name)
        }
        return try await fetch(request)
    }
}

extension SourceError {
    /// The shared status mapping: 200 passes, 429 is `.rateLimited`, anything else `.http`.
    public static func check(_ response: HTTPURLResponse) throws {
        switch response.statusCode {
        case 200: return
        case 429: throw SourceError.rateLimited
        default: throw SourceError.http(response.statusCode)
        }
    }
}

/// Real network implementation, wrapping `URLSession.shared`.
public struct URLSessionHTTPClient: HTTPClient {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(
                for: request,
                delegate: HTTPSRedirectGuard()
            )
            guard let httpResponse = response as? HTTPURLResponse else {
                throw SourceError.decode
            }
            return (data, httpResponse)
        } catch let error as URLError where error.code == .notConnectedToInternet {
            throw SourceError.offline
        }
    }
}

/// Refuses to follow a redirect to a non-HTTPS URL, and strips every header but a small
/// safe allowlist when a redirect crosses to a different host. `URLSession` follows
/// redirects automatically and forwards the headers set on the original request, so without
/// this a server a custom source (M7c) definition points at could either 302 to `http://`
/// and leak the request in cleartext, or 302 to an unrelated `https://` host and receive
/// whatever header the definition's `auth.name` names — a user-chosen name this shared guard
/// has no way to recognize, since it's reused by MusicBrainz, Discogs, and every custom
/// source alike. Passing `nil` to the completion handler tells `URLSession` not to follow the
/// redirect at all (used only for the scheme downgrade); the redirect response itself is then
/// delivered as the final response, so the caller sees a non-2xx status rather than the
/// redirected content. A same-host redirect (e.g. bare domain to a versioned path) is
/// followed with every header intact.
final class HTTPSRedirectGuard: NSObject, URLSessionTaskDelegate {
    /// Headers with no secret-bearing potential, safe to forward across hosts. `User-Agent`
    /// must survive so MusicBrainz's Cover Art Archive redirect — which legitimately crosses
    /// to an archive.org host — keeps satisfying MusicBrainz's terms-of-service requirement.
    private static let crossHostSafeHeaders: Set<String> = [
        "user-agent", "accept", "accept-language", "accept-encoding", "content-type",
    ]

    func urlSession(
        _: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard request.url?.scheme?.lowercased() == "https" else {
            completionHandler(nil)
            return
        }
        guard let newHost = request.url?.host,
              let originalHost = task.originalRequest?.url?.host,
              newHost.caseInsensitiveCompare(originalHost) == .orderedSame
        else {
            completionHandler(Self.strippingUnsafeHeaders(from: request))
            return
        }
        completionHandler(request)
    }

    private static func strippingUnsafeHeaders(from request: URLRequest) -> URLRequest {
        var stripped = request
        let headerNames = Array(stripped.allHTTPHeaderFields?.keys ?? [String: String]().keys)
        for name in headerNames where !crossHostSafeHeaders.contains(name.lowercased()) {
            stripped.setValue(nil, forHTTPHeaderField: name)
        }
        return stripped
    }
}

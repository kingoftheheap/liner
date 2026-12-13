import Foundation
import Testing
@testable import TagSources

/// `HTTPSRedirectGuard` is shared plumbing inside `URLSessionHTTPClient`, added for M7c: a
/// custom source's definition can point at a server that 302s to `http://`, and `URLSession`
/// follows redirects (forwarding headers, including any auth secret) automatically. These
/// tests drive the delegate callback directly, without a real network round trip, since a
/// mocked `HTTPClient` can't model a mid-request redirect.
@Test func redirectToHTTPSIsFollowed() async throws {
    let guardian = HTTPSRedirectGuard()
    let originalURL = try #require(URL(string: "https://example.com/original"))
    let task = URLSession.shared.dataTask(with: originalURL)
    let response = try #require(
        HTTPURLResponse(url: originalURL, statusCode: 302, httpVersion: nil, headerFields: nil)
    )
    let redirectedURL = try #require(URL(string: "https://example.com/redirected"))
    let newRequest = URLRequest(url: redirectedURL)

    let followed = await withCheckedContinuation { continuation in
        guardian.urlSession(
            URLSession.shared, task: task, willPerformHTTPRedirection: response,
            newRequest: newRequest
        ) { request in
            continuation.resume(returning: request)
        }
    }
    #expect(followed?.url == newRequest.url)
}

@Test func redirectToHTTPIsRefused() async throws {
    let guardian = HTTPSRedirectGuard()
    let originalURL = try #require(URL(string: "https://example.com/original"))
    let task = URLSession.shared.dataTask(with: originalURL)
    let response = try #require(
        HTTPURLResponse(url: originalURL, statusCode: 302, httpVersion: nil, headerFields: nil)
    )
    let insecureURL = try #require(URL(string: "http://evil.example.com/leak"))
    let newRequest = URLRequest(url: insecureURL)

    let followed = await withCheckedContinuation { continuation in
        guardian.urlSession(
            URLSession.shared, task: task, willPerformHTTPRedirection: response,
            newRequest: newRequest
        ) { request in
            continuation.resume(returning: request)
        }
    }
    #expect(followed == nil)
}

/// Same scheme, different host: neither existing test above distinguishes this from a
/// scheme downgrade, since both vary the scheme too. This is the cross-host auth-leak case
/// Ruling 16 already rejected for cover URLs — the guard must still follow the redirect
/// (breaking it would break MusicBrainz's legitimate archive.org cover redirect) but the
/// auth header must not survive the hop.
@Test func crossHostRedirectStripsAuthHeader() async throws {
    let guardian = HTTPSRedirectGuard()
    let originalURL = try #require(URL(string: "https://a.example/original"))
    let task = URLSession.shared.dataTask(with: originalURL)
    let response = try #require(
        HTTPURLResponse(url: originalURL, statusCode: 302, httpVersion: nil, headerFields: nil)
    )
    let crossHostURL = try #require(URL(string: "https://b.example/redirected"))
    var newRequest = URLRequest(url: crossHostURL)
    newRequest.setValue("Bearer SENTINEL-secret", forHTTPHeaderField: "X-API-Key")
    newRequest.setValue("Liner/test", forHTTPHeaderField: "User-Agent")

    let followed = await withCheckedContinuation { continuation in
        guardian.urlSession(
            URLSession.shared, task: task, willPerformHTTPRedirection: response,
            newRequest: newRequest
        ) { request in
            continuation.resume(returning: request)
        }
    }
    let result = try #require(followed)
    #expect(result.url == crossHostURL)
    #expect(result.value(forHTTPHeaderField: "X-API-Key") == nil)
    #expect(result.value(forHTTPHeaderField: "User-Agent") == "Liner/test")
}

/// Same host, different path: the auth header must survive — this is the common case (a
/// server redirecting its own bare domain to a versioned or canonical path) and the one
/// nothing before this fix wave ever exercised without also changing the scheme.
@Test func sameHostRedirectKeepsAuthHeader() async throws {
    let guardian = HTTPSRedirectGuard()
    let originalURL = try #require(URL(string: "https://a.example/original"))
    let task = URLSession.shared.dataTask(with: originalURL)
    let response = try #require(
        HTTPURLResponse(url: originalURL, statusCode: 302, httpVersion: nil, headerFields: nil)
    )
    let sameHostURL = try #require(URL(string: "https://a.example/v2/redirected"))
    var newRequest = URLRequest(url: sameHostURL)
    newRequest.setValue("Bearer SENTINEL-secret", forHTTPHeaderField: "X-API-Key")

    let followed = await withCheckedContinuation { continuation in
        guardian.urlSession(
            URLSession.shared, task: task, willPerformHTTPRedirection: response,
            newRequest: newRequest
        ) { request in
            continuation.resume(returning: request)
        }
    }
    let result = try #require(followed)
    #expect(result.value(forHTTPHeaderField: "X-API-Key") == "Bearer SENTINEL-secret")
}

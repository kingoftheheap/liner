# M7b — Discogs online tag source + credential storage

**Status:** approved design, pre-implementation
**Date:** 2026-07-05
**Requirements:** SRC-01 (Discogs lookup/import + cover) and the auth half of SRC-06 (API authentication, rate limits, terms). Builds on M7a.

## Goal

Add Discogs as a second `TagSource` so the existing search → match → apply pipeline works against Discogs, authenticated with a user-supplied personal access token stored securely in the macOS Keychain. Reuses M7a's `HTTPClient`, `RateLimiter`, `SourceRelease`/`SourceTrack` models, `ReleaseMatcher`, and `LibraryModel.applyReleaseMatch` unchanged — the only genuinely new pieces are the Discogs client, the credential store, and the token-entry UI.

M7c (custom user-defined sources, SRC-03) is a separate spec.

## Non-goals (M7b)

- OAuth 1.0a. Discogs supports a personal access token that the user generates at discogs.com/settings/developers; that is the whole auth story for M7b.
- Custom sources (→ M7c).
- Respecting Discogs' rate-limit *response headers* (`X-Discogs-Ratelimit-*`). The fixed 1 req/sec limiter plus `429 → SourceError.rateLimited` is sufficient for a single-user desktop app.
- A file-based credential fallback. `CredentialStore` is a protocol, so swapping to a `0600` file later is a drop-in change, but M7b ships only the Keychain implementation.

## Architecture

New pieces live in `TagSources` (engine) and `App` (UI). Dependency direction is unchanged.

```
TagSources (→ MetaCore)
├── CredentialStore            protocol: get/set/delete a secret string by account key
│   └── KeychainCredentialStore    kSecClassGenericPassword, no access group
├── DiscogsSource              conforms to TagSource; search/release/coverArt
│                              (injects HTTPClient + RateLimiter + a token provider)
└── DiscogsResponse            private Codable DTOs → SourceSearchResult/SourceRelease

App
├── Features/Preferences/SettingsView   Discogs token field (→ CredentialStore)
└── Features/TagSourcesUI/TagSourceSheet source picker (MusicBrainz / Discogs)
    (LibraryModel exposes the available sources, building Discogs with the stored token)
```

### Components

**`CredentialStore`** — a small `Sendable` protocol:
```
func token(for account: String) -> String?
func setToken(_ token: String, for account: String) throws
func deleteToken(for account: String) throws
```
`KeychainCredentialStore` implements it with the Security framework: `SecItemCopyMatching` / `SecItemAdd` / `SecItemUpdate` / `SecItemDelete` on a `kSecClassGenericPassword` item whose `kSecAttrService` is a constant (`"com.liner.credentials"`) and `kSecAttrAccount` is the passed account key (e.g. `"discogs"`). No access group (works without entitlements/sandbox). Errors become a typed `CredentialError`. Tests use an in-memory mock conforming to `CredentialStore`; the real Keychain is never touched in CI.

**`DiscogsSource`** — conforms to the existing `TagSource` (`id = "discogs"`, `displayName = "Discogs"`). Constructed with `(client: HTTPClient, token: @Sendable () -> String?, rateLimiter: RateLimiter = RateLimiter(interval: 1.0))` — the token is read lazily per request (via a closure over the credential store) so a token entered while the app runs takes effect without rebuilding the source.
- `search(query)` → `GET https://api.discogs.com/database/search?q=<enc>&type=release&per_page=25`.
- `release(id)` → `GET https://api.discogs.com/releases/<id>`.
- `coverArt(releaseID:)` → read the release's primary image `resource_url`, then GET those bytes (nil if the release has no images).
- Every request: `await rateLimiter.waitTurn()`; set `User-Agent: Liner/<MetaCore.version> ( https://github.com/kingoftheheap/liner )`; if a token exists, set `Authorization: Discogs token=<token>`. Status handling: 200 → decode; 401 → `SourceError.http(401)` (bad/expired token); 429 → `SourceError.rateLimited`; 404 (cover) → nil; other non-200 → `SourceError.http(status)`. A `nil` token still allows unauthenticated search (Discogs permits it at a lower limit) but is expected to be rare — see UI.

**Discogs → domain mapping.** Discogs release JSON has `title`, `artists: [{name}]`, `year: Int?`, `tracklist: [{position, title}]`, `images: [{type, resource_url}]`. Map: `SourceRelease.artist` = joined `artists[].name` (drop Discogs' `(N)` disambiguation suffixes and the `join` field), `title` = `title`, `date` = `year.map(String.init)`, `tracks` = tracklist entries with a non-heading `position` (skip index tracks / headings where `position` is empty), numbered sequentially, `discNumber` parsed from `position` when it's like `"2-3"` else 1, `coverArtAvailable` = has a `primary`/first image. Search results (`results: [{id, title, year, cover_image, ...}]`) map to `SourceSearchResult`: Discogs' `title` is usually `"Artist - Album"`, so split on the first `" - "` into artist/title (fallback: whole string as title, empty artist); `date` = `year`; `trackCount` = nil (search doesn't include it).

### UI

**Settings scene** (`Settings { SettingsView() }` in the app, opened with ⌘,). A "Tag Sources" section: a `SecureField`/`TextField` for the Discogs token, a "Get a token" link to discogs.com/settings/developers, and Save / Clear buttons that write/delete via the `CredentialStore`. Shows whether a token is currently set (not the token value).

**Source picker** in `TagSourceSheet`: a `Picker` (MusicBrainz / Discogs) at the top. The available sources come from `LibraryModel` (which builds `DiscogsSource` with a token-provider closure over its `CredentialStore`). **Discogs is offered only when a token is set**; when it isn't, the picker shows Discogs disabled with a caption "Add a Discogs token in Settings (⌘,)". Selecting a source swaps which `any TagSource` the sheet drives; everything downstream (search/results/preview/apply) is unchanged from M7a.

## Data flow

Identical to M7a once a source is chosen: `source.search → source.release → ReleaseMatcher.plan → LibraryModel.applyReleaseMatch`. The only additions are (a) the source picker selecting the `any TagSource`, and (b) `DiscogsSource` reading its token from the credential store per request.

## Error handling (SRC-06)

- Reuse `SourceError`. Add no new cases if possible; 401 surfaces as `http(401)`. The sheet's `friendly(_:)` maps `http(401)` for a Discogs source to "Discogs rejected the token — check it in Settings," and `rateLimited` to the existing message.
- No partial apply on failure (unchanged).
- `CredentialError` (Keychain failures) surfaces only in the Settings UI as "Couldn't save the token."

## Testing

- **Fixtures** (`Packages/Core/Tests/TagSourcesTests/Fixtures/`): `discogs-search.json`, `discogs-release.json`, and a small cover byte fixture (reuse the existing `pixel.png`).
- **Unit (TagSourcesTests, no network, no real Keychain):**
  - Discogs decoding: search JSON → `[SourceSearchResult]` (artist/title split, year); release JSON → `SourceRelease` (artists joined, tracklist → tracks skipping headings, cover availability).
  - `DiscogsSource` against a mock `HTTPClient`: search/release/cover happy paths; token present → `Authorization: Discogs token=` header set; missing image → cover nil; 401 → `http(401)`; 429 → `rateLimited`; User-Agent present.
  - `CredentialStore`: an in-memory mock round-trips set/get/delete; a `DiscogsSource` built over it sends the stored token.
- **App integration (LinerTests):** reuse the existing `applyReleaseMatch` test — no new apply logic. A small test that `LibraryModel` exposes Discogs among available sources only when its (injected mock) `CredentialStore` holds a token.
- CI stays offline and never touches the Keychain. A manual live smoke test (real Discogs token) is performed before merge, mirroring M7a.

## Verification gate

`make test` (Discogs decode + source-with-mock + credential mock) and `make test-app` (source availability) green; `make build` launches; a manual live Discogs lookup with a real token applies per-track. Satisfies SRC-01 + the auth half of SRC-06.

## Risks

- **Ad-hoc signing + Keychain:** unsigned/ad-hoc builds have an unstable code identity, so macOS may prompt "allow access" on rebuilds. Acceptable for dev; a stable installed build prompts once. The `CredentialStore` protocol is the escape hatch to a `0600` file if needed.
- **Discogs JSON variety:** `tracklist` includes heading/index rows with empty `position`, and `artists` carry `(N)` suffixes and `join` phrases — fixtures pin the parsing; keep decoders tolerant of missing optional fields.
- **Discogs terms:** requires a descriptive `User-Agent` and authenticated requests for the higher rate limit — both handled. Images are on a separate CDN host (`i.discogs.com`); `URLSession` follows the `resource_url` normally.

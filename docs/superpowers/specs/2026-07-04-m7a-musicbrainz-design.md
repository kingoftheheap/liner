# M7a — Online Tag Sources: MusicBrainz end-to-end

**Status:** approved design, pre-implementation
**Date:** 2026-07-04
**Requirements:** SRC-02, SRC-04, SRC-05, SRC-06 (one provider). Roadmap gate: "match a release to a folder and apply per-track."

## Goal

Search MusicBrainz for a release, let the user pick one, match the release's tracks to the currently selected files, preview the changes, and apply metadata + front cover art per track through the existing editing model (dirty → Save). One provider, no credentials — proving the whole search → match → apply pipeline before Discogs (M7b) adds credential complexity.

This is the first slice of M7. Discogs + secure credential storage (M7b) and custom sources (M7c) are separate specs.

## Non-goals (M7a)

- Discogs, credentials/Keychain, OAuth (→ M7b).
- Custom/user-defined sources (→ M7c).
- A full configurable source→local field-mapping matrix. M7a applies a fixed common field set with per-field on/off toggles.
- AcoustID / audio fingerprinting.

## Architecture

All networking lives behind an injectable seam so the pipeline is unit-testable with fixtures and never hits the live API in CI.

```
TagSources  (Swift package target, depends on MetaCore)
├── HTTPClient            protocol: fetch(URLRequest) async throws -> (Data, HTTPURLResponse)
│   └── URLSessionHTTPClient   production impl
├── RateLimiter           serial min-interval gate (~1 req/sec for MusicBrainz)
├── Models                SourceSearchResult, SourceRelease, SourceTrack  (Sendable, Equatable)
├── MusicBrainzSource     conforms to TagSource; search / release / coverArt
│                         (injects HTTPClient + RateLimiter + a User-Agent string)
└── ReleaseMatcher        pure: [SourceTrack] + [LoadedTrack] -> MatchPlan

App/Features/TagSourcesUI
├── TagSourceSheet        search box, results list, release detail, match preview, Apply
└── (LibraryModel glue)   applyReleaseMatch -> applyFieldEdits + setCover
```

Module dependency direction is unchanged: `TagSources → MetaCore`; `App → TagKit, MetaCore, TagSources`. The matcher depends on `MetaCore` (`TrackTags`/`LoadedTrack`) and the source models, so it belongs in `TagSources`.

### Components

**`HTTPClient`** — a one-method protocol returning bytes + response. The production `URLSessionHTTPClient` wraps `URLSession`. Tests inject a stub returning fixture `Data` and a synthesized `HTTPURLResponse` (status code) per URL, so decoding, error handling, and matching are all exercised offline.

**`RateLimiter`** — an `actor` that enforces a minimum interval between requests (default 1.0s). `MusicBrainzSource` awaits it before each request. Injectable interval (tests use 0).

**Models** (all `Sendable`, `Equatable`, `Codable` for fixture round-trips):
- `SourceSearchResult { id, title, artist, date?, trackCount?, score? }` — a release candidate.
- `SourceRelease { id, title, artist, date?, tracks: [SourceTrack], coverArtAvailable: Bool }`.
- `SourceTrack { position: Int, title, artist?, discNumber: Int }`.

**`MusicBrainzSource`** — conforms to the existing `TagSource` (`id = "musicbrainz"`, `displayName = "MusicBrainz"`). Methods:
- `search(_ query: String) async throws -> [SourceSearchResult]` — `/ws/2/release?query=…&fmt=json`.
- `release(_ id: String) async throws -> SourceRelease` — `/ws/2/release/{id}?inc=recordings+artist-credits&fmt=json`.
- `coverArt(releaseID: String) async throws -> Data?` — Cover Art Archive `https://coverartarchive.org/release/{id}/front`; nil on 404.
Each request goes through the rate limiter and sets a descriptive `User-Agent` per MusicBrainz policy (SRC-06): `Liner/<MetaCore.version> ( https://github.com/kingoftheheap/liner )`. The contact is the project repo URL (an unsigned local app has no other stable contact); it's a constant in `MusicBrainzSource`.

**`ReleaseMatcher`** (pure, no I/O):
```
static func plan(release: SourceRelease, files: [LoadedTrack]) -> MatchPlan
```
- Align source tracks to files: if every file has a usable `tracknumber`, pair by number; otherwise pair by list order.
- Compute a per-pair confidence from normalized title similarity (a low score is surfaced, not blocking).
- If counts differ, pair the 1:1 matches and list the leftover files/tracks as **unmatched**. Unmatched files receive no edits.
- Returns `MatchPlan { pairs: [(file: URL, track: SourceTrack, confidence: Double)], unmatchedFiles: [URL], unmatchedTracks: [SourceTrack] }`.

### Applied fields (fixed set, each toggleable in the preview)

`TITLE` (per track), `ARTIST`, `ALBUM`, `ALBUMARTIST`, `DATE` (year), `TRACKNUMBER`, `DISCNUMBER`, `GENRE`, plus front **cover art**. The sheet derives per-file before→after values from the matched `SourceTrack` + release; toggles exclude a field globally. Nothing is applied to an unmatched file.

## Data flow

1. User selects files → opens the Tag Sources sheet.
2. Query prefilled from the selection's common `ARTIST` + `ALBUM` (editable); user can edit and search.
3. `MusicBrainzSource.search` → results list; user picks a release.
4. `MusicBrainzSource.release` fetches tracks; `coverArt` fetches the front image if the toggle is on and art is available.
5. `ReleaseMatcher.plan` aligns tracks to files.
6. Preview: per-file before→after rows, per-field on/off toggles, cover toggle, and manual re-pair/skip for mismatches.
7. Apply → `LibraryModel.applyReleaseMatch`: builds `[FieldEdit]` for the enabled fields across matched files and calls `applyFieldEdits` (one undoable action), plus `editing.setCover` per matched file when the cover toggle is on. Dirty → Save writes through the existing backup + atomic path.

## Error handling (SRC-06)

- All source errors are typed (`SourceError`: `offline`, `rateLimited`, `http(status)`, `decode`, `notFound`).
- The sheet shows a readable message and stays open; no partial apply on failure.
- Rate limiter serializes requests; a lookup is at most 3 calls (search + release + cover).

## Testing

- **Fixtures** (committed under `Packages/Core/Tests/TagSourcesTests/Fixtures/`): a MusicBrainz search response, a release-with-recordings response, and a small Cover Art Archive image (reuse the 1×1 PNG).
- **Unit (TagSourcesTests, no network):**
  - Decoding: search JSON → `[SourceSearchResult]`; release JSON → `SourceRelease` (tracks, disc numbers, artist credit).
  - `MusicBrainzSource` against a mock `HTTPClient`: search/release/cover happy paths; `notFound` cover → nil; non-200 → typed error; User-Agent header present.
  - `ReleaseMatcher`: exact-by-number, by-order, count-mismatch (unmatched lists), fuzzy low-confidence flag.
- **App integration (LinerTests):** feed a `LibraryModel` a fake source (or a mock-backed `MusicBrainzSource`), apply a matched release to fixture files, assert on-disk tags + cover after Save.
- CI stays offline; the real network is exercised only by manual `make run`.

## Verification gate

`make test` (package: decoding + matcher + source-with-mock) and `make test-app` (apply end-to-end) green; `make build` launches; a manual `make run` performs one real MusicBrainz lookup and applies it. Matches the roadmap gate.

## Risks

- MusicBrainz JSON is verbose and nests artist credits / media / tracks — fixtures pin the exact parsing; keep the decoders tolerant of missing optional fields.
- Rate limit: keep to ≤3 requests per lookup; the limiter is mandatory, not best-effort.
- Cover Art Archive can 302-redirect to a CDN; the `HTTPClient` must follow redirects (URLSession does by default) — the mock returns the final bytes directly.

# M7a — MusicBrainz Online Tag Source Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Search MusicBrainz for a release, match its tracks to the selected files, preview, and apply metadata + front cover art per track through the existing editing model.

**Architecture:** All networking sits behind an injectable `HTTPClient` so the pipeline is unit-tested with committed fixtures and never hits the live API in CI. `TagSources` holds the models, the MusicBrainz client, a rate limiter, and a pure `ReleaseMatcher`; the app adds a sheet and a `LibraryModel` apply seam that reuses `applyFieldEdits` + `setCover`.

**Tech Stack:** Swift 6, `URLSession`, Swift Testing, existing `MetaCore`/`TagKit`/`App` targets.

**Spec:** `docs/superpowers/specs/2026-07-04-m7a-musicbrainz-design.md`

## Global Constraints

- Apple Silicon only (arm64); minimum macOS 15; unsigned / ad-hoc only. No new third-party dependencies.
- Swift 6 `complete` strict concurrency; models are `Sendable`; no data races. No force-unwraps in `TagSources`/`MetaCore`. Prefer typed errors.
- All source I/O behind the injected `HTTPClient`; CI never touches the network.
- MusicBrainz `User-Agent`: `Liner/<MetaCore.version> ( https://github.com/kingoftheheap/liner )`; ≤ 3 requests per lookup; 1 req/sec rate limit.
- TDD: failing test first, watch it fail, minimal code, watch it pass, commit. Run `make fmt` before each commit. Reference requirement IDs (SRC-02/04/05/06) in commit messages.
- New package files live under `Packages/Core/Sources/TagSources/`; package tests under `Packages/Core/Tests/TagSourcesTests/`; run with `swift test --package-path Packages/Core`.

## File Structure

- `Packages/Core/Sources/TagSources/SourceModels.swift` — `SourceSearchResult`, `SourceRelease`, `SourceTrack`, `SourceError`.
- `Packages/Core/Sources/TagSources/MusicBrainzResponse.swift` — private `Codable` DTOs matching MB JSON + mapping to domain models.
- `Packages/Core/Sources/TagSources/HTTPClient.swift` — `HTTPClient` protocol + `URLSessionHTTPClient`.
- `Packages/Core/Sources/TagSources/RateLimiter.swift` — `actor RateLimiter`.
- `Packages/Core/Sources/TagSources/MusicBrainzSource.swift` — `MusicBrainzSource: TagSource`; registered in `TagSourceRegistry`.
- `Packages/Core/Sources/TagSources/ReleaseMatcher.swift` — `MatchPlan`, `ReleaseMatcher.plan(...)`, title-similarity helper.
- `Packages/Core/Tests/TagSourcesTests/…` — decoding, source-with-mock, matcher tests + `Fixtures/`.
- `App/Features/FileList/LibraryModel.swift` — add `applyReleaseMatch(_:fields:includeCover:)`.
- `App/Features/TagSourcesUI/TagSourceSheet.swift` — the search/preview/apply sheet.
- `App/LinerApp.swift` — toolbar entry + sheet presentation.
- `AppTests/LibraryModelIntegrationTests.swift` — apply-a-match end-to-end.

---

### Task 1: Source models + MusicBrainz decoding

**Files:**
- Create: `Packages/Core/Sources/TagSources/SourceModels.swift`
- Create: `Packages/Core/Sources/TagSources/MusicBrainzResponse.swift`
- Create: `Packages/Core/Tests/TagSourcesTests/DecodingTests.swift`
- Create fixtures: `Packages/Core/Tests/TagSourcesTests/Fixtures/mb-search.json`, `Fixtures/mb-release.json`

**Interfaces:**
- Produces:
  - `struct SourceSearchResult: Sendable, Equatable { let id: String; let title: String; let artist: String; let date: String?; let trackCount: Int?; let score: Int? }`
  - `struct SourceTrack: Sendable, Equatable { let position: Int; let title: String; let artist: String?; let discNumber: Int }`
  - `struct SourceRelease: Sendable, Equatable { let id: String; let title: String; let artist: String; let date: String?; let tracks: [SourceTrack]; let coverArtAvailable: Bool }`
  - `enum SourceError: Error, Equatable { case offline, rateLimited, http(Int), decode, notFound }`
  - `enum MusicBrainzResponse { static func searchResults(from: Data) throws -> [SourceSearchResult]; static func release(from: Data) throws -> SourceRelease }` (throws `SourceError.decode`)

- [ ] **Step 1: Add the fixtures.** Create trimmed but real MB JSON. `mb-search.json` = a `/ws/2/release?query=…&fmt=json` body with a `releases` array of 2 entries (each `id`, `title`, `date`, `track-count`, `score`, `artist-credit[].name`). `mb-release.json` = a `/ws/2/release/{id}?inc=recordings+artist-credits&fmt=json` body with `id`, `title`, `date`, `artist-credit`, `media[].tracks[]` (each `position`, `title`, optional `artist-credit`), `cover-art-archive.front = true`. Keep 3 tracks. (Copy real shapes from the MusicBrainz API docs; commit as fixtures.)

- [ ] **Step 2: Write the failing decode test.**

```swift
import Foundation
import Testing
@testable import TagSources

private func fixture(_ name: String) throws -> Data {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)")
    return try Data(contentsOf: url)
}

@Test func decodesSearchResults() throws {
    let results = try MusicBrainzResponse.searchResults(from: fixture("mb-search.json"))
    #expect(results.count == 2)
    #expect(results[0].artist.isEmpty == false)
    #expect(results[0].trackCount != nil)
}

@Test func decodesReleaseWithTracks() throws {
    let release = try MusicBrainzResponse.release(from: fixture("mb-release.json"))
    #expect(release.tracks.count == 3)
    #expect(release.tracks[0].position == 1)
    #expect(release.coverArtAvailable)
    #expect(release.artist.isEmpty == false)
}
```

- [ ] **Step 3: Run it — expect failure.** `swift test --package-path Packages/Core --filter DecodingTests` → FAIL (`MusicBrainzResponse` not found).

- [ ] **Step 4: Write `SourceModels.swift`** with the four types from Interfaces (plain structs/enum, no logic).

- [ ] **Step 5: Write `MusicBrainzResponse.swift`.** Private `Codable` DTOs mirroring the JSON (`Search { releases: [SearchRelease] }`, `SearchRelease { id, title, date?, trackCount? (CodingKey "track-count"), score?, artistCredit? }`, `ReleaseDetail { id, title, date?, artistCredit, media: [Medium], coverArtArchive? }`, `Medium { position?, tracks: [TrackDTO] }`, `TrackDTO { position, title, artistCredit? }`). Map artist-credit arrays to a joined name (`joinphrase`-aware join, else concatenate names). Map `media` index+1 → `discNumber`. Wrap `JSONDecoder` errors as `SourceError.decode`.

- [ ] **Step 6: Run tests — expect pass.** `swift test --package-path Packages/Core --filter DecodingTests` → PASS.

- [ ] **Step 7: `make fmt` and commit.**

```bash
make fmt
git add Packages/Core/Sources/TagSources Packages/Core/Tests/TagSourcesTests
git commit -m "SRC-02: MusicBrainz search/release models + decoding"
```

---

### Task 2: HTTPClient seam, RateLimiter, error mapping

**Files:**
- Create: `Packages/Core/Sources/TagSources/HTTPClient.swift`
- Create: `Packages/Core/Sources/TagSources/RateLimiter.swift`
- Create: `Packages/Core/Tests/TagSourcesTests/RateLimiterTests.swift`

**Interfaces:**
- Produces:
  - `protocol HTTPClient: Sendable { func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) }`
  - `struct URLSessionHTTPClient: HTTPClient` (wraps `URLSession.shared`; maps `URLError.notConnectedToInternet` → `SourceError.offline`)
  - `actor RateLimiter { init(interval: TimeInterval, now: @Sendable () -> TimeInterval, sleep: @Sendable (TimeInterval) async -> Void); func waitTurn() async }` — with a convenience `init(interval:)` using wall clock + `Task.sleep`.

- [ ] **Step 1: Write the failing RateLimiter test** (deterministic via injected clock + recorded sleeps).

```swift
import Foundation
import Testing
@testable import TagSources

@Test func rateLimiterSpacesRequests() async {
    var t = 0.0
    let slept = Recorder()
    let limiter = RateLimiter(interval: 1.0, now: { t }, sleep: { await slept.record($0) })
    await limiter.waitTurn()                 // first: no wait
    t = 0.3
    await limiter.waitTurn()                 // 0.7s since last fire → sleep ~0.7
    let waits = await slept.values
    #expect(waits.count == 1)
    #expect(abs(waits[0] - 0.7) < 0.001)
}

actor Recorder { var values: [Double] = []; func record(_ v: Double) { values.append(v) } }
```

- [ ] **Step 2: Run it — expect failure.** `swift test --package-path Packages/Core --filter RateLimiterTests` → FAIL.

- [ ] **Step 3: Implement `RateLimiter`.** Track `lastFireAt`; on `waitTurn`, if `now() - lastFireAt < interval`, `await sleep(interval - elapsed)`; then set `lastFireAt = now()` (after the sleep, recompute with `now()`; with the injected static clock the test asserts the requested sleep amount). Provide the wall-clock convenience init (`now: { Date().timeIntervalSinceReferenceDate }`, `sleep: { try? await Task.sleep(for: .seconds($0)) }`).

- [ ] **Step 4: Implement `HTTPClient.swift`** (protocol + `URLSessionHTTPClient` doing `try await session.data(for:)`, casting the response to `HTTPURLResponse`, translating `URLError` offline → `SourceError.offline`).

- [ ] **Step 5: Run tests — expect pass.** PASS.

- [ ] **Step 6: `make fmt` and commit** (`SRC-06: HTTP client seam + rate limiter`).

---

### Task 3: MusicBrainzSource against a mock client

**Files:**
- Create: `Packages/Core/Sources/TagSources/MusicBrainzSource.swift`
- Modify: `Packages/Core/Sources/TagSources/TagSource.swift` (register in `TagSourceRegistry.builtIn`)
- Create: `Packages/Core/Tests/TagSourcesTests/MusicBrainzSourceTests.swift`
- Add fixture: `Fixtures/pixel.png` (1×1 PNG bytes)

**Interfaces:**
- Consumes: `HTTPClient`, `RateLimiter`, `MusicBrainzResponse`, `SourceModels`.
- Produces:
  - `struct MusicBrainzSource: TagSource { init(client: HTTPClient, rateLimiter: RateLimiter = RateLimiter(interval: 1.0)); var id: String { "musicbrainz" }; var displayName: String { "MusicBrainz" }; func search(_ query: String) async throws -> [SourceSearchResult]; func release(_ id: String) async throws -> SourceRelease; func coverArt(releaseID: String) async throws -> Data? }`

- [ ] **Step 1: Write the failing test** with a mock `HTTPClient` mapping URL substrings → fixture data + status.

```swift
@Test func searchAndReleaseAndCoverGoThroughClient() async throws {
    let mock = MockHTTP(routes: [
        "/ws/2/release?": (try fixture("mb-search.json"), 200),
        "/ws/2/release/": (try fixture("mb-release.json"), 200),
        "coverartarchive.org": (try fixture("pixel.png"), 200),
    ])
    let source = MusicBrainzSource(client: mock, rateLimiter: RateLimiter(interval: 0))
    let results = try await source.search("adele 25")
    #expect(results.count == 2)
    let release = try await source.release(results[0].id)
    #expect(release.tracks.count == 3)
    let cover = try await source.coverArt(releaseID: release.id)
    #expect(cover != nil)
    #expect(mock.lastUserAgent?.contains("Liner/") == true)
}

@Test func coverArtReturnsNilOn404() async throws {
    let mock = MockHTTP(routes: ["coverartarchive.org": (Data(), 404)])
    let source = MusicBrainzSource(client: mock, rateLimiter: RateLimiter(interval: 0))
    #expect(try await source.coverArt(releaseID: "x") == nil)
}

@Test func nonSuccessStatusThrows() async {
    let mock = MockHTTP(routes: ["/ws/2/release?": (Data(), 503)])
    let source = MusicBrainzSource(client: mock, rateLimiter: RateLimiter(interval: 0))
    await #expect(throws: SourceError.self) { _ = try await source.search("x") }
}
```

(Define `MockHTTP: HTTPClient` in the test file: matches the first route whose key is a substring of `request.url!.absoluteString`, records `request.value(forHTTPHeaderField: "User-Agent")`, returns a synthesized `HTTPURLResponse` with the given status.)

- [ ] **Step 2: Run it — expect failure.** FAIL (`MusicBrainzSource` not found).

- [ ] **Step 3: Implement `MusicBrainzSource`.** Build `URLRequest`s (percent-encode the query; `fmt=json`; `inc=recordings+artist-credits`; set `User-Agent`), `await rateLimiter.waitTurn()` before each `client.fetch`, check `response.statusCode` (200 → decode; 404 on cover → nil; else `SourceError.http(status)`), decode via `MusicBrainzResponse`. Cover: GET `https://coverartarchive.org/release/{id}/front`, return bytes on 200, nil on 404.

- [ ] **Step 4: Register** `MusicBrainzSource(client: URLSessionHTTPClient())` in `TagSourceRegistry.builtIn`.

- [ ] **Step 5: Run tests — expect pass.** PASS.

- [ ] **Step 6: `make fmt` and commit** (`SRC-02/06: MusicBrainz client behind injected HTTP + rate limit`).

---

### Task 4: ReleaseMatcher (pure)

**Files:**
- Create: `Packages/Core/Sources/TagSources/ReleaseMatcher.swift`
- Create: `Packages/Core/Tests/TagSourcesTests/ReleaseMatcherTests.swift`

**Interfaces:**
- Consumes: `SourceRelease`, `SourceTrack` (TagSources), `LoadedTrack`, `TrackTags`, `TagKey` (MetaCore).
- Produces:
  - `struct MatchPair: Sendable, Equatable { let fileURL: URL; let track: SourceTrack; let confidence: Double }`
  - `struct MatchPlan: Sendable, Equatable { let pairs: [MatchPair]; let unmatchedFiles: [URL]; let unmatchedTracks: [SourceTrack] }`
  - `enum ReleaseMatcher { static func plan(release: SourceRelease, files: [LoadedTrack]) -> MatchPlan }`

- [ ] **Step 1: Write failing tests** — by-number, by-order, mismatch, fuzzy confidence.

```swift
@Test func matchesByTrackNumberWhenPresent() {
    let files = [track("/m/b.mp3", ["TITLE": ["Hello"], "TRACKNUMBER": ["2"]]),
                 track("/m/a.mp3", ["TITLE": ["Intro"], "TRACKNUMBER": ["1"]])]
    let release = SourceRelease(id: "r", title: "X", artist: "A", date: "2015",
        tracks: [st(1, "Intro"), st(2, "Hello")], coverArtAvailable: false)
    let plan = ReleaseMatcher.plan(release: release, files: files)
    #expect(plan.pairs.first { $0.fileURL.lastPathComponent == "a.mp3" }?.track.position == 1)
    #expect(plan.pairs.first { $0.fileURL.lastPathComponent == "b.mp3" }?.track.position == 2)
    #expect(plan.unmatchedFiles.isEmpty && plan.unmatchedTracks.isEmpty)
}

@Test func matchesByOrderWhenNoTrackNumbers() {
    let files = [track("/m/1.mp3", ["TITLE": ["A"]]), track("/m/2.mp3", ["TITLE": ["B"]])]
    let release = SourceRelease(id: "r", title: "X", artist: "A", date: nil,
        tracks: [st(1, "A"), st(2, "B")], coverArtAvailable: false)
    #expect(ReleaseMatcher.plan(release: release, files: files).pairs.count == 2)
}

@Test func reportsUnmatchedOnCountMismatch() {
    let files = [track("/m/1.mp3", ["TITLE": ["A"]])]
    let release = SourceRelease(id: "r", title: "X", artist: "A", date: nil,
        tracks: [st(1, "A"), st(2, "B")], coverArtAvailable: false)
    let plan = ReleaseMatcher.plan(release: release, files: files)
    #expect(plan.pairs.count == 1)
    #expect(plan.unmatchedTracks.map(\.position) == [2])
}

@Test func lowTitleSimilarityLowersConfidence() {
    let files = [track("/m/1.mp3", ["TITLE": ["Totally Different"]])]
    let release = SourceRelease(id: "r", title: "X", artist: "A", date: nil,
        tracks: [st(1, "Hello")], coverArtAvailable: false)
    #expect(ReleaseMatcher.plan(release: release, files: files).pairs[0].confidence < 0.5)
}
```

(Helpers `track(_:_:)` returns `LoadedTrack`; `st(_:_:)` returns `SourceTrack(position:title:artist:nil,discNumber:1)`.)

- [ ] **Step 2: Run — expect failure.** FAIL.

- [ ] **Step 3: Implement `ReleaseMatcher`.** If every file has a parseable `TagKey.track` number, sort files by it and pair with the source track of equal position; else pair by index order. Confidence = normalized similarity between the file's current `TITLE` and the source track title (`1 - levenshtein/maxLen`, empty file title → 0.5 neutral). Leftover files/tracks → unmatched. Include a private `similarity(_:_:) -> Double` (lowercased, trimmed).

- [ ] **Step 4: Run — expect pass.** PASS.

- [ ] **Step 5: `make fmt` and commit** (`SRC-05: album→track matcher`).

---

### Task 5: LibraryModel apply seam

**Files:**
- Modify: `App/Features/FileList/LibraryModel.swift` (add MARK: Online sources)
- Modify: `AppTests/LibraryModelIntegrationTests.swift`

**Interfaces:**
- Consumes: `MatchPlan`, `SourceRelease`, `applyFieldEdits`, `editing.setCover`.
- Produces:
  - `struct ReleaseFieldOptions: Sendable { var title, artist, album, albumArtist, date, track, disc, genre: Bool; static var all: ReleaseFieldOptions }`
  - `func applyReleaseMatch(_ plan: MatchPlan, release: SourceRelease, fields: ReleaseFieldOptions, cover: Data?)` — builds `[FieldEdit]` for enabled fields on matched files (title/track from the paired `SourceTrack`; artist/album/albumArtist/date/genre from the release), calls `applyFieldEdits`, and stages `cover` via `editing.setCover` per matched file when non-nil. Unmatched files untouched.

- [ ] **Step 1: Write the failing app integration test.**

```swift
@MainActor @Test func applyingReleaseMatchWritesTagsAndCover() async throws {
    let dir = try Harness.tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
    let a = try Harness.copy("sample.mp3", to: dir, named: "1.mp3")
    let b = try Harness.copy("sample.mp3", to: dir, named: "2.mp3")
    let model = Harness.model(backupIn: dir)
    await model.loadFiles([a, b]); model.selection = [a, b]

    let release = SourceRelease(id: "r", title: "25", artist: "Adele", date: "2015-11-20",
        tracks: [SourceTrack(position: 1, title: "Hello", artist: nil, discNumber: 1),
                 SourceTrack(position: 2, title: "Water", artist: nil, discNumber: 1)],
        coverArtAvailable: true)
    let plan = ReleaseMatcher.plan(release: release, files: model.tracks)
    model.applyReleaseMatch(plan, release: release, fields: .all, cover: Harness.png)
    await model.saveChanges()

    #expect(TagStore.read(url: a)?.tags.first(TagKey.album) == "25")
    #expect(TagStore.read(url: a)?.tags.first(TagKey.date) == "2015")   // year only
    #expect(Set([a, b].compactMap { TagStore.read(url: $0)?.tags.first(TagKey.title) }) == ["Hello", "Water"])
    #expect(TagStore.readCover(url: a)?.data == Harness.png)
}
```

- [ ] **Step 2: Run — expect failure.** `make test-app` → FAIL (`applyReleaseMatch` missing). (Add `import TagSources` to the test file.)

- [ ] **Step 3: Implement `ReleaseFieldOptions` + `applyReleaseMatch`.** For each `MatchPair`: emit enabled edits — `TITLE=[track.title]`, `TRACKNUMBER=[String(track.position)]`, `DISCNUMBER=[String(track.discNumber)]`, `ARTIST=[release.artist]`, `ALBUM=[release.title]`, `ALBUMARTIST=[release.artist]`, `DATE=[String(release.date?.prefix(4) ?? "")]` (skip if empty), `GENRE` only if a release genre exists (none in M7a → skip). Call `applyFieldEdits(edits)`; if `cover != nil`, `editing.setCover(.set(data:cover,mimeType:Self.mimeType(for:cover)), targets: [pair.fileURL])` for each pair, then `Task { await refreshCoverPreview() }`.

- [ ] **Step 4: Run — expect pass.** `make test-app` → PASS.

- [ ] **Step 5: `make fmt` and commit** (`SRC-04: apply a matched release through the editing model`).

---

### Task 6: Tag Sources sheet + toolbar

**Files:**
- Create: `App/Features/TagSourcesUI/TagSourceSheet.swift`
- Modify: `App/LinerApp.swift` (toolbar button + `.sheet`)

**Interfaces:**
- Consumes: `MusicBrainzSource`/`URLSessionHTTPClient`, `ReleaseMatcher`, `LibraryModel.applyReleaseMatch`, `ReleaseFieldOptions`.
- Produces: `struct TagSourceSheet: View { init(model: LibraryModel, source: any TagSource = MusicBrainzSource(client: URLSessionHTTPClient())) }`.

- [ ] **Step 1: Build the sheet** with `@State` phases: `.search` (TextField prefilled from `model` common ARTIST+ALBUM, Search button → `Task { results = try await source.search(query) }`, error text on throw), `.results` (list of `SourceSearchResult`, pick → `Task { release = try await source.release(id); cover = includeCover ? try? await source.coverArt(releaseID:id) : nil; plan = ReleaseMatcher.plan(...) }`), `.preview` (per-file before→after rows from `plan.pairs`, `ReleaseFieldOptions` toggles, cover toggle, unmatched list, Apply → `model.applyReleaseMatch(...)` + dismiss). Keep `MusicBrainzSource` cast to `MusicBrainzSource` for `release`/`coverArt` (protocol only guarantees id/displayName — see note).

- [ ] **Step 2: Add a "Get Tags" toolbar button** in `ContentView` opening the sheet (`@State private var showingTagSource`), disabled when `model.tracks.isEmpty`.

- [ ] **Step 3: Build + launch.** `make build` succeeds; `make run`, load a folder, open Get Tags, do one real MusicBrainz search, pick a release, verify the preview and Apply. (SwiftUI view verified manually per project convention.)

- [ ] **Step 4: `make fmt` and commit** (`SRC-04: Tag Sources sheet (search → pick → preview → apply)`).

> **Note for Task 6:** the seed `TagSource` protocol only exposes `id`/`displayName`. M7a's sheet needs `search`/`release`/`coverArt`. Either (a) widen the `TagSource` protocol to include these async methods (preferred — it's the real abstraction M7b/Discogs will also implement), or (b) keep the sheet typed to `MusicBrainzSource` concretely. Choose (a): add `search`/`release`/`coverArt` to the `TagSource` protocol in Task 3 and have `MusicBrainzSource` satisfy it. Update the Task 3 registration/tests accordingly.

---

## Self-Review

**Spec coverage:** SRC-02 (Tasks 1,3) · SRC-04 search→pick→map→apply (Tasks 5,6) · SRC-05 matching (Task 4) · SRC-06 auth-none/rate-limit/User-Agent (Tasks 2,3). Cover art via CAA (Tasks 3,5,6). Fixed field set + toggles (Task 5 `ReleaseFieldOptions`, Task 6 UI). All spec sections map to a task.

**Placeholder scan:** none — every code step shows real signatures/tests. Fixtures are described concretely (Task 1 Step 1).

**Type consistency:** `SourceRelease`/`SourceTrack`/`SourceSearchResult`/`SourceError` defined in Task 1 and used unchanged in 3–6; `MatchPlan`/`MatchPair` defined in Task 4 and consumed in 5–6; `HTTPClient`/`RateLimiter` in Task 2 consumed in 3; `applyReleaseMatch`/`ReleaseFieldOptions` in Task 5 consumed in 6. The Task 6 note resolves the `TagSource` protocol widening so the sheet's `search`/`release`/`coverArt` calls have a defined home (fold into Task 3).

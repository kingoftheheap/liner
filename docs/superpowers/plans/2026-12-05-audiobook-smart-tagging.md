# Audiobook Smart Tagging Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add an "Audible (audiobooks)" source to the Get Tags sheet that fills book-level tags plus per-file chapter titles and track numbers, checking each file against its chapter by audio duration.

**Architecture:** The tag engine starts reporting audio duration (`LoadedTrack.durationMs`). A new `AudibleSource: TagSource` searches Audible's catalog and builds a `SourceRelease` from Audnexus book + chapter data (chapters carry `durationMs`). `ReleaseMatcher` gains a duration path (DP alignment, fit flags, "book-level only" fallback) used only for audiobook releases where every file and chapter has a duration; all other sources keep today's behaviour. `LibraryModel.applyReleaseMatch` and `TagSourceSheet` gain narrator, per-row include checkboxes, filename-count track numbers, and book-level-only apply.

**Tech Stack:** Swift 6 (strict concurrency), SwiftUI/AppKit, TagLib 2.x via `TagKitC`, Swift Testing, SwiftPM + XcodeGen.

**Spec:** `docs/superpowers/specs/2026-12-05-audiobook-smart-tagging-design.md` (issue #33). Read it before starting any task.

## Global Constraints

- Apple Silicon only, macOS 15 floor, Swift 6 `SWIFT_STRICT_CONCURRENCY: complete`; new models are `Sendable` value types.
- `TagSources` stays Foundation-only. Cover bytes are decoded in the app layer (`LibraryModel.isDecodableImage`) before `setCover`.
- All network access through the injected `HTTPClient`; tests use fixtures and `MockHTTP`, never the live network.
- One `RateLimiter(interval: 1.0)` per host (Audible, Audnexus). `User-Agent` = `"Liner/\(MetaCore.version) ( https://github.com/kingoftheheap/liner )"` on every request.
- US marketplace only: `https://api.audible.com/1.0/catalog/products`, `https://api.audnex.us/books/{asin}?region=us`, `https://api.audnex.us/books/{asin}/chapters?region=us`.
- No force-unwraps in `TagKit` / `MetaCore` / `TagSources` production code.
- MusicBrainz, Discogs and custom-source behaviour must not change: existing tests stay green unmodified.
- Blank source values never emit an edit (existing guard in `applyReleaseMatch`).
- All writes go through `EditingState` → Save → `TagStore.write`; nothing in this feature writes to disk directly.
- Fit test: `|fileMs − expectedMs| ≤ max(6000, chapterMs × 0.02)`, where `expectedMs = chapterMs − introMs` for the first chapter, `chapterMs − outroMs` for the last chapter, else `chapterMs`.
- "Book-level only" when fewer than half of the files fit (`fitCount * 2 < files.count`).
- Narrator → `COMPOSER`, narrators joined `", "`. Author(s) → `ARTIST` and `ALBUMARTIST`, joined `", "`. Album = full book title, "Title: Subtitle" (changed from title-only after manual testing). Disc is never written for audiobook releases.
- Commit messages reference `#33`. Run `make fmt` before each commit. Work on branch `feature-audiobook-smart-tagging`.

## Review Focus

1. **Unpadded filenames** (`book-1.mp3 … book-10.mp3`, no tags): files must pair in numeric order, not path order. Test: Task 4 `durationPathOrdersByTrailingFilenameNumber`.
2. **An Audible release where one file's duration is unreadable** (`durationMs == nil`): no crash; matcher falls back to the existing order path with `fits == nil` (shown as "length unknown"), not the duration path. Test: Task 4 `missingFileDurationFallsBackToOrderPath`.
3. **Chapter titles with typographic characters** ("2. Celia’s Land", curly apostrophe): must reach disk byte-for-byte. Test: Task 5 `audiobookChapterTitlesKeepUnicode`.
4. **Search results missing optional fields** (no `authors`, no `release_date`, no `subtitle`): decode to `""` / `nil`, never throw. Test: Task 3 `searchToleratesMissingOptionalFields`.
5. **Re-running Get Tags on an already-tagged audiobook** (files have Track tags): the duration path still runs, ordered by Track tag, so a shifted match is still caught. Test: Task 4 `durationPathRunsWhenFilesHaveTrackTags`.

---

### Task 1: Audio duration from the tag engine

**Files:**
- Modify: `Packages/Core/Sources/TagKitC/include/TagKitC.h` (the header in `include/`), `Packages/Core/Sources/TagKitC/TagKitC.cpp`
- Modify: `Packages/Core/Sources/TagKit/TagFile.swift`, `Packages/Core/Sources/TagKit/TagStore.swift:84-96`
- Modify: `Packages/Core/Sources/MetaCore/TrackTags.swift` (`LoadedTrack`)
- Test: `Packages/Core/Tests/TagKitTests/TagKitTests.swift`

**Interfaces:**
- Produces: C `long long tk_duration_ms(TKFile *f)` (−1 when no audio properties); `TagFile.durationMs: Int?` (nil when < 0); `LoadedTrack.durationMs: Int?` with init `LoadedTrack(url:tags:isDirty:durationMs:)`, `durationMs` defaulting to `nil` so existing call sites compile; `TagStore.read(url:)` fills it.

- [ ] **Step 1: Create the branch**

```bash
git switch -c feature-audiobook-smart-tagging
```

- [ ] **Step 2: Write the failing test** in `TagKitTests.swift`

```swift
@Test(arguments: Fixtures.all)
func reportsPositiveDuration(fixture: String) throws {
    let path = try Fixtures.copyToTemp(fixture)
    defer { try? FileManager.default.removeItem(atPath: path) }
    let track = try #require(TagStore.read(url: URL(fileURLWithPath: path)))
    #expect((track.durationMs ?? 0) > 0, "\(fixture)")
}
```

- [ ] **Step 3: Run it to verify it fails**

Run: `swift test --package-path Packages/Core --filter reportsPositiveDuration`
Expected: compile error, `LoadedTrack` has no member `durationMs`.

- [ ] **Step 4: Implement**

`tk_duration_ms`: `f->ref.audioProperties()` → `lengthInMilliseconds()`, `-1` when null. `tk_open` already constructs `FileRef(path)`, which reads audio properties by default (Average) — do not change the constructor. Add `durationMs` to `TagFile`, `LoadedTrack`, and set it in `TagStore.read`.

- [ ] **Step 5: Run the tests**

Run: `make test`
Expected: all green, including the 8 `reportsPositiveDuration` cases and the existing round-trip/preserve tests.

- [ ] **Step 6: Commit**

```bash
make fmt
git add Packages/Core docs/superpowers
git commit -m "#33: read audio duration from TagLib into LoadedTrack"
```

(This first commit also carries the spec and this plan.)

---

### Task 2: Filename hints (trailing number, search query)

**Files:**
- Create: `Packages/Core/Sources/MetaCore/FilenameHints.swift`
- Test: `Packages/Core/Tests/MetaCoreTests/FilenameHintsTests.swift`

**Interfaces:**
- Produces: `public enum FilenameHints { public static func trailingNumber(_ url: URL) -> Int?; public static func searchQuery(from urls: [URL]) -> String? }`

- [ ] **Step 1: Write the failing tests**

```swift
@Test func trailingNumberFromStem() {
    #expect(FilenameHints.trailingNumber(URL(fileURLWithPath: "/a/sample-title-27.mp3")) == 27)
    #expect(FilenameHints.trailingNumber(URL(fileURLWithPath: "/a/book_03.m4a")) == 3)
    #expect(FilenameHints.trailingNumber(URL(fileURLWithPath: "/a/book 7.mp3")) == 7)
    #expect(FilenameHints.trailingNumber(URL(fileURLWithPath: "/a/book.mp3")) == nil)
    #expect(FilenameHints.trailingNumber(URL(fileURLWithPath: "/a/2001.mp3")) == nil) // no separator → not a count
}

@Test func searchQueryFromSlugFilenames() {
    let urls = (1 ... 3).map { URL(fileURLWithPath: String(format:
        "/d/sample-title-a-sample-subtitle-%02d.mp3", $0)) }
    #expect(FilenameHints.searchQuery(from: urls) ==
        "sample title a sample subtitle")
}

@Test func searchQueryEdgeCases() {
    #expect(FilenameHints.searchQuery(from: []) == nil)
    #expect(FilenameHints.searchQuery(from: [URL(fileURLWithPath: "/d/Some_Book.mp3")]) == "Some Book")
    #expect(FilenameHints.searchQuery(from: [URL(fileURLWithPath: "/d/-01.mp3")]) == nil) // nothing left
}
```

- [ ] **Step 2: Run to verify failure**

Run: `swift test --package-path Packages/Core --filter FilenameHints`
Expected: compile error, `FilenameHints` not found.

- [ ] **Step 3: Implement** `FilenameHints`

`trailingNumber`: stem matches `[-_ ](\d+)$` → Int. `searchQuery`: first URL's stem, strip `[-_ ]\d+$`, replace `-`/`_` with spaces, collapse whitespace, trim; nil if empty. Plain `NSRegularExpression`/`String` work is fine (fixed patterns, not user input).

- [ ] **Step 4: Run tests** — `swift test --package-path Packages/Core --filter FilenameHints` → PASS.

- [ ] **Step 5: Commit** — `make fmt`; `git commit -m "#33: filename hints for track count and search query"`.

---

### Task 3: Source models + `AudibleSource`

**Files:**
- Modify: `Packages/Core/Sources/TagSources/SourceModels.swift`
- Create: `Packages/Core/Sources/TagSources/AudibleSource.swift`, `Packages/Core/Sources/TagSources/AudibleResponse.swift`
- Modify: `Packages/Core/Sources/TagSources/TagSource.swift` (`TagSourceRegistry.builtIn`)
- Create fixtures: `Packages/Core/Tests/TagSourcesTests/Fixtures/audible-search.json`, `audnexus-book.json`, `audnexus-chapters.json`, `audnexus-chapters-missing.json`
- Test: `Packages/Core/Tests/TagSourcesTests/AudibleSourceTests.swift`

**Interfaces:**
- Produces (all with defaults so existing call sites compile unchanged):
  - `SourceTrack(position:title:artist:discNumber:durationMs: Int? = nil)`
  - `public struct DurationTrim: Sendable, Equatable { public let introMs: Int; public let outroMs: Int }`
  - `SourceRelease(id:title:artist:date:tracks:coverArtAvailable:narrators: [String] = [], isAudiobook: Bool = false, durationTrim: DurationTrim? = nil)`
  - `public struct AudibleSource: TagSource` — `init(client: HTTPClient, audibleLimiter: RateLimiter = RateLimiter(interval: 1.0), audnexusLimiter: RateLimiter = RateLimiter(interval: 1.0))`, `id == "audible"`, `displayName == "Audible (audiobooks)"`.

- [ ] **Step 1: Capture fixtures** (live, one time; then trim `description`/`summary` fields to keep files small)

```bash
cd Packages/Core/Tests/TagSourcesTests/Fixtures
UA='Liner/dev ( https://github.com/kingoftheheap/liner )'
curl -s -A "$UA" 'https://api.audible.com/1.0/catalog/products?keywords=sample%20title&num_results=3&products_sort_by=Relevance&response_groups=contributors,product_attrs,media' > audible-search.json
curl -s -A "$UA" 'https://api.audnex.us/books/B000000042?region=us' > audnexus-book.json
curl -s -A "$UA" 'https://api.audnex.us/books/B000000042/chapters?region=us' > audnexus-chapters.json
curl -s -A "$UA" 'https://api.audnex.us/books/B000000000/chapters?region=us' > audnexus-chapters-missing.json
```

Expected: the chapters fixture has 27 chapters, first "Opening Credits", last "Credits", `brandIntroDurationMs` 3970, `brandOutroDurationMs` 4945. Check the status/body of the missing-ASIN call and note it in a test comment.

- [ ] **Step 2: Write the failing tests** (use the existing `MockHTTP` actor from `MusicBrainzSourceTests.swift` and the file-private `fixture(_:)` helper pattern)

```swift
@Test func searchMapsProducts() async throws {
    let mock = MockHTTP(routes: ["/1.0/catalog/products": (try fixture("audible-search.json"), 200)])
    let results = try await AudibleSource(client: mock).search("sample title")
    let first = try #require(results.first)
    #expect(first.id == "B000000042")
    #expect(first.title == "Sample Title: A Sample Subtitle")
    #expect(first.artist == "Sam Author")
    #expect(first.date == "2026-01-15")
    #expect(await mock.lastUserAgent?.hasPrefix("Liner/") == true)
}

@Test func searchToleratesMissingOptionalFields() async throws {
    let json = Data(#"{"products":[{"asin":"X1","title":"Bare"}]}"#.utf8)
    let results = try await AudibleSource(client: MockHTTP(routes: ["/1.0/catalog/products": (json, 200)])).search("bare")
    #expect(results == [SourceSearchResult(id: "X1", title: "Bare", artist: "", date: nil, trackCount: nil, score: nil)])
}

@Test func releaseBuildsChaptersWithDurations() async throws {
    let mock = MockHTTP(routes: [
        "/chapters": (try fixture("audnexus-chapters.json"), 200),
        "/books/B000000042": (try fixture("audnexus-book.json"), 200),
    ])
    let release = try await AudibleSource(client: mock).release("B000000042")
    #expect(release.title == "Sample Title: A Sample Subtitle") // full title (changed after manual testing)
    #expect(release.artist == "Sam Author")
    #expect(release.narrators == ["Sam Author"])
    #expect(release.date == "2026-01-15T00:00:00.000Z")
    #expect(release.isAudiobook)
    #expect(release.durationTrim == DurationTrim(introMs: 3970, outroMs: 4945))
    #expect(release.tracks.count == 27)
    #expect(release.tracks[5].title == "Introduction: Getting Started")
    #expect(release.tracks[5].position == 6)
    #expect(release.tracks.allSatisfy { $0.durationMs != nil && $0.discNumber == 1 })
    #expect(release.coverArtAvailable)
}

@Test func releaseWithoutChapterListHasZeroTracks() async throws { /* chapters route → audnexus-chapters-missing.json with its real status; expect tracks.isEmpty, title still set */ }
@Test func coverArtFetchesImageURLFromBook() async throws { /* book route + "m.media-amazon.com" host route → PNG bytes; expect bytes returned */ }
@Test func mapsHTTPErrors() async throws { /* search 429 → SourceError.rateLimited; 500 → .http(500); garbage body → .decode; book 404 → .notFound */ }
```

(Route keys: register `"/chapters"` before `"/books/…"` — `MockHTTP` takes the first substring match.)

- [ ] **Step 3: Run to verify failure** — `swift test --package-path Packages/Core --filter AudibleSource` → compile errors.

- [ ] **Step 4: Implement** models, `AudibleResponse` (Decodable shapes; every non-ID field optional), and `AudibleSource`.
  - `search`: query items `keywords`, `num_results=20`, `products_sort_by=Relevance`, `response_groups=contributors,product_attrs,media`. Title = `title` + `": " + subtitle` when subtitle present. Artist = author names joined `", "`. Date = `release_date`.
  - `release`: book request then chapters request (2 requests). Title = book `title` only. Chapters → `SourceTrack(position: index + 1, title:, artist: nil, discNumber: 1, durationMs: lengthMs)`. A chapters response that isn't 200 or has no `chapters` array → zero tracks, `durationTrim` nil; a book response 404 → `.notFound`.
  - `coverArt`: book request → `image` URL → GET; 404 → nil; no `image` → nil.
  - Status mapping as in `MusicBrainzSource`: 404 `.notFound`, 429 `.rateLimited`, other non-200 `.http(code)`, decode failure `.decode`.
  - Add `AudibleSource(client: URLSessionHTTPClient())` to `TagSourceRegistry.builtIn` after MusicBrainz.

- [ ] **Step 5: Run tests** — `make test` → all green (existing MusicBrainz/Discogs/custom tests unchanged).

- [ ] **Step 6: Commit** — `make fmt`; `git commit -m "#33: Audible/Audnexus audiobook tag source"`.

---

### Task 4: Duration-aware `ReleaseMatcher`

**Files:**
- Modify: `Packages/Core/Sources/TagSources/ReleaseMatcher.swift`
- Test: `Packages/Core/Tests/TagSourcesTests/ReleaseMatcherDurationTests.swift` (new file; leave `ReleaseMatcherTests.swift` untouched)

**Interfaces:**
- Consumes: `LoadedTrack.durationMs` (Task 1), `FilenameHints.trailingNumber` (Task 2), `SourceTrack.durationMs`, `SourceRelease.isAudiobook`, `SourceRelease.durationTrim` (Task 3).
- Produces:
  - `MatchPair` gains `public let fits: Bool?` (nil on the non-duration path).
  - `public enum MatchMode: Sendable, Equatable { case byTagsOrOrder, byDuration, bookLevelOnly(BookLevelReason) }`
  - `public enum BookLevelReason: Sendable, Equatable { case noChapters, chaptersDoNotFit }`
  - `MatchPlan` gains `public let mode: MatchMode` and `public let orderedFiles: [URL]` (files in matcher order; used for track fallback).
  - `ReleaseMatcher.plan(release:files:)` signature unchanged.

Mode selection, in order:
1. `release.isAudiobook && release.tracks.isEmpty` → `.bookLevelOnly(.noChapters)`, `pairs == []`.
2. `release.isAudiobook` and every track and every file has a duration → duration path.
3. Otherwise → today's code, `mode = .byTagsOrOrder`, `fits = nil`, `orderedFiles` = the files in the order that code used.

Duration path:
- Order files: by Track tag if every file has a unique numeric one; else by `FilenameHints.trailingNumber` if every file has one (ties → path); else by path.
- DP alignment for any counts (equal counts too, so a missing chapter plus an extra file doesn't shift pairs) over (ordered files × chapters): pairing cost = `min(1, |fileMs − expectedMs| / max(expectedMs, 1000))`, skip-a-file and skip-a-chapter cost a fixed penalty (start at 0.5; tune until the tests below pass). Skipped chapters → `unmatchedTracks`, skipped files → `unmatchedFiles`.
- `fits` from the Global Constraints fit test; `confidence = fits ? 1.0 : 0.3`.
- If `fitCount * 2 < files.count` → `.bookLevelOnly(.chaptersDoNotFit)`, `pairs == []`, `unmatchedTracks == []`, `unmatchedFiles == []`; else `.byDuration`.

- [ ] **Step 1: Write the failing tests.** Fixture data: the 27 sample durations (seconds) `[18,13,6,14,384,2141,6,3121,3274,4105,6,3247,2660,630,1967,3056,2873,6,1097,1652,1892,999,1128,2318,632,1356,87]` and chapter lengths `[23,14,6,15,384,2142,6,3122,3274,4106,7,3247,2661,631,1968,3057,2873,6,1097,1653,1892,1000,1129,2318,633,1356,92]` with trim (3970, 4945). Files named `book-NN.mp3`, no tags.

```swift
@Test func sampleBookAllFit()                       // 27 vs 27 → .byDuration, 27 pairs, all fits == true, file 06 ↔ position 6
@Test func missingChapterAlignsWithoutShift()        // drop file 02 (13 s) → 26 pairs, unmatchedTracks titles == ["PDF Enhancement Notice"], file 06 still ↔ position 6
@Test func extraFileIsUnmatched()                    // insert a 300 s file after file 05 → unmatchedFiles == [that URL], others still pair correctly
@Test func mergedChapterIsFlagged()                  // replace files 08+09 with one 6395 s file → that pair fits == false, one extra unmatched track, mode .byDuration
@Test func wholeBookFileIsBookLevelOnly()            // one 38707 s file → mode == .bookLevelOnly(.chaptersDoNotFit), pairs.isEmpty, orderedFiles == [file]
@Test func multiChapterPartsAreBookLevelOnly()       // 5 files each summing ~5 consecutive chapters → .bookLevelOnly(.chaptersDoNotFit)
@Test func zeroChapterAudiobookIsBookLevelOnly()     // isAudiobook, tracks [] → .bookLevelOnly(.noChapters), orderedFiles in filename-number order
@Test func durationPathOrdersByTrailingFilenameNumber() // files book-1 … book-10 passed in path order (1,10,2,…) → pairs ordered 1…10 by chapter position, all fit
@Test func durationPathRunsWhenFilesHaveTrackTags()  // TRACKNUMBER tag order is the reverse of path order; tags 08/09 swapped in durations (close lengths, so alignment keeps them paired) → mode .byDuration, every pair's tag == position, the swapped pair(s) have fits == false
@Test func missingFileDurationFallsBackToOrderPath() // one file durationMs nil → mode == .byTagsOrOrder, all fits == nil
@Test func musicReleaseWithoutDurationsUnchanged()   // MusicBrainz-shaped release (no durationMs) → mode .byTagsOrOrder; pairs equal to what the pre-change matcher produced for the same input
@Test func missingChapterPlusExtraFileDoesNotShift() // drop file 02, insert a 300 s file after file 05 (27 vs 27) → file 06 ↔ position 6, the 300 s file unmatched, "PDF Enhancement Notice" unmatched
@Test func nonAudiobookWithDurationsUsesTagOrOrderPath() // non-audiobook release, all durations present → mode .byTagsOrOrder
@Test func halfFitBoundary()                         // 4 files: 2 fit → .byDuration; 1 fits → .bookLevelOnly(.chaptersDoNotFit)
```

- [ ] **Step 2: Run to verify failure** — `swift test --package-path Packages/Core --filter ReleaseMatcher` → compile errors (no `mode`/`fits`).

- [ ] **Step 3: Implement** per the mode selection and duration path above. Keep the existing non-duration code path's logic intact; only add `mode`, `fits: nil`, and `orderedFiles`.

- [ ] **Step 4: Run tests** — `make test` → all green, existing `ReleaseMatcherTests.swift` unmodified and passing.

- [ ] **Step 5: Commit** — `make fmt`; `git commit -m "#33: duration-aware chapter matching with book-level fallback"`.

---

### Task 5: Apply path + source registration (`LibraryModel`)

**Files:**
- Modify: `App/Features/FileList/LibraryModel.swift` (`ReleaseFieldOptions` ~543, `applyReleaseMatch` ~561, `availableSources` ~702)
- Test: `AppTests/LibraryModelIntegrationTests.swift`

**Interfaces:**
- Consumes: `MatchPlan.mode/orderedFiles`, `MatchPair.fits` (Task 4); `SourceRelease.narrators/isAudiobook` (Task 3); `FilenameHints.trailingNumber` (Task 2).
- Produces:
  - `ReleaseFieldOptions.narrator: Bool = true`
  - `func applyReleaseMatch(_ plan: MatchPlan, release: SourceRelease, fields: ReleaseFieldOptions, cover: Data?, includedFiles: Set<URL>? = nil)` — `nil` means every pair is included (existing callers unchanged).
  - `availableSources` lists `AudibleSource` right after MusicBrainz, always.

Behaviour (only when `release.isAudiobook`; music releases keep today's code path exactly):
- Book-level fields for every file in `plan.orderedFiles` (or every paired file in `.byDuration`): Album = `release.title`, Artist + Album Artist = `release.artist`, Date = year, Composer = narrators joined `", "` (if `fields.narrator` and non-empty). Blank guard applies. Disc never written.
- `.byDuration` / `.byTagsOrOrder` pairs whose file is in `includedFiles` (or all when nil): Title = chapter title; Track = `FilenameHints.trailingNumber(fileURL)` ?? `pair.track.position`. Excluded pairs get book-level fields only.
- `.bookLevelOnly`: no Title; Track for each file in `plan.orderedFiles` = `trailingNumber` ?? 1-based index in `orderedFiles`.
- Cover: staged on every file that receives book-level fields (existing decode gate).

- [ ] **Step 1: Write the failing tests** (build `SourceRelease(... isAudiobook: true ...)` directly; durations from `TagStore.read(url:)?.durationMs` of the copied `sample.mp3`, so chapters "fit" the fixture)

```swift
@Test func audiobookApplyWritesBookAndChapterFields()   // files book-01/02.mp3; chapter durations = fixture duration → Title per chapter, Album "Sample Title", ARTIST+ALBUMARTIST author, DATE "2026", COMPOSER narrator, TRACKNUMBER "1"/"2", DISCNUMBER absent
@Test func audiobookChapterTitlesKeepUnicode()          // chapter title "2. Celia’s Land" → read back identical string
@Test func excludedPairGetsNoTitleOrTrack()             // includedFiles = [file1] → file2 has ALBUM but no TITLE/TRACKNUMBER from the match
@Test func bookLevelOnlyWritesTrackOrderButNoTitles()   // plan from a release whose chapters don't fit (e.g. 10× fixture duration) → no TITLE, ALBUM set, TRACKNUMBER from filename count
@Test func trackNumberComesFromFilenameCount()          // files book-05/book-06.mp3 → TRACKNUMBER "5"/"6" even though chapter positions are 1/2
@Test func audibleAlwaysInAvailableSources()            // ids == ["musicbrainz","audible", …] with no Discogs token
```

Existing `applyingReleaseMatchWritesTagsAndCover` and `applyingReleaseMatchWithBlankArtistDoesNotClearExisting` must pass unmodified.

- [ ] **Step 2: Run to verify failure** — `make test-app` → compile errors.

- [ ] **Step 3: Implement** per Behaviour above. Keep the music path's existing code as-is (branch on `release.isAudiobook` at the top).

- [ ] **Step 4: Run tests** — `make test-app` → all green.

- [ ] **Step 5: Commit** — `make fmt`; `git commit -m "#33: apply audiobook matches (narrator, filename track, book-level only)"`.

---

### Task 6: Sheet UI, docs, and the clean gate

**Files:**
- Modify: `App/Features/TagSourcesUI/TagSourceSheet.swift`
- Create: `docs/audiobook-manual-verification.md`
- Modify: `CLAUDE.md` (current-state paragraph)

**Interfaces:**
- Consumes: everything above; `applyReleaseMatch(..., includedFiles:)`.

Sheet changes:
- `defaultQuery()`: when no target has Artist or Album, return `FilenameHints.searchQuery(from: model.actionTargets.map(\.url)) ?? ""`.
- Search placeholder `"Book title or author"` when `selectedSourceID == "audible"`; otherwise unchanged.
- `@State private var includedFiles: Set<URL>`; after building the plan, set it to every pair's file where `fits != false`.
- Preview rows when `plan.mode == .byDuration`: a leading `Toggle` bound to membership in `includedFiles`, and a trailing `"mm:ss / mm:ss"` (or `h:mm:ss`) file-vs-chapter length text; rows with `fits == false` use the existing orange warning icon with help text `"Length doesn't match this chapter"`. Rows with `fits == nil` on an audiobook release show `"length unknown"`.
- Add `Toggle("Narrator → Composer", isOn: $fields.narrator)` to `fieldToggles` when `release.isAudiobook`; hide the Disc toggle for audiobook releases.
- Messages above the list: `.bookLevelOnly(.noChapters)` → `"No chapter list available for this book."`; `.bookLevelOnly(.chaptersDoNotFit)` → `"These files don't line up with the book's chapters — only book details and track order will be written."`
- Apply button: enabled when `!plan.pairs.isEmpty` **or** `plan.mode` is `.bookLevelOnly`; passes `includedFiles` when `plan.mode == .byDuration`, else `nil`.

- [ ] **Step 1: Implement the sheet changes.**

- [ ] **Step 2: Build** — `make build` → succeeds, `Liner.app` launches.

- [ ] **Step 3: Write `docs/audiobook-manual-verification.md`** — numbered steps against a copy of the sample folder: open folder → select all → Get Tags → Audible → query prefilled → pick first result → preview shows 27 ticked rows with matching lengths → Apply → Save → check 3 files' tags in Liner; then delete one file's copy and repeat (one "Unmatched tracks: PDF Enhancement Notice", no shift); then a single concatenated file (book-level-only message).

- [ ] **Step 4: Update `CLAUDE.md`** — one paragraph after the M7c paragraph: audiobook source (#33), duration matching, book-level fallback, US-only, unofficial-source decision, one-click command deferred.

- [ ] **Step 5: Clean gate**

Run: `make fmt && make test-all-clean`
Expected: both suites green from a clean build.

- [ ] **Step 6: Commit** — `git commit -m "#33: Audible preview UI, manual verification script, docs"`.

- [ ] **Step 7: Manual check** — ask the user to run `docs/audiobook-manual-verification.md` on the Mac (no agent can drive the macOS UI here). Do not open the PR until they report the result.

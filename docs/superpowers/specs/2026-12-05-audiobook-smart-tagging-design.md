# Audiobook smart tagging — design

Issue: #33. Status: draft for approval (builder check done, user answers folded in 2026-12-05).

## Intent

Audiobook downloads often arrive as a folder of untagged files named after the book with a running count, e.g.
`sample-title-a-sample-subtitle-01.mp3` … `-27.mp3`.
Tagging them by hand means looking up the author, year and narrator, typing them into every file, and typing each chapter title into each file.

The user wants Liner to do that lookup: take the search text from the filename, find the book online, and fill in book-level tags plus each file's chapter title and track number — through the existing "Get Tags" sheet (search → pick → preview → apply).

A one-click "Smart Tag Audiobook" command (auto-pick the top result when durations fit) is **wanted later**, built on top of this. It is not part of this design.

## Goals

1. A new built-in tag source, **Audible**, selectable in the existing Get Tags sheet's source picker.
2. Search Audible's catalog for books; picking a result fetches the book's metadata and chapter list.
3. Match chapters to the selected files, using each file's audio duration to check (and when counts differ, to align) the match.
4. Write, per file: chapter title → Title; book title → Album; author → Artist and Album Artist; release year → Date; narrator → Composer (see Decisions); track number; cover art.
5. When the selected files have no Artist/Album tags, prefill the search box from the filenames.

## Non-goals

- The one-click auto-apply command (later, separate design).
- Embedded chapter markers inside a single file (ID3 CHAP / M4B chapters) — out of scope per requirements §18. This feature writes per-file titles only.
- Audible marketplaces other than US (`api.audible.com`, Audnexus `region=us`). Other regions are a later setting.
- Audio-based detection (transcription). Duration is the only audio-derived signal.
- Login to Audible, or anything needing an Audible account.

## Anti-goals (would make this a failure even if it works)

- Silently writing chapter titles to the wrong files. A shifted match must be visible in the preview before Apply.
- Clearing existing tags with blank source values (the existing blank-value guard in `applyReleaseMatch` must hold for the new fields).
- Breaking or changing the behaviour of MusicBrainz, Discogs or custom sources.
- Logging or persisting anything beyond what existing sources do.

## Constraints

- **Unofficial data source, accepted by the user (2026-12-05).** Audible's catalog search is undocumented; Audnexus (`api.audnex.us`) is a community service built on Audible data. Either can change or block access without notice. Mitigation: typed `SourceError`s surface a clear message in the sheet; the rest of the app is unaffected. No official source (Open Library, Google Books) has chapter lists or narrator.
- SRC-06 behaviour still applies: an `actor RateLimiter` per host, a descriptive `User-Agent` (same string as `MusicBrainzSource`), no retries in a loop.
- All network code goes through the injectable `HTTPClient`; tests use fixtures, never the live network (same as M7a/b/c).
- `TagSources` stays Foundation-only. Cover bytes are decoded in the app layer before `setCover` (existing Ruling 13 path in `applyReleaseMatch`).
- Swift 6 strict concurrency; new models are `Sendable` value types.
- Every write still goes through `EditingState` → Save → `TagStore.write` (backup + atomic). Nothing in this feature writes to disk directly.

## Findings this design rests on

Checked live on 2026-12-05 against the sample folder (27 files, no tags):

- `GET https://api.audible.com/1.0/catalog/products?keywords=<q>&num_results=N&response_groups=contributors,product_attrs,media` returns `products[]` with `asin`, `title`, `subtitle`, `authors[].name`, `narrators[].name`, `release_date`, `runtime_length_min`. Searching with the full filename-derived text (title + subtitle) returned the right book first.
- `GET https://api.audnex.us/books/{asin}` returns `title`, `subtitle`, `authors[]`, `narrators[]`, `releaseDate`, `image` (cover URL), `genres[]`, `publisherName`.
- `GET https://api.audnex.us/books/{asin}/chapters` returns `chapters[]` (`title`, `lengthMs`, `startOffsetMs`), plus `brandIntroDurationMs` (3970) and `brandOutroDurationMs` (4945).
- All 27 file durations match the 27 chapter lengths within 5 s. The two largest gaps are the first chapter (file 18 s vs chapter 23 s) and the last (87 s vs 92 s) — explained by the brand intro/outro (≈4–5 s) being trimmed from the files. Carry the trim as a small `Sendable, Equatable` struct (not a tuple, which would break `SourceRelease`'s synthesized `Equatable`).
- The tag engine does not read audio duration today (no audio-properties call in `TagKitC.cpp` or its header).
- With untagged files, `ReleaseMatcher` falls back to pairing by list order; the list is path-sorted by `AudioLibraryScanner` (correct for zero-padded `-01`, wrong for unpadded `-1 … -10`).

## Approaches considered

1. **Audible as a new `TagSource` in the existing Get Tags sheet, with duration-aware matching** — *chosen.* Reuses search/pick/preview/apply, field toggles, cover handling, single undo, and the Save path. The duration work also benefits MusicBrainz, whose recordings carry lengths.
2. **A separate one-click "Smart Tag Audiobook" command** — fewer clicks for this exact case, but duplicates most of the sheet and makes a wrong automatic pick easier to miss. **Deferred**: the user wants it later, layered on approach 1.
3. **A user-authored custom source (M7c `SourceDefinition`)** — rejected. A definition has one release request, so it can't combine Audnexus book metadata with the separate chapters endpoint; its fixed field vocabulary has no narrator and no duration; it can't do duration matching.

## Design

### 1. Audio duration from the tag engine

- `TagKitC`: add `long long tk_duration_ms(TKFile *f)` returning `FileRef::audioProperties()->lengthInMilliseconds()`, or `-1` when TagLib has no audio properties.
- Open the `FileRef` with audio properties read (`readAudioProperties = true`, `AudioProperties::Average`). Check whether this slows `TagStore.read` noticeably on a large folder; if it does, read duration lazily only for files sent to the matcher (builder's call, see "Left to the builder").
- `LoadedTrack` gains `durationMs: Int?` (nil when unknown). `TagStore.read` fills it.
- Round-trip tests unaffected (duration is read-only). Add a test that each fixture format reports a positive duration.

### 2. Source models

- `SourceTrack` gains `durationMs: Int?` (default nil; existing call sites unchanged).
- `SourceRelease` gains `narrators: [String]` (default empty) and `coverURL`-style data stays inside the source (as today, `coverArt(releaseID:)` fetches it).
- `MusicBrainzResponse` may fill `durationMs` from recording `length` — optional, a small free win; not required for this feature.

### 3. `AudibleSource: TagSource`

- `id = "audible"`, `displayName = "Audible (audiobooks)"`.
- `search(q)`: Audible catalog products request (above), `num_results=20`. Maps each product to `SourceSearchResult(id: asin, title: title [+ ": " + subtitle], artist: authors joined ", ", date: release_date, trackCount: nil, score: nil)`.
- `release(asin)`: two requests — Audnexus `/books/{asin}` and `/books/{asin}/chapters` (`region=us`). Builds `SourceRelease` with `title` = full book title, `title + ": " + subtitle` when a subtitle exists (user decision 2026-12-05, after manual testing: album "Sample Title: A Sample Subtitle"), `artist` = authors joined ", ", `date` = releaseDate, `narrators`, and one `SourceTrack` per chapter: `position` = 1-based chapter index, `title` = chapter title, `artist` = nil, `discNumber` = 1, `durationMs` = `lengthMs`. Also stores `brandIntroDurationMs`/`brandOutroDurationMs` for the matcher (field on `SourceRelease`, e.g. `durationTrim: (introMs, outroMs)?`, nil for other sources).
- `coverArt(asin)`: Audnexus `/books/{asin}` → `image` URL → GET bytes. 404 → nil.
- Separate `RateLimiter` per host (Audible, Audnexus), 1 req/s each. Same `User-Agent` as MusicBrainz.
- Errors: map HTTP 404 → `.notFound`, 429 → `.rateLimited`, other non-200 → `.http(code)`, bad JSON → `.decode`. Audnexus returns 404 or an error body when it has no chapters for an ASIN: the release still loads with **zero tracks**, and the preview says "No chapter list available for this book" — book-level fields can still be applied to all selected files (see §5).
- Registered in `LibraryModel.availableSources` (always present, like MusicBrainz) and `TagSourceRegistry.builtIn`.

### 4. Duration-aware matching (`ReleaseMatcher`)

Existing behaviour is kept, unchanged, for every release whose tracks have no `durationMs` (MusicBrainz today, Discogs, custom) — including its file ordering and track-number writing. New behaviour applies only when **every** source track and **every** file has a duration, and `release.isAudiobook` (the "duration path"):

1. **File order.** If every file has a usable Track tag, order by it. Otherwise order by the trailing number in the filename stem (natural order: `-2` before `-10`), falling back to path order when there's no trailing number. The duration path always runs when durations are present, even when files have Track tags — matching by track number alone would reproduce the shift problem. (Natural ordering is **not** applied to the old order path; that would change MusicBrainz/Discogs behaviour.)
2. **Fit test.** A file fits a chapter when `|fileMs − chapterMs| ≤ max(6000 ms, 2% of chapterMs)`, after adding the brand intro to the first chapter's file side and the brand outro to the last chapter's file side when the source supplies them. (6 s covers the observed 5 s gaps; 2% covers long chapters re-encoded with padding.)
3. **Alignment (any counts):** align with a small dynamic-programming sequence alignment over the ordered lists (cost = normalized duration difference; skipping a chapter or a file costs a fixed penalty), then mark each pair fits / doesn't fit. This runs even when the counts are equal, so a missing chapter plus an extra file doesn't shift every pair between them; when every pair fits, the in-order pairing is still the cheapest. Skipped chapters → `unmatchedTracks`; skipped files → `unmatchedFiles`. Merged chapters (one file = two chapters) are **not** detected; they show as a non-fitting pair plus an unmatched chapter.
4. **Confidence.** For duration matches, `confidence` = 1.0 when it fits, else a value below the sheet's existing low-confidence threshold so it is flagged. Title similarity is not used (untagged files have no titles). Each pair also carries an explicit `fits: Bool`.
5. **Files don't line up with chapters (user decision, 2026-12-05).** If fewer than half of the files fit a chapter (e.g. one whole-book file, or a few long multi-chapter "Part" files), the plan is marked `chaptersDoNotFit` and no chapter pairs are applied. The apply step falls back to the zero-chapter path in §5: book-level fields only, no Title — **but track numbers are still written** (from the filename count, else the file's position in the ordered list) so the files play in order.

### 5. Applying (`LibraryModel.applyReleaseMatch` + `ReleaseFieldOptions`)

- New toggle `narrator` (default on). When on and `release.narrators` is non-empty, write narrators joined ", " to **COMPOSER** on every matched file.
- **Track number (duration path only):** when the file's name has a trailing number, write that number (the user asked for "the count in the filename"); otherwise write the chapter `position`. Non-duration matches (MusicBrainz, Discogs, custom) keep current behaviour.
- **Disc:** not written for Audible (always 1; writing `1` adds noise). Leave the disc toggle off by default when the selected source is Audible.
- **Zero-chapter release, or `chaptersDoNotFit`:** apply book-level fields (Album, Artist, Album Artist, Date, Composer, cover) to all selected files, no Title, and track numbers from the filename count (else position in the ordered list) so playback order is right.
- **Non-fitting pairs (user decision, 2026-12-05):** each matched row in the preview gets a checkbox. Rows that fit start ticked; rows that don't fit start unticked. Unticked rows get no Title and no Track from the match (book-level fields and cover still apply to them). `applyReleaseMatch` takes the set of included pairs.
- Blank-value guard and cover decode gate unchanged.

### 6. Sheet changes (`TagSourceSheet`)

- **Default query:** if the selection has no Artist/Album, derive from filenames: take the common filename stem, strip the trailing `[-_ ]NN`, replace `-`/`_` with spaces, collapse whitespace. Sample → "sample title a sample subtitle". Applies to all sources.
- **Search field placeholder** stays; when Audible is selected show "Book title or author".
- **Preview:** for duration matches, add a per-row include checkbox (non-fitting rows start unticked) and a column showing file length vs chapter length (`35:41 / 35:42`); flag non-fitting rows with the existing low-confidence style. Add the Narrator → Composer toggle. Show "No chapter list available for this book" for zero-chapter releases, and "These files don't line up with the book's chapters — only book details and track order will be written" for `chaptersDoNotFit`.
- Last-used source selection behaviour unchanged.

### 7. Tests

- `TagSources` (fixtures, `MockHTTPClient`): Audible search decode; Audnexus book + chapters decode; title-without-subtitle; 404/429/garbage handling; zero-chapter release; cover URL → bytes; rate limiter per host; User-Agent present.
- `ReleaseMatcher`: the sample folder's 27 durations vs 27 chapters (all fit, with intro/outro trim); one missing chapter (26 files) aligns with one `unmatchedTrack` and no shift; one extra file; a merged-chapter file is flagged; one whole-book file and five multi-chapter part files both yield `chaptersDoNotFit`; no-duration releases behave exactly as before (existing tests stay green); natural filename order.
- App integration: unticked rows get no Title/Track; `chaptersDoNotFit` writes book-level fields and track numbers but no titles.
- `TagKit`: duration > 0 for each fixture format.
- App integration (`AppTests/`): load untagged fixtures → apply an Audible fixture release → save → assert Title/Album/Artist/Album Artist/Date/Composer/Track on disk; zero-chapter path; existing MusicBrainz apply test unchanged.
- Manual: real lookup against the sample folder (live), added to a manual verification note like `docs/m7c-manual-verification.md`.

## Decisions

| Decision | Made by |
|---|---|
| Use Audible catalog search + Audnexus despite being unofficial | User (2026-12-05) |
| Extend the existing Get Tags sheet now; one-click command later | User (2026-12-05) |
| Album = full book title, "Title: Subtitle" (changed from title-only after manual testing) | User (2026-12-05) |
| Track number from the filename's count | User |
| Chapter title → Title | User |
| Files that don't line up with chapters (< half fit): book-level fields + track order only, no titles | User (2026-12-05) |
| Non-fitting rows start unticked, per-row checkbox | User (2026-12-05) |
| Filename-count track numbers and natural ordering only on the duration path; other sources unchanged | My call — anti-goal: don't change music sources |
| Duration path runs even when files have Track tags (ordered by them) | My call — track-number matching alone can't catch a shift |
| Narrator → COMPOSER | My call — the common convention in audiobook players/tools that read MP3 tags; there is no standard narrator frame. Changeable later. |
| Author → Artist and Album Artist | My call — matches how album-level fields are written for music. |
| US marketplace only | My call — keeps scope down; region setting later. |
| Fit tolerance max(6 s, 2%) with brand intro/outro trim | My call — from observed data (max gap 5 s, explained by trim). |
| Disc not written for Audible | My call — always 1. |

## Left to the builder

- Whether to read duration eagerly in `TagStore.read` or lazily for matcher input only (measure on a few hundred files first).
- Exact DP alignment penalties, as long as the §7 tests pass.
- How `SourceRelease` carries intro/outro trim (field shape).
- Whether to also fill MusicBrainz `durationMs` in this change.
- Sheet layout details for the duration column.

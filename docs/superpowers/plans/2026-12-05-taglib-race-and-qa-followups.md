# TagLib Race + QA Follow-ups (#36) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix the TagLib data race behind the "flaky" TagKit test crash (it can also crash the app), and close the deferred QA findings in issue #36.

**Architecture:** Warm TagLib's lazily built shared maps once, under `std::call_once`, inside the `TagKitC` facade before any file is opened. Then three groups of small, independently testable fixes: online sources, chapter matching, rename.

**Tech Stack:** Swift 6, C++ (TagKitC facade over TagLib 2.x), Swift Testing, SwiftPM + XcodeGen.

**Spec:** issue #36 (body + comment) and the QA reports it came from: `.superpowers/qa-2026-12-05/{audible,matcher,rename}-qa.md` (local, git-ignored), with probe tests in `.superpowers/qa-2026-12-05/probes-*/`. Root-cause evidence for Task 1: crash reports `~/Library/Logs/DiagnosticReports/swiftpm-testing-helper-2026-12-05-151456.ips` and `-162216.ips`.

## Global Constraints

- Swift 6 strict concurrency; no force-unwraps in MetaCore/TagKit/TagSources; keep `TagKitC` thin and own C-side allocations (CLAUDE.md).
- Every fix gets a regression test; existing tests stay green; change an existing assertion only if it encoded the bug, and say so.
- Every file mutation still backs up first and refuses symlinks (CLAUDE.md).
- Branch `fix-taglib-race-and-qa-followups`. Commits reference `#36` (Task 1 references the crash). Do not commit repo-wide `make fmt` output; match style by hand. Never add `docs/filename_to_track_number.png` or `.superpowers/`.
- **Dropped from #36 (controller rulings, recorded in the issue when it closes):** padding width over the whole folder rather than the selection (the selection is what is being renamed); hard links differing only by case; one bad chapter length dropping length matching (falls back safely to order matching); `lowercased()` vs APFS's exact case folding (`ß`, `İ`).

## Review Focus

1. **App load path:** `TagStore.loadAll` reads up to 8 files in parallel; after Task 1, concurrent MP4/M4A/M4B reads and writes must not touch TagLib's lazy maps unsynchronized. Test: Task 1 stress test.
2. **Rate limiter under cancellation:** a cancelled waiter must not consume or block the next caller's slot. Test in Task 2.
3. **Swap renames:** A→B's name and B→A's name must both land, with backups taken of the originals, and a failure mid-way must not leave a file under a temp name without saying so. Test in Task 4.
4. **Literal `%`** in a pattern must not change how known and unknown `%token%`s render today (`renderLeavesUnknownAndMissingTokensEmpty` stays green). Test in Task 4.

---

### Task 1: TagLib lazy-map race (the "flaky" TagKit crash)

**Cause (verified from crash reports):** both SIGSEGVs crash in `TagLib::MP4::ItemFactory::nameForPropertyKey` (`.build/taglib-src/taglib/mp4/mp4itemfactory.cpp:235-258`). `ItemFactory` is a process-wide singleton whose `propertyKeyForName` / `nameForPropertyKey` maps are built lazily on first use with no lock. Two threads using MP4 tags at once both build and write the maps. Tests run in parallel; the app's `TagStore.loadAll` also reads up to 8 files concurrently (`Packages/Core/Sources/TagKit/TagStore.swift:12-21`), so a folder of `.m4a`/`.m4b` files can hit the same race on first load.

**Files:** `Packages/Core/Sources/TagKitC/TagKitC.cpp` (+ header only if needed); test in `Packages/Core/Tests/TagKitTests/`.

- Add a file-local `std::once_flag` and a warm-up function that calls `TagLib::MP4::ItemFactory::instance()->nameForPropertyKey("TITLE")` and `->propertyKeyForName("\251nam")` (both maps get built), run via `std::call_once` at the start of every facade entry point that opens a file (`tk_open` or equivalent).
- Audit the vendored TagLib sources (`.build/taglib-src/taglib/`) for other lazily built shared state used by the formats Liner supports (ID3v2 frame factory, Xiph, APE, ASF, RIFF info) — search for singletons (`instance()`) and `if(d->….isEmpty())` lazy fills. Warm any you find in the same once-block, and list what you checked in the report.
- Test: a stress test that, from 16 concurrent tasks, repeatedly copies the MP4 fixture to temp files and reads + writes properties through `TagFile`/`TagStore` (e.g. 200 operations total), asserting every round-trip value. It can't reliably fail before the fix (the singleton initializes once per process), so the report must include the crash-report evidence above as the RED evidence, and the test documents the guarantee.
- Remove the "Known flaky test" paragraph from CLAUDE.md and replace it with one line naming the cause and the fix.

Commit: `TagKitC: warm TagLib's lazy MP4 item maps once (fixes parallel-load crash)`.

---

### Task 2: Online sources (#36: rate limiter + Audible)

**Files:** `Packages/Core/Sources/TagSources/RateLimiter.swift`, `AudibleSource.swift`, `AudibleResponse.swift`; tests in `Packages/Core/Tests/TagSourcesTests/`.

- `RateLimiter.waitTurn()` reserves its slot before suspending (compute `slot = max(now, lastSlot + interval)`, set `lastSlot = slot`, then sleep until `slot`), so concurrent callers are spaced by `interval`. A cancelled waiter returns promptly (`Task.checkCancellation`-style: `waitTurn() async throws`, throwing `CancellationError`); callers must not send the request after a cancellation. Update all callers (MusicBrainz, Discogs, custom sources, Audible).
- Album: trim title and subtitle; append `": " + subtitle` only when the subtitle is non-empty and not already contained (case-insensitive) in the title.
- Authors/narrators: trim, drop blanks, de-duplicate preserving order.
- One malformed chapter entry is skipped; the rest of the list is kept (decode chapters element-by-element).
- Cover URL accepted only if `https`; otherwise no cover. An empty `image` string means no cover.
- Search query: trimmed; empty → no request (return empty results); longer than 200 characters → truncated to 200.

Tests: 3 concurrent `waitTurn()` with an injected clock → fire times 0, 1, 2 s; cancel a waiter → it throws and the next caller is not delayed by it; the Album, names, chapter, cover and query cases above, each with the exact input from `audible-qa.md` #5–#12.

Commit: `#36: rate limiter reserves slots and honours cancellation; Audible parsing hardening`.

---

### Task 3: Chapter matching (#36)

**Files:** `Packages/Core/Sources/TagSources/ReleaseMatcher.swift`, `Packages/Core/Sources/MetaCore/FilenameHints.swift`; tests in `Packages/Core/Tests/TagSourcesTests/`, `Packages/Core/Tests/MetaCoreTests/`.

- Old (non-duration) order path for audiobooks (`isAudiobook == true` but durations missing): Title and Track come from the same ordering (use `durationOrder`'s ordering), so they never disagree (matcher-qa #5). Music path unchanged.
- A named file among numbered ones (`Epilogue.mp3` with `book-01…book-10`): verify the current natural-sort fallback places it last; if it is still dropped, sort files without a number after numbered ones (matcher-qa #8).
- Search prefill uses the longest common prefix of the selected files' stems, trimmed of trailing separators and the `[-_ ]NN` suffix, falling back to the first file's stem when the common part is shorter than 3 characters (matcher-qa #10; design §6).
- Year rule: when every file's trailing number is in 1900–2099, none is used as a track number (extends the single-file rule to `Orwell-1949`/`Orwell-1984`).
- Add the missing tests: Disc `"1/2"` ordering; a folder where only some files carry a Disc tag.

Tests: the inputs from `matcher-qa.md` #5, #8, #10 and the two-year-named-files case, plus the two Disc tests.

Commit: `#36: matching order consistency, common-stem prefill, year rule`.

---

### Task 4: Rename (#36)

**Files:** `Packages/Core/Sources/MetaCore/RenamePattern.swift`, `RenamePlanner.swift` (`resolve`, `RenameExecutor`); tests in `Packages/Core/Tests/MetaCoreTests/`, `AppTests/LibraryModelIntegrationTests.swift`.

- Collision suffix goes before the real extension only: for a file with no audio extension (e.g. `notes.v2`), append ` (1)` to the end of the name, not before `.v2` (rename-qa #4).
- A `%` is a token delimiter only when it starts `%name%` with `name` matching `[A-Za-z_]+`; any other `%` is literal (`50% off %title%` → `50% off Song`). Unknown well-formed tokens still render empty (rename-qa #5).
- A rendered name made only of invisible characters (zero-width space/joiner, BOM, whitespace) is treated as empty → falls back to the original stem (rename-qa #6).
- Swap/chain renames: when a destination is another batch member's current name, execute in two phases (move each such file to a unique temp name in its folder, then to its final name) instead of adding ` (1)`. Backups of the originals are taken before phase 1. If phase 2 fails, the error names the temp path (rename-qa #8, and the #36 comment item about hidden temp names — temp names are not dot-prefixed).
- `%chaptertitle%`: `^0*(\d+)\.\s*(.+)$` → `Chapter <n> - <rest>`, so `1.Title` → `Chapter 1 - Title`, `01. Foo` → `Chapter 1 - Foo`; `1.5 Foo` (digit after the dot) stays unchanged (rename-qa #9).
- A rendered folder component that equals an existing regular file's name in that location is a planning error for that file (the proposal is marked as not changing, with a reason surfaced in the preview/`saveError`), never an overwrite (rename-qa #10).
- Replace the non-discriminating NFC/NFD test with a direct test of the collision key (`collisionKey("Café") == collisionKey("Cafe\u{301}")`).

Tests: the exact inputs from `rename-qa.md` #4, #5, #6, #8, #9, #10; app test: two files swapping names via `performRename` both end with the swapped names on disk, no ` (1)`, backups exist.

Gate for the last task: `make test-all-clean` green.

Commit: `#36: rename literal %, swaps, invisible names, chapter title forms, folder/file clash`.

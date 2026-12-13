# Chapters per File Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** When an audiobook's files are long parts that each hold several consecutive chapters, title each file with its first and last chapter instead of falling back to book-level only.

**Architecture:** A new grouping step inside `ReleaseMatcher.durationPlan` partitions the ordered chapters into one consecutive group per file by dynamic programming on per-file length error, and returns a new `MatchMode.byChapterGroups` whose pairs carry a synthesized `SourceTrack` per file. The app's apply path already writes `pair.track.title` / `pair.track.position`; the Get Tags sheet treats the new mode like duration mode.

**Tech Stack:** Swift 6 (strict concurrency), Swift Testing, SwiftPM package `Packages/Core` (target `TagSources`), SwiftUI app, `xcodebuild` app tests.

**Spec:** `docs/superpowers/specs/2026-12-05-chapters-per-file-design.md`

## Global Constraints

- Title of a multi-chapter file: `"<first chapter title> – <last chapter title>"` (space, U+2013 EN DASH, space). One-chapter file: that chapter's title.
- Synthesized track: `position` = file number in `durationOrder` (1…n), `discNumber` 1, `artist` nil, `durationMs` = sum of the group's *untrimmed* chapter `durationMs`.
- Pair: `fits: true`, `confidence: 1.0`.
- Grouping runs only after the one-to-one fit test fails (`fitCount * 2 < files.count`) and only when `2 <= files.count < chapters.count`.
- Fit test per file: `|fileMs − groupExpectedMs| <= max(fitToleranceMs, Double(fileMs) * fitToleranceFraction)` using the existing constants (6000 ms, 0.02). `groupExpectedMs` uses the same trimmed expected lengths as today (first chapter minus `durationTrim.introMs`, last minus `outroMs`). Any file failing → `.bookLevelOnly(.chaptersDoNotFit)`, unchanged.
- No force-unwraps in `TagSources`. Typed, `Sendable` models.
- Out of scope: split chapters, reordering files by length, writing chapter markers.
- Before the PR: `make test-all-clean` (not `make test-all`). Never commit `docs/filename_to_track_number.png`, `.superpowers/`, `audiobook-test/`.

## Review Focus

1. A few-second chapter on a part boundary (`Part Three`, 4000 ms) must land in the file whose length it completes — covered by the real-data test in Task 1.
2. Systematic rounding drift (files ~1 s short per chapter) must not shift groups — covered by the 27-chapter sample test in Task 1.
3. Files out of order (scrambled names) must fall back to book-level, never to confident wrong titles — Task 1 test.
4. A one-file whole-book rip must stay book-level only — existing `wholeBookFileIsBookLevelOnly` must still pass unchanged.
5. Apply writes the group titles and Track 1…n through the existing audiobook apply path, with the sheet's include checkboxes honoured — Task 2 app test.

---

### Task 1: Chapter grouping in the matcher

**Files:**
- Modify: `Packages/Core/Sources/TagSources/ReleaseMatcher.swift` (`MatchMode` at lines 15-22, `durationPlan` at 177-235; new private helper after `align`)
- Test: `Packages/Core/Tests/TagSourcesTests/ReleaseMatcherDurationTests.swift`

**Interfaces:**
- Produces: `MatchMode.byChapterGroups` (new case, doc comment "Each file holds a run of consecutive chapters, found by duration.").
- Produces (private): `static func groupChapters(fileMs: [Int], expectedMs: [Int]) -> [Range<Int>]?` — one chapter-index range per file, consecutive, covering every chapter, each non-empty; nil when no partition passes the fit test for every file.

- [ ] **Step 1: Rewrite `multiChapterPartsAreBookLevelOnly` as `multiChapterPartsGetChapterGroups`**

Same setup (groups 5, 5, 5, 6, 6 of `sampleFileSeconds`), new expectations:

```swift
#expect(plan.mode == .byChapterGroups)
#expect(plan.pairs.map(\.track.title) == [
    "Opening Credits – Chapter 3", "Chapter 4 – Chapter 8", "Chapter 9 – Chapter 13",
    "Chapter 14 – Chapter 19", "Chapter 20 – End Credits",
])
#expect(plan.pairs.map(\.track.position) == [1, 2, 3, 4, 5])
#expect(plan.pairs.allSatisfy { $0.fits == true && $0.confidence == 1.0 })
#expect(plan.pairs[0].track.durationMs == sampleChapterSeconds[0 ..< 5].reduce(0, +) * 1000)
#expect(plan.unmatchedFiles.isEmpty && plan.unmatchedTracks.isEmpty)
#expect(plan.orderedFiles == files.map(\.url))
```

- [ ] **Step 2: Add `realPartsGroupBoundaryChapters`** — data from a real audiobook (13 parts, 39 chapters, measured 2026-12-05)

```swift
// 13 download parts against Audible's 39 chapters; every part starts on a chapter.
private let partFileMs = [2446838, 3882083, 4471066, 3801496, 3326589, 2567758, 3188193,
                          4089835, 4533420, 3990152, 3868865, 3880150, 3349055]
private let partChapterMs = [11307, 608850, 4000, 1824176, 2715434, 1166616, 1788865, 397130,
    4000, 2281075, 1078659, 2722818, 1202723, 2123836, 2567732, 2361399, 826769, 4000, 1433431,
    1754615, 356310, 541489, 1515125, 1449714, 1568554, 1387694, 1703299, 899146, 1802448,
    2066413, 606992, 1535442, 553656, 1184078, 1026321, 1352980, 412990, 510513, 49481]
private let partChapterTitles = ["Opening Credits", "Prologue", "Part One", "Chapter 1",
    "Chapter 2", "Chapter 3", "Chapter 4", "Chapter 5", "Part Two", "Chapter 6", "Chapter 7",
    "Chapter 8", "Chapter 9", "Chapter 10", "Chapter 11", "Chapter 12", "Chapter 13",
    "Part Three", "Chapter 14", "Chapter 15", "Chapter 16", "Chapter 17", "Chapter 18",
    "Chapter 19", "Chapter 20", "Chapter 21", "Chapter 22", "Chapter 23", "Chapter 24",
    "Chapter 25", "Chapter 26", "Chapter 27", "Chapter 28", "Chapter 29", "Chapter 30",
    "Chapter 31", "Chapter 32", "Epilogue", "End Credits"]
// Release: those chapters, isAudiobook, durationTrim(introMs: 1532, outroMs: 3204).
// Files: "/book/part-01.mp3" … "/book/part-13.mp3" with partFileMs.
```

Expectations:

```swift
#expect(plan.mode == .byChapterGroups)
#expect(plan.pairs.map(\.track.title) == [
    "Opening Credits – Chapter 1", "Chapter 2 – Chapter 3", "Chapter 4 – Chapter 6",
    "Chapter 7 – Chapter 8", "Chapter 9 – Chapter 10", "Chapter 11", "Chapter 12 – Chapter 13",
    "Part Three – Chapter 17", "Chapter 18 – Chapter 20", "Chapter 21 – Chapter 23",
    "Chapter 24 – Chapter 25", "Chapter 26 – Chapter 29", "Chapter 30 – End Credits",
])
```

- [ ] **Step 3: Add the fallback tests**

- `splitChapterStaysBookLevel`: 4 chapters of 600 s each; 2 files of 900 s + 1500 s (file 1 ends mid-chapter 2) → `.bookLevelOnly(.chaptersDoNotFit)`, `pairs.isEmpty`.
- `outOfOrderPartsStayBookLevel`: the Step 2 data with files named so `durationOrder` puts them in the order `[5, 2, 9, 1, 13, 3, 7, 12, 4, 8, 11, 6, 10]` (1-based part numbers, i.e. file `part-01.mp3` carries part 5's length, etc.) → `.bookLevelOnly(.chaptersDoNotFit)`.
- `oneChapterPerFileStillByDuration`: `sampleBookAllFit` already covers this; no new test — confirm it still passes.
- `wholeBookFileIsBookLevelOnly`: unchanged, must still pass (single file never groups).

- [ ] **Step 4: Run tests to verify they fail**

Run: `swift test --package-path Packages/Core --filter ReleaseMatcherDurationTests`
Expected: FAIL — `byChapterGroups` not a member of `MatchMode` (compile error).

- [ ] **Step 5: Implement**

1. Add `case byChapterGroups` to `MatchMode`.
2. In `durationPlan`, replace the `if fitCount * 2 < files.count { return …bookLevelOnly… }` block: when `fitCount * 2 < files.count`, if `files.count >= 2, files.count < chapters.count, let groups = groupChapters(fileMs: fileMs, expectedMs: expected)`, build one pair per file (see Global Constraints for track fields and title) and return `MatchPlan(pairs:, unmatchedFiles: [], unmatchedTracks: [], mode: .byChapterGroups, orderedFiles:)`; otherwise return the existing book-level plan.
3. `groupChapters`: DP where `best[i][j]` = minimum total `|fileMs − groupExpected|` (as `Int`) for the first `i` files covering the first `j` chapters, each file taking ≥1 chapter; use prefix sums of `expectedMs`. Reconstruct the ranges, then apply the fit test to every file; return nil if any fails or no partition exists. Ties: prefer the earlier boundary (smaller last-group start) — decide once, consistently.

- [ ] **Step 6: Run tests to verify they pass**

Run: `swift test --package-path Packages/Core --filter ReleaseMatcher`
Expected: PASS (all `ReleaseMatcherTests` and `ReleaseMatcherDurationTests`).

- [ ] **Step 7: Commit**

```bash
git add Packages/Core/Sources/TagSources/ReleaseMatcher.swift Packages/Core/Tests/TagSourcesTests/ReleaseMatcherDurationTests.swift
git commit -m "SRC-05: title multi-chapter audiobook parts by chapter group"
```

---

### Task 2: Get Tags preview and apply for chapter groups

**Files:**
- Modify: `App/Features/TagSourcesUI/TagSourceSheet.swift` (mode checks at lines ~256, ~280, ~322; `bookLevelMessage` at ~377-387)
- Modify: `App/Features/FileList/LibraryModel.swift` (`applyAudiobookMatch` doc comment only if wording needs the new mode; the unpaired-file branch at ~700 stays `.byDuration`-only)
- Test: `AppTests/LibraryModelIntegrationTests.swift`

**Interfaces:**
- Consumes: `MatchMode.byChapterGroups` from Task 1; `MatchPlan`/`MatchPair` as today.

- [ ] **Step 1: Write the failing app test `applyingChapterGroupsWritesGroupTitlesAndTracks`**

Copy `sample.mp3` three times into a temp dir as `part-1.mp3`, `part-2.mp3`, `part-3.mp3`; load them; build a `MatchPlan` by hand with `mode: .byChapterGroups`, pairs for each file with tracks `SourceTrack(position: n, title: …, artist: nil, discNumber: 1, durationMs: 1000)` titled `"Opening Credits – Chapter 1"`, `"Chapter 2"`, `"Chapter 3 – End Credits"`; release `isAudiobook: true`, title `"Book"`, artist `"Author"`. Apply with `includedFiles: [part-1, part-3]`, save. Assert on disk:

```swift
#expect(TagStore.read(url: one)?.tags.first(TagKey.title) == "Opening Credits – Chapter 1")
#expect(TagStore.read(url: one)?.tags.first(TagKey.track) == "1")
#expect(TagStore.read(url: two)?.tags.first(TagKey.title) == "Liner Sample") // unticked: fixture title kept
#expect(TagStore.read(url: three)?.tags.first(TagKey.track) == "3")
#expect(TagStore.read(url: two)?.tags.first(TagKey.album) == "Book") // book fields on every file
```

(If the fixture's own title differs, read it before applying and assert it is unchanged.)

- [ ] **Step 2: Run it**

Run: `make test-app` — expected FAIL only if apply mishandles the mode; if it already passes (apply's `else` branch covers any non-book-level mode), keep the test as a regression guard and note that in the report.

- [ ] **Step 3: Sheet changes**

- Add `private func showsLengths(_ mode: MatchMode) -> Bool` returning true for `.byDuration` and `.byChapterGroups`; use it at the three `plan.mode == .byDuration` sites (checkbox, length column, `includedFiles:` argument).
- Show the note `"Each file holds several chapters."` (same `Label(…, systemImage: "info.circle")` styling as the book-level message) when `plan.mode == .byChapterGroups`. Extend `bookLevelMessage` (rename to `modeMessage`) or add a sibling; `bookLevelMessage`'s exhaustive `switch` must list the new case.

- [ ] **Step 4: Build and run app tests**

Run: `make test-app`
Expected: `** TEST SUCCEEDED **`, including the new test.

- [ ] **Step 5: Commit**

```bash
git add App/Features/TagSourcesUI/TagSourceSheet.swift App/Features/FileList/LibraryModel.swift AppTests/LibraryModelIntegrationTests.swift
git commit -m "SRC-05: Get Tags preview and apply for chapter-group plans"
```

---

### Task 3: Docs and gate

- [ ] **Step 1:** In `CLAUDE.md`, the "Audiobook tag source (#33)" paragraph: after the sentence ending "…each pair records `fits`.", add: "When files are long parts holding several consecutive chapters, the matcher partitions the chapters into one run per file by length (`MatchMode.byChapterGroups`) and titles each file `First – Last`; a split chapter, wrong file order or a single whole-book file still gives a book-level-only plan." In `docs/audiobook-manual-verification.md`, add a case: a folder of multi-chapter parts in order → preview shows `First – Last` titles and the note.
- [ ] **Step 2:** Run `make test-all-clean`. Expected: package and app suites pass, `** TEST SUCCEEDED **`.
- [ ] **Step 3:** Commit `CLAUDE.md`, `docs/audiobook-manual-verification.md`, the spec and this plan: `git commit -m "SRC-05: document chapter-group matching"`.

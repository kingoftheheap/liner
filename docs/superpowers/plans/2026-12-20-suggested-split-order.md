# Suggested split order Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** When nothing gives the order of long audiobook parts, Split by chapters suggests the order in which the chapter cuts move most evenly, and still asks for confirmation (#68).

**Architecture:** A new pure-search type `SplitOrder` in `AudioSplit` scores orders with the existing `SplitSchedule` + `PauseFinder` and returns the best order only when it clearly wins. `LibraryModel+Split` calls it off the main thread when `fileOrderIsKnown` is false. `SplitChaptersView` shows the suggested order with an orange note.

**Tech Stack:** Swift 6 (strict concurrency), Swift Testing, SwiftUI, AVFoundation via the existing `PauseFinder.levels`.

**Spec:** `docs/superpowers/specs/2026-12-20-suggested-split-order-design.md`

> **Changed after the build (owner, 2026-12-20):** a suggested order needs no "This order is right" tick; the screen shows the evidence and says to listen after splitting. The spec has the current wording; the tasks below are kept as built.
>
> **Changed after QA (2026-12-20):** nothing is suggested when another order, with its one worst cut left out, is as even as the best (spec, rule 5).

## Global Constraints

- Suggest only when the order is unknown (`fileOrderIsKnown(files) == false`) and there are 2 to 8 files (`SplitOrder.maxFiles = 8`).
- An order where any cut finds no pause is out.
- Suggest only if the best spread is at most 1.5 s (`SplitOrder.maxSpread = 1.5`) and the next order's spread is at least 0.5 s larger (`SplitOrder.minGap = 0.5`), with at least 3 chapter cuts and a second valid order.
- The result must equal trying every order (exact search, not a heuristic).
- "This order is right" must still be ticked before Split. Get Tags and Track tags are unchanged.
- UI text through the String Catalog; run `make strings` after UI text changes. No book titles in tests, docs or commits.
- Before the PR: `make fmt` (revert changes to lines you didn't add), `make test`, clean app tests in a fresh DerivedData folder.

## Review Focus

1. Search cancelled (Back/Cancel during "Working out the order…"): no plan, no error text, no crash. Test in Task 1.
2. Files of mixed formats or a total length off by more than 5 s: `suggest` throws the same `SplitError` that `ChapterSplitter.plan` throws, and the screen shows that error as today. Test in Task 1.
3. Two orders within 0.5 s of each other: no suggestion, name order and red warning as today. Test (pure) in Task 1.
4. The suggestion equals the order Track tags would give: the suggested list must match exactly, not only the spread. Test in Task 2.
5. More than 8 files: no search at all, so no delay. Test in Task 2.

---

### Task 1: `SplitOrder` search in AudioSplit

**Files:**
- Create: `Packages/Core/Sources/AudioSplit/SplitOrder.swift`
- Test: `Packages/Core/Tests/AudioSplitTests/SplitOrderTests.swift`

**Interfaces:**
- Consumes: `SplitSource(url:)`, `SplitSource.seconds`, `SplitSchedule(chapters:totalSeconds:introMs:outroMs:)`, `SplitSchedule.window(_:)`, `.boundaries`, `PauseFinder.find(_:)`, `PauseFinder.levels(_:from:to:)`, `SplitError`.
- Produces:
  - `public enum SplitOrder`
  - `public static let maxFiles = 8`, `static let maxSpread = 1.5`, `static let minGap = 0.5`
  - `public static func suggest(files: [URL], chapters: [SplitChapter], introMs: Int = 0, outroMs: Int = 0, progress: @Sendable (Double) -> Void = { _ in }) throws -> [URL]?` — nil when `files.count` is outside `2 ... maxFiles` or nothing clearly wins; throws `SplitError` like `ChapterSplitter.plan`, and `CancellationError` when cancelled.
  - `static func isClear(best: Double, next: Double?) -> Bool` (internal)

- [ ] **Step 1: Write the failing tests** (Swift Testing, `@testable import AudioSplit`; reuse the fixture lookup pattern of `ChapterSplitterTests.swift`'s `Book.files(_:)` and `Book.chapters`, copied or moved to a shared test helper)

```swift
@Test(arguments: ["mono", "stereo", "stereo-vbr"])
func scrambledPartsGiveBackTheirOrder(kind: String) throws {
    let files = try Book.files(kind)                  // Part 1…4, right order
    for order in [[3, 1, 0, 2], [1, 0, 3, 2], [2, 3, 1, 0]] {
        #expect(try SplitOrder.suggest(files: order.map { files[$0] },
                                       chapters: Book.chapters) == files)
    }
}

@Test func theSearchFindsWhatTryingEveryOrderFinds() throws
// For "mono": compute every order's spread in the test itself (all 24 orders, via
// SplitSchedule + PauseFinder exactly as the spec defines spread; an order with a
// cut that finds no pause is out). Expect the best is [0,1,2,3] with spread < 0.2,
// the next is > 1.5 (measured: 0.11 and 1.91), and suggest(...) returns that best.

@Test func onlyAClearWinnerIsSuggested() {
    #expect(SplitOrder.isClear(best: 0.11, next: 1.91))
    #expect(!SplitOrder.isClear(best: 0.4, next: nil))
    #expect(!SplitOrder.isClear(best: 1.6, next: 4))     // too uneven
    #expect(!SplitOrder.isClear(best: 0.5, next: 0.9))   // two close orders
    #expect(SplitOrder.isClear(best: 1.5, next: 2.0))    // limits included
}

@Test func tooFewOrTooManyFilesGiveNoSuggestion() throws
// suggest with 1 file → nil; with 9 URLs (fixture files repeated) → nil without
// reading audio (use URLs that don't exist: no throw proves nothing was opened).

@Test func filesThatCannotBeSplitAreRefusedTheSameWay() throws
// mono[0] + stereo[1] + … → throws SplitError.mixedFormats;
// the first 3 mono parts → throws SplitError.lengthMismatch (as ChapterSplitter.plan).

@Test func aCancelledSearchStops() async throws
// Run suggest in a Task on the mono fixture, cancel it immediately;
// expect CancellationError (call Task.checkCancellation() at each search step).
```

- [ ] **Step 2: Run to see them fail**

Run: `swift test --package-path Packages/Core --filter SplitOrderTests`
Expected: build failure, "cannot find 'SplitOrder' in scope".

- [ ] **Step 3: Implement `SplitOrder` in `SplitOrder.swift`**

Spread of an order = largest move minus smallest move, where move = (window start + found pause offset) − listed time `schedule.boundaries[k]`, for each window `k` in `1 ..< chapters.count`. The schedule depends only on the total length, so build it once.

Exact search (depth-first, placing files front to back):

```
state: placed prefix, its end time T, running min/max move, windows done
place next file p (not yet used): T' = T + seconds(p)
  evaluate every window not yet done whose upperBound <= T'
    (its audio is fully decided by the prefix); if p is the last file, evaluate all the rest
  a window whose pause search finds nothing → drop this branch
  update min/max; drop the branch if (max - min) >= second-best complete spread
at a complete order: keep the best two (spread, order)
```

Cache: loudness by `(file index, from, to)` in centiseconds; pause results by the window index plus the pieces it was built from (`file@from-to` list). Check cancellation at each placed file. Report progress as finished first-level branches / file count. Return the best order's URLs when `isClear(best:next:)`; else nil.

- [ ] **Step 4: Run the tests**

Run: `swift test --package-path Packages/Core --filter SplitOrderTests`
Expected: all pass.

- [ ] **Step 5: Run the whole package suite, then commit**

Run: `make test` — expected: all suites pass (502 before this task, plus the new ones).

```bash
git add Packages/Core/Sources/AudioSplit/SplitOrder.swift Packages/Core/Tests/AudioSplitTests/
git commit -m "M8: SPL-04: work out the order of scrambled long parts from the chapter cuts (#68)"
```

### Task 2: `LibraryModel` asks for the suggestion

**Files:**
- Modify: `App/Features/FileList/LibraryModel+Split.swift` (next to `planSplit`)
- Test: `AppTests/SplitChaptersTests.swift`

**Interfaces:**
- Consumes: `SplitOrder.suggest(files:chapters:introMs:outroMs:progress:)`, `SplitOrder.maxFiles`, existing `fileOrderIsKnown(_:)`, `splitWork(_:)`.
- Produces: `func suggestSplitOrder(_ release: SourceRelease, files: [URL], progress: @escaping @Sendable (Double) -> Void) async throws -> [URL]?` — nil when `fileOrderIsKnown(files)`, when `files.count > SplitOrder.maxFiles`, or when `SplitOrder` returns nil. Chapters and intro/outro built the same way as in `planSplit` (move that code into one private helper both use).

- [ ] **Step 1: Write the failing tests** in `SplitChaptersTests`

```swift
@Test func scrambledPartsGetASuggestedOrder() async throws
// setUp("mono"); rename the 4 parts to random letters out of order
// (names ["kuoemkqv","ceqlsmek","oisxtjbn","rksufdkj"] as in theOrderIsKnownFromTrackTags,
//  mapped to parts 3,1,4,2) and clear their Track tags; reopen the folder.
// let files = ReleaseMatcher.plan(release:files:).orderedFiles   (name order)
// #expect(!s.model.fileOrderIsKnown(files))
// let suggested = try await s.model.suggestSplitOrder(s.release, files: files) { _ in }
// #expect(suggested?.map(\.lastPathComponent) == the names of parts 1,2,3,4 in that order)
// let plan = try await s.model.planSplit(s.release, files: try #require(suggested)) { _ in }
// #expect(plan.parts.count == 4)

@Test func aKnownOrderGetsNoSuggestion() async throws
// setUp("mono") (Track tags 1/4…4/4): suggestSplitOrder(...) == nil

@Test func moreThanEightFilesGetNoSuggestion() async throws
// setUp("mono"); pass 9 URLs (the 4 files plus 5 URLs in the folder that don't exist,
// with Track cleared so the order is unknown): returns nil, no throw.
```

- [ ] **Step 2: Run to see them fail**

Run: `./scripts/gen.sh && xcodebuild -project Liner.xcodeproj -scheme Liner -destination 'platform=macOS,arch=arm64' -derivedDataPath <scratch>/dd test -only-testing:LinerTests/SplitChaptersTests`
Expected: build failure, `suggestSplitOrder` not found.

- [ ] **Step 3: Implement `suggestSplitOrder`** — check the nil cases before touching audio; run `SplitOrder.suggest` inside `splitWork` so Quit cancels it like a split.

- [ ] **Step 4: Run the split app tests** (same command) — expected: pass.

- [ ] **Step 5: Commit**

```bash
git add App/Features/FileList/LibraryModel+Split.swift AppTests/SplitChaptersTests.swift
git commit -m "M8: SPL-04: suggest a split order when nothing gives it (#68)"
```

### Task 3: Split screen shows the suggestion; docs

**Files:**
- Modify: `App/Features/TagSourcesUI/SplitChaptersView.swift`
- Modify: `App/Resources/Localizable.xcstrings` (via `make strings`)
- Modify: `liner-requirements.md` (SPL-04 row), `CLAUDE.md` (Split paragraph), `docs/split-by-chapters-computer-use.md` (new hand-check row)

**Interfaces:**
- Consumes: `suggestSplitOrder(_:files:progress:)` from Task 2.

- [ ] **Step 1: Change the view**
  - New `@State private var order: [URL]` (starts as `files`) and `@State private var suggested = false`. Everything that now reads `files` for joining, planning, the folder name and the list uses `order`.
  - `findCuts()`: if `!orderIsKnown`, first `order = try await model.suggestSplitOrder(release, files: files, progress:) ?? files`, `suggested = (result != nil)`, with the progress label "Working out the order…"; then plan with `order` as now. Cancellation is silent, as now.
  - When `!orderIsKnown && suggested`, the red label is replaced by an orange one with exactly: "The file names and Track tags don't give an order. This order was worked out from where the chapter cuts land — listen to the start of a few new files to check." The "This order is right" toggle and its help stay, and Split stays disabled until it is ticked.
  - When `!orderIsKnown && !suggested`: unchanged (red text, name order).

- [ ] **Step 2: Update text and docs**
  - `make strings`, then normalize empty entries: `re.sub(r'\{\n\s*\n\s*\}','{}',s)` on the catalog. Expect 2 new strings.
  - SPL-04: add "When they don't, and the files are 2 to 8 long parts, suggest the order in which the chapter cuts move most evenly, still to be confirmed (#68)."
  - CLAUDE.md Split paragraph: one sentence naming `SplitOrder` (exact search, 1.5 s / 0.5 s, at most 8 files, suggestion only on the split screen).
  - Hand check row E3 in `docs/split-by-chapters-computer-use.md`, status "Not run": copy a long-part book (parts that cut across chapters) into `ManualTest/`, rename the parts to random letters, clear their Track tags, then Get Tags ▸ Split by chapters. Expect "Working out the order…", then the right order and the orange note; Split stays off until ticked; each new file starts at its chapter.

- [ ] **Step 3: Build and run everything**
  - `make test` and, after `make strings`, the clean app tests in a fresh DerivedData folder. Expected: all pass.
  - `make build`, launch, open the E3 copy in `ManualTest/`, check the screen once (screenshot not committed).
  - Speed: time `SplitOrder.suggest` on the E3 copy, and on a made-up 8-part split of a long book with the scratch tool (outside the repo). Expect about 10 s or less for 8 parts; if not, lower `SplitOrder.maxFiles` to the largest count that is, and say so in the PR.

- [ ] **Step 4: Format and commit**
  - Stage, `make fmt`, keep only changes to lines you added, `git restore .` for the rest.

```bash
git add App/Features/TagSourcesUI/SplitChaptersView.swift App/Resources/Localizable.xcstrings liner-requirements.md CLAUDE.md docs/split-by-chapters-computer-use.md docs/superpowers/plans/2026-12-20-suggested-split-order.md
git commit -m "M8: SPL-04: show the suggested split order on the split screen (#68)"
```

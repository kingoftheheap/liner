# Audiobook-friendly Rename Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rename audiobook files to `<padded track>. <chapter title>.mp3` (e.g. `08. Chapter 1 - The First Day.mp3`) through the existing Rename sheet, without losing unsaved edits.

**Architecture:** `RenamePattern.render` gains a track padding width, a `": "` → `" - "` value rule, and a `%chaptertitle%` token; `RenamePlanner.plan` computes the padding width across the batch. The app's Rename sheet gets a presets menu and a save-first guard, and `LibraryModel.performRename` refuses to run with unsaved changes.

**Tech Stack:** Swift 6, SwiftUI, Swift Testing, SwiftPM + XcodeGen.

**Spec:** `docs/superpowers/specs/2026-12-05-audiobook-rename-design.md`

## Global Constraints

- Swift 6 strict concurrency; no force-unwraps in `MetaCore`.
- `%title%` output is unchanged except for the `": "` → `" - "` rule; existing rename tests stay green unmodified, except `renameSurfacesSymlinkFailure` as described in Task 2.
- Padding: width = max(2, digit count of the largest numeric track among the files being renamed). Numeric part = text before `/`. Non-numeric Track values render unchanged.
- `%chaptertitle%`: a title matching `^(\d+)\.\s+(.+)$` renders as `Chapter <n> - <rest>`; otherwise identical to `%title%`.
- `": "` in any substituted value becomes `" - "` before `sanitizeFilename`; a bare `:` still becomes `_`.
- Presets: `Audiobook` = `%track%. %chaptertitle%`; `Artist - Title` = `%artist% - %title%` (the current default, which stays the default).
- Guard copy: `Save your changes (⌘S) before renaming.`
- Branch `feature-audiobook-smart-tagging`. Commit messages reference `#33`. Do not commit repo-wide `make fmt` output (installed swiftformat disagrees with repo style); match style by hand.

## Review Focus

1. **Track `0` or empty Track tag on some files** — must not crash or widen padding oddly; empty renders empty. Test: Task 1 `paddingIgnoresMissingAndNonNumericTracks`.
2. **A title that is only a number and period** (`"3."`) — must not become `Chapter 3 - ` with a trailing separator. Test: Task 1 `chapterTitleLeavesBareNumberAlone`.
3. **Rename attempted with unsaved edits** — no file moves, unsaved edits survive. Test: Task 2 `renameRefusedWithUnsavedChanges`.
4. **Collision handling still works with padded names** — existing `plannerResolvesCollisionsWithinBatch` stays green.

---

### Task 1: Rename engine (padding, colon rule, `%chaptertitle%`)

**Files:**
- Modify: `Packages/Core/Sources/MetaCore/RenamePattern.swift`, `Packages/Core/Sources/MetaCore/RenamePlanner.swift`
- Test: `Packages/Core/Tests/MetaCoreTests/RenamePaddingTests.swift` (new)

**Interfaces:**
- Produces: `RenamePattern.render(tags: TrackTags, keyMap: [String: String] = RenamePattern.defaultKeyMap, trackWidth: Int = 0) -> String` (`trackWidth` 0 = no padding, so single-track callers are unchanged); `RenamePlanner.trackWidth(for tracks: [LoadedTrack]) -> Int` (public static); `RenamePlanner.plan` passes that width to `render`.

- [ ] **Step 1: Write the failing tests** in `RenamePaddingTests.swift`

```swift
@Test func plannerPadsTrackToBatchWidth() {
    func files(_ n: Int) -> [LoadedTrack] { (1 ... n).map { track("/b/f\($0).mp3", ["TRACKNUMBER": ["\($0)"], "TITLE": ["T"]]) } }
    #expect(RenamePlanner.plan(files(9), pattern: RenamePattern("%track%")).first?.destination.lastPathComponent == "01.mp3")
    #expect(RenamePlanner.plan(files(27), pattern: RenamePattern("%track%")).last?.destination.lastPathComponent == "27.mp3")
    #expect(RenamePlanner.plan(files(100), pattern: RenamePattern("%track%")).first?.destination.lastPathComponent == "001.mp3")
}
@Test func trackSlashTotalUsesNumberPart() {
    #expect(RenamePattern("%track%").render(tags: TrackTags(fields: ["TRACKNUMBER": ["8/27"]]), trackWidth: 2) == "08")
}
@Test func paddingIgnoresMissingAndNonNumericTracks() {
    let ts = [track("/b/a.mp3", ["TRACKNUMBER": ["A1"]]), track("/b/b.mp3", [:]), track("/b/c.mp3", ["TRACKNUMBER": ["3"]])]
    #expect(RenamePlanner.trackWidth(for: ts) == 2)
    #expect(RenamePattern("%track%").render(tags: ts[0].tags, trackWidth: 2) == "A1")
    #expect(RenamePattern("x%track%").render(tags: ts[1].tags, trackWidth: 2) == "x")
}
@Test func colonSpaceBecomesDash() {
    let tags = TrackTags(fields: ["TITLE": ["Introduction: Getting Started"], "ALBUM": ["A:B"]])
    #expect(RenamePattern("%title%").render(tags: tags) == "Introduction - Getting Started")
    #expect(RenamePattern("%album%").render(tags: tags) == "A_B")
}
@Test func chapterTitleConvertsLeadingNumber() {
    func r(_ t: String) -> String { RenamePattern("%chaptertitle%").render(tags: TrackTags(fields: ["TITLE": [t]])) }
    #expect(r("1. The First Day") == "Chapter 1 - The First Day")
    #expect(r("12. Free from the Inside") == "Chapter 12 - Free from the Inside")
    #expect(r("Prologue") == "Prologue")
    #expect(r("Part One: Early Years") == "Part One - Early Years")
    #expect(RenamePattern("%title%").render(tags: TrackTags(fields: ["TITLE": ["1. The First Day"]])) == "1. The First Day")
}
@Test func chapterTitleLeavesBareNumberAlone() {
    #expect(RenamePattern("%chaptertitle%").render(tags: TrackTags(fields: ["TITLE": ["3."]])) == "3.")
}
@Test func audiobookPresetOnSampleTitles() {
    let ts = [("1", "Opening Credits"), ("8", "1. The First Day"), ("27", "Credits")].map {
        track("/b/x-\($0.0).mp3", ["TRACKNUMBER": [$0.0], "TITLE": [$0.1]])
    }
    let names = RenamePlanner.plan(ts, pattern: RenamePattern("%track%. %chaptertitle%")).map(\.destination.lastPathComponent)
    #expect(names == ["01. Opening Credits.mp3", "08. Chapter 1 - The First Day.mp3", "27. Credits.mp3"])
}
```

(Copy the file-private `track(_:_:)` helper from `RenameAndBackupTests.swift`.)

- [ ] **Step 2: Run to verify failure** — `swift test --package-path Packages/Core --filter RenamePadding` → compile error (no `trackWidth`).

- [ ] **Step 3: Implement.** In `render`: for token `track`/`tracknumber`, take the numeric part before `/` and left-pad with zeros to `trackWidth` when it is all digits; for token `chaptertitle`, read `TagKey.title` and apply the `^(\d+)\.\s+(.+)$` rule; for every substituted value apply `": "` → `" - "` then `sanitizeFilename`. `trackWidth(for:)` = max(2, digit count of the largest all-digit numeric part), 2 when none. `plan` computes it once per batch.

- [ ] **Step 4: Run tests** — `make test` → all green, existing `RenameAndBackupTests` unmodified.

- [ ] **Step 5: Commit** — `#33: padded track numbers, colon-to-dash, %chaptertitle% in rename` + `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

---

### Task 2: Rename sheet presets + save-first guard

**Files:**
- Modify: `App/Features/FileList/RenameSheet.swift`, `App/Features/FileList/LibraryModel.swift` (`performRename` ~502)
- Test: `AppTests/LibraryModelIntegrationTests.swift`

**Interfaces:**
- Consumes: Task 1's `render`/`plan` (no signature change at the app call site).
- Produces: `performRename(pattern:)` returns immediately, moving nothing and setting `saveError = "Save your changes (⌘S) before renaming."`, when `hasUnsavedChanges` is true.

Sheet: a `Menu("Presets")` beside the pattern field with the two presets from Global Constraints (selecting one sets `pattern`); when `model.hasUnsavedChanges`, show the guard copy (secondary text with an `exclamationmark.triangle` label) and disable the Rename button.

- [ ] **Step 1: Write the failing tests**

```swift
@Test func renameRefusedWithUnsavedChanges()   // load sample.mp3 as orig.mp3, setField TITLE "Hello" (unsaved), performRename("%title%") → orig.mp3 still exists, no "Hello.mp3", model.hasUnsavedChanges still true, saveError == "Save your changes (⌘S) before renaming."
@Test func audiobookPresetRenamesOnDisk()      // files book-01.mp3, book-08.mp3; set TRACKNUMBER "1"/"8" and TITLE "Opening Credits"/"1. The First Day"; saveChanges(); performRename("%track%. %chaptertitle%") → "01. Opening Credits.mp3" and "08. Chapter 1 - The First Day.mp3" exist
```

Update `renameSurfacesSymlinkFailure` so it still tests the symlink refusal rather than the new guard: drop its two `setField` calls and rename with pattern `"%title%"` (the fixture's existing TITLE "Liner Sample"); keep its two assertions.

- [ ] **Step 2: Run to verify failure** — `make test-app` → `renameRefusedWithUnsavedChanges` fails (file renamed).

- [ ] **Step 3: Implement** the guard in `performRename` and the sheet changes.

- [ ] **Step 4: Gate** — `make test-all-clean` → green.

- [ ] **Step 5: Commit** — `#33: rename presets and save-first guard` + `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

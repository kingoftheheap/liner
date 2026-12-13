# M8 PR 3a: States, Feedback and Toolbar Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show names under toolbar icons, empty states, success messages, reasons for greyed-out controls and clearer Get Tags messages, plus the small fixes the user deferred.

**Architecture:**
- Success messages are model state. `LibraryModel.flash: String?` is set by the save, rename and apply paths and cleared after `flashDuration`. `statusText` shows it while it is set.
- Get Tags error text moves out of the view into a testable `SourceErrorMessage.text(for:sourceName:)`.
- Toolbar text comes from the window's `NSToolbar.displayMode`, set through `LibraryWindowMarker`.
- Everything else is view code.

**Tech Stack:** Swift 6 strict concurrency, SwiftUI + AppKit (macOS 15), `@Observable` `LibraryModel`, Swift Testing app tests (`make test-app`).

**Spec:** `docs/superpowers/specs/2026-12-06-m8-states-feedback-design.md`

## Global Constraints

- **Exact text:**
  - Empty list: `Open a folder (⌘O) or drop audio files here.`, with button `Open Folder…`.
  - Tag Panel with no folder: `No folder open`. Once files load, today's `No Selection`.
  - Success: `Saved <n> file(s).`, `Renamed <n> file(s).`, `Applied to <n> file(s) — review, then Save.` (Number, Quick Actions, Get Tags, saved edits). Singular/plural via `^[\(n) file](inflect: true)` or an equivalent; never `file(s)`.
  - Disabled reasons:
    - Rename: `Nothing to rename: every name already matches.`
    - Number / Quick Actions Apply: `No changes to apply.`
    - Guide Save step: `Nothing to save yet.`
    - Toolbar with no folder: `Open a folder first.`
    - Empty saved edit in the menu: `<name> has no steps`
  - Get Tags loading: `Searching…`, `Loading release…`.
  - No matches: `No matches. Try fewer words, or search by album or book title only.`
  - Errors (`<s>` = source display name):
    - `.notFound` → `No results from <s>.`
    - `.decode` → `<s> sent a response Liner couldn't read.`
    - `.http(401)` → keep today's credentials message.
    - other 4xx → `<s> refused the request (<code>).`
    - 5xx → `<s> had a server error (<code>). Try again later.`
    - `.offline` → `Couldn't reach <s>. Check your internet connection.`
    - `.rateLimited` → `<s> is busy. Wait a moment and try again.`
    - non-`SourceError` → `Couldn't reach <s>.`
- **Flash duration:** 4 seconds. A new flash replaces the current one and restarts the timer.
- **Toolbar order:** Open, Reload | Get Tags, Number, Quick Actions, Saved Edits | Rename, Save | Columns, Tag Panel. Display mode: icon and label. Saved Edits menu and `Manage Saved Edits…` are enabled with no folder open; running an item still needs files.
- **Duplicate naming (user saved edits):** `<name> 2`, then `<name> 3`, the first number not already taken, inserted after the source. Example duplication is unchanged.
- Out of scope (PR 3b): sheet resizing, column alignment, truncation tooltips, naming consistency, localization.
- Before the PR: `make test-all-clean`. Never commit `docs/filename_to_track_number.png`, `.superpowers/`, `audiobook-test/`. Format only changed files with `swiftformat`, and stage by path.

## Review Focus

1. **A flash and a load at the same time.** The status bar shows the flash, then returns to the real status (file count, loading). It never sticks. Task 1 test `flashClearsAfterDuration`.
2. **A save that writes 0 files**, or that fails, shows no "Saved" flash. Failures still raise the alert. Task 1 test `saveFlashOnlyOnSuccess`.
3. **Commands while files load** are disabled, and re-enable when loading ends. Task 1 test `commandsDisabledWhileLoading`.
4. **The toolbar at the minimum window width (820 pt)** clips nothing; overflow goes into ». Manual check.
5. **Running a saved edit from the menu with no folder open** can't happen, even though the menu is enabled. Items are disabled with the tooltip `Open a folder first.`. Manual check.

---

### Task 1: Model: flash messages, loading gate, duplicate naming, error text

**Files:**
- Modify: `App/Features/FileList/LibraryModel.swift`
- Create: `App/Features/TagSourcesUI/SourceErrorMessage.swift`
- Test: `AppTests/LibraryModelIntegrationTests.swift`

**Interfaces (produced):**
- On `LibraryModel`:
  - `private(set) var flash: String?`
  - `var flashDuration: Duration = .seconds(4)`, injectable for tests
  - `func showFlash(_ text: String)`: sets `flash` and starts a timer that clears it unless a newer flash replaced it
  - `statusText` returns `flash` when non-nil
  - `canRunCommands` also requires `!isLoading`
- Flash calls:
  - `saveChanges()`: `Saved <n> files.` when at least 1 file was written and there was no error
  - `performRename`: `Renamed <n> files.` on success
  - `applyFieldEdits`, `applyReleaseMatch` and `runActionGroup`: `Applied to <n> files — review, then Save.`, where n is the number of files changed and the flash is skipped when n is 0
- `duplicateActionGroup` for user saved edits: name rule from Global Constraints.
- `enum SourceErrorMessage { static func text(for error: Error, sourceName: String) -> String }`, mapping from Global Constraints.

- [ ] **Step 1: Write the failing tests.**
  - `saveFlashOnlyOnSuccess`:
    1. Load one file, `setField`, `await saveChanges()`. Expect `flash == "Saved 1 file."` and `statusText == flash`.
    2. Call `await saveChanges()` again with nothing to save. Expect no new flash: reset by waiting out the duration with `flashDuration = .milliseconds(50)`, then expect `flash == nil`.
  - `flashClearsAfterDuration`: set `flashDuration = .milliseconds(50)`, `showFlash("A")`, sleep 300 ms, expect `flash == nil`. Then `showFlash("A")`, after 30 ms `showFlash("B")`, sleep 40 ms, expect `flash == "B"`.
  - `applyFlashCountsFiles`: load two files, select both, `applyFieldEdits` setting COMMENT on both. Expect `flash == "Applied to 2 files — review, then Save."`.
  - `commandsDisabledWhileLoading`: while `loadFiles` is in flight, `canRunCommands == false`. Start it in a `Task`, check `isLoading` then `canRunCommands`, await. Afterwards `canRunCommands == true`. If `isLoading` can't be observed mid-flight in a test, assert the computed rule through a test-only setter instead and say so in the report.
  - `duplicateUserSavedEditNumbers`: upsert a saved edit `Tidy`, duplicate twice. Expect names `["Tidy", "Tidy 2", "Tidy 3"]` in list order, each copy right after its source.
  - `sourceErrorMessages`: one `#expect` per mapping row in Global Constraints, with `sourceName: "MusicBrainz"`.
- [ ] **Step 2: Run** `make test-app`. Expect a compile failure.
- [ ] **Step 3: Implement** the interfaces. Fix any existing test that asserts the old ` copy` name.
- [ ] **Step 4: Run** `make test-app`. Expect `** TEST SUCCEEDED **`.
- [ ] **Step 5: Commit** `M8: success flash, loading gate, numbered duplicates, source error text`.

---

### Task 2: Toolbar with text, groups and disabled reasons

**Files:** Modify `App/LinerApp.swift`.

- [ ] **Step 1:** In `LibraryWindowMarker`'s view, once the window is known, set `window.toolbar?.displayMode = .iconAndLabel`. Set it again on `updateNSView` if SwiftUI resets it.
- [ ] **Step 2:** Regroup the toolbar items into the order in Global Constraints. Use separate `ToolbarItemGroup`s, with `ToolbarSpacer`/`Divider` where SwiftUI allows. Rename the Tag Panel button's label from "Inspector" to "Tag Panel".
- [ ] **Step 3:** Disable toolbar items while loading, using `canRunCommands` where it applies. With no folder open, their `.help` reads `Open a folder first.`. Keep today's help text when they are enabled.
- [ ] **Step 4:** Enable the Saved Edits toolbar menu and `Manage Saved Edits…` with no folder open. Each runnable item is disabled when `model.tracks.isEmpty`, with help `Open a folder first.`. An empty saved edit is disabled with help `<name> has no steps`. Apply the same rules to the Tags ▸ Saved Edits submenu. The menu-bar `Manage Saved Edits…` follows the toolbar, so it is enabled with no files but still disabled while a sheet is open or Settings is key.
- [ ] **Step 5: Run** `make build` and `make test-app`. Expect both green.
- [ ] **Step 6: Commit** `M8: toolbar shows names, grouped; Saved Edits reachable without a folder; disabled reasons`.

---

### Task 3: Empty states, flash display, sheet captions, cover paste/drop

**Files (modify):** `App/LinerApp.swift` (empty list overlay, guide Save reason), `App/Features/FileList/FileListTable.swift` (only if the overlay must sit there), `App/Features/FileList/TagPanel.swift`, `App/Features/Onboarding/GuideBar.swift`, `App/Features/FileList/RenameSheet.swift`, `TrackNumberSheet.swift`, `QuickActionsSheet.swift`.

- [ ] **Step 1:** With no files loaded and not loading, show `ContentUnavailableView` over the file list with the exact text and an `Open Folder…` button calling `presentOpenFolder`. Drag-and-drop still works.
- [ ] **Step 2:** The Tag Panel shows `No folder open` when `tracks.isEmpty`. Otherwise it shows today's view.
- [ ] **Step 3:** The status bar already shows `statusText`. Confirm the flash appears there, with the secondary style unchanged.
- [ ] **Step 4:** Disabled reasons:
  - The guide's Save step: help `Nothing to save yet.` when disabled.
  - Rename, Number and Quick Actions: a grey caption beside the disabled primary button, with the exact text.
- [ ] **Step 5:** Cover Paste is disabled when `NSPasteboard.general` has no image (`canReadObject(forClasses: [NSImage.self])`), checked when the panel appears and on app activation. A non-image drop on the cover well sets `model.alert` to `AppAlert(title: "Couldn't Use That File", message: "Drop a PNG or JPEG image.")`.
- [ ] **Step 6: Run** `make build`. Expect it green.
- [ ] **Step 7: Commit** `M8: empty states, disabled reasons in sheets, cover paste/drop feedback`.

---

### Task 4: Get Tags messages, Settings, tester, custom-source draft guard

**Files (modify):** `App/Features/TagSourcesUI/TagSourceSheet.swift`, `App/Features/Preferences/SettingsView.swift`, `App/Features/Preferences/CustomSourceTester.swift`, `App/Features/Preferences/CustomSourceList.swift`.

- [ ] **Step 1:** Get Tags:
  - `friendly(_:)` is replaced by `SourceErrorMessage.text(for:sourceName:)`.
  - Spinners get the loading text beside them.
  - The results list is `.disabled(true)` while a lookup runs.
  - The no-match text is exact.
- [ ] **Step 2:** Settings: one status line for the Discogs token, reading `Token set` or `No token set`. A transient `Saved.` or `Cleared.` replaces it for 4 seconds, then the steady line returns. Errors show as today.
- [ ] **Step 3:** Tester:
  - The validation line names the first error: `Fix "<first error>" (and <n−1> more) before testing.`, dropping the parenthesis when n = 1.
  - An HTTP error adds `Check the URL template and the auth settings.`
  - "No candidates parsed" adds `Check the results path.`
- [ ] **Step 4:** Custom source list: when the last save failed (the existing "Changes aren't being saved" caption is showing), selecting another source asks first: `Discard unsaved changes to "<name>"?` with buttons `Discard` (destructive) and `Keep Editing`.
- [ ] **Step 5: Run** `make build` and `make test-app`. Expect both green.
- [ ] **Step 6: Commit** `M8: clearer Get Tags and tester messages; one Settings status line; draft guard`.

---

### Task 5: Manual verification doc and gate

**Files:**
- Create: `docs/m8-states-manual-verification.md`
- Modify: `CLAUDE.md`, only if it carries an M8 status line; otherwise leave it.

- [ ] **Step 1:** Write the doc as numbered checks, each with its expected result:
  - toolbar names and groups, at the minimum width (» overflow)
  - Saved Edits with no folder: menu opens, Manage works, items greyed with the reason
  - empty list and Tag Panel
  - flash after Save, Rename, Apply and a saved edit, gone after about 4 seconds
  - toolbar disabled while loading a large folder
  - each disabled reason
  - Get Tags: Searching text, no-match hint, an offline error (turn Wi-Fi off)
  - Settings token line
  - Paste disabled with no image, and a non-image drop
  - tester messages
  - draft guard
  - duplicate naming `… 2`

  Then a section **"Deferred from PR 2"** that points to `docs/m8-a11y-manual-verification.md` checks 17–24 and repeats their titles.
- [ ] **Step 2: Gate.** `make test-all-clean`. Expect the package suites to pass and `** TEST SUCCEEDED **`.
- [ ] **Step 3: Commit** `M8: states manual verification; deferred PR 2 checks`. Stage the doc, the spec and this plan.

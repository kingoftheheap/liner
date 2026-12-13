# Saved Edits (Rename and Built-in Example) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show "Action Groups" as **Saved Edits** everywhere a user sees it, and ship a built-in, read-only example matched to the tagging mode. The example can be run and duplicated, but never edited, deleted or persisted.

**Architecture:**
- The example is app policy. It is defined as `TaggingMode.exampleSavedEdit`, an `ActionGroup` with a fixed id per mode.
- `LibraryModel` exposes it next to the user's `actionGroups`, without adding it to that array. The array stays exactly what `ActionGroupStore` persists.
- The model refuses to change or delete an example. Duplicate turns it into a normal saved edit.
- Views merge the example in at display time.
- Code names (`ActionGroup`, `ActionGroupStore`, `ActionGroups.json`) stay.

**Tech Stack:** Swift 6 strict concurrency, SwiftUI (macOS 15), `@Observable` `LibraryModel`, Swift Testing app tests (`make test-app`).

**Spec:** `docs/superpowers/specs/2026-12-06-saved-edits-design.md`

## Global Constraints

- **Example names and steps.** Use `TagKey` constants and `Action` cases.
  - audiobooks: `Audiobook cleanup (Example)`, with these actions in order:
    1. `.setValue(key: TagKey.genre, value: "Audiobook")`
    2. `.removeField(key: TagKey.comment)`
  - music: `Album cleanup (Example)`, with these actions in order:
    1. `.changeCase(key: TagKey.title, letterCase: .title)`
    2. `.removeField(key: TagKey.comment)`
  - Each mode's example has a fixed `UUID`, hard-coded so selection and tests are stable. The group id and the action ids are all fixed.
  - With no tagging mode chosen, there is no example.
- **Duplicating an example** makes a normal saved edit:
  - it gets a fresh id and fresh action ids
  - its name drops ` (Example)`; if that name is taken it gets ` 2`, ` 3`, and so on (`Audiobook cleanup`, `Audiobook cleanup 2`)
  - it is inserted at the top of the user's list and persisted
  - Duplicating a user saved edit keeps today's behavior (`<name> copy`, inserted after the source).
- **Visible text:**
  - Toolbar menu label: `Saved Edits`, with help `Apply saved tag changes to the selected files` (changed after the hands-on check).
  - Menu item: `Manage Saved Edits…`.
  - Default name for +: `New Saved Edit`.
  - Name field placeholder: `Name`.
  - Delete confirmation button: `Delete Saved Edit`. Its title and message are unchanged.
  - Empty editor: `No Saved Edit Selected`, `Select a saved edit, or add one with +.`
  - Persistence failure alert: title `Couldn't Store Saved Edits`, message `Couldn't store saved edits: <error>`.
- **Example in the manager sheet:**
  - It sits in a first section headed `Examples`, with a `lock` SF Symbol. User saved edits go in a second section headed `Your Saved Edits`.
  - Selecting the example shows a read-only editor: the name as text, the actions with their controls disabled, the line `This example can't be changed. Duplicate it to make your own copy.`, and a `Duplicate` button.
  - − is disabled while the example is selected.
  - Run works on the example.
- **Example in the toolbar menu:** listed first, then a divider, then the user's saved edits, then `Manage Saved Edits…`. It runs like any saved edit.
- Out of scope: new action types, a "blank only" copy option, AG-05 import/export, and other wording changes (M8 PR 3).
- Before the PR: `make test-all-clean`. Never commit:
  - `docs/filename_to_track_number.png`
  - `.superpowers/`
  - `audiobook-test/`
- `make fmt` reformats about 30 unrelated files (a known problem from before this work). Format only the files you change, and stage by path.

## Review Focus

1. **The example must never reach `ActionGroups.json`.** No path may write it: upsert, move, save-after-edit, or the sheet's bindings. Task 1 test `exampleIsNeverPersisted`.
2. **Switching the tagging mode in Settings swaps the example at once**, and a selection on the old example's id doesn't crash the sheet. Task 1 test `exampleFollowsTaggingMode`. Manual check in Task 2.
3. **Duplicating twice gives a unique name** (`Audiobook cleanup`, then `Audiobook cleanup 2`). Task 1 test `duplicatingExampleMakesEditableCopy`.
4. **The model refuses to delete or overwrite an example** (`deleteActionGroup` / `upsertActionGroup` with its id). Task 1 test `exampleCannotBeChangedOrDeleted`.
5. **Running the audiobook example works end to end**: Genre is written and Comment is cleared, with no alert (the cover step was removed after the hands-on check). Task 1 test `runningAudiobookExampleWritesTags`.

---

### Task 1: Model: example saved edit

**Files:**
- Create: `App/Features/ActionGroups/ExampleSavedEdits.swift`
- Modify: `App/Features/FileList/LibraryModel.swift`:
  - action group block at ~413-525: upsert at 485, delete at 494, duplicate at 499, the persist alert at 520
- Test: `AppTests/LibraryModelIntegrationTests.swift`

**Interfaces (produced, used by Task 2):**
- `extension TaggingMode { var exampleSavedEdit: ActionGroup }`. The values are in Global Constraints.
- On `LibraryModel`:
  - `var exampleSavedEdit: ActionGroup? { taggingMode?.exampleSavedEdit }`
  - `func isExampleSavedEdit(_ id: UUID) -> Bool`. True for either mode's example id, so a stale selection after a mode switch is still recognised.
  - `upsertActionGroup` and `deleteActionGroup` do nothing for an example id.
  - `@discardableResult func duplicateActionGroup(_ id: UUID) -> UUID?`:
    - For an example id it makes the copy described in Global Constraints.
    - For a user saved edit it behaves as today.
    - It returns the new id, or nil if the id is unknown.
  - The persist failure alert uses the new title and message.

- [ ] **Step 1: Write the failing tests.** Use a fresh `UserDefaults(suiteName:)` (removed in `defer`), as the onboarding tests do. Give the model an `actionGroupStore` in a temp dir, as the existing action-group tests do.
  - `exampleFollowsTaggingMode`:
    1. With no mode, expect `exampleSavedEdit == nil`.
    2. Set `.audiobooks`. Expect the name `Audiobook cleanup (Example)` and the 3 actions in order.
    3. Set `.music`. Expect `Album cleanup (Example)` with a different id.
    4. Expect `isExampleSavedEdit` to be true for both ids.
  - `exampleIsNeverPersisted`:
    1. Set the audiobooks mode, then call `upsertActionGroup(example)`, `saveActionGroups()` and `duplicateActionGroup(example.id)`.
    2. A fresh `ActionGroupStore` reads the file. Expect no group with an example id and no name ending ` (Example)`.
  - `duplicatingExampleMakesEditableCopy`:
    1. Duplicate twice.
    2. Expect `actionGroups.map(\.name).prefix(2) == ["Audiobook cleanup 2", "Audiobook cleanup"]`.
    3. Expect the ids to be fresh, the actions to equal the example's actions (compare `.action`, not the ids), and both copies to be persisted.
  - `exampleCannotBeChangedOrDeleted`:
    1. Call `deleteActionGroup(example.id)`. Expect `exampleSavedEdit` unchanged.
    2. Call `upsertActionGroup` with the example's id and a different name. Expect `actionGroups` unchanged and the example unchanged.
  - `runningAudiobookExampleWritesTags`:
    1. Copy `sample.mp3` into a temp dir and put a real `cover.jpg` beside it, using the fixture the existing importCover tests use.
    2. Load and select the file. `await runActionGroup(example)`, then `await saveChanges()`.
    3. Expect the on-disk GENRE to be `Audiobook`, COMMENT to be absent, and the cover to be non-nil.
  - Update any existing assertion on the old alert title, if one exists.
- [ ] **Step 2: Run** `make test-app`. Expect a compile failure: `exampleSavedEdit` is undefined.
- [ ] **Step 3: Implement** as described in Interfaces.
- [ ] **Step 4: Run** `make test-app`. Expect `** TEST SUCCEEDED **`.
- [ ] **Step 5: Commit** `git commit -m "AG: built-in example saved edit per tagging mode (read-only, never persisted)"`. Stage the three files by path.

---

### Task 2: Views, wording, docs and gate

**Files:**
- Modify:
  - `App/LinerApp.swift`: `actionGroupsMenu` at ~259-274, and the `Run on all` dialog at ~208-226, which needs no wording change
  - `App/Features/ActionGroups/ActionGroupsSheet.swift`
  - `CLAUDE.md`: the M6 paragraph
  - `docs/m8-manual-verification.md`: rename "Action Groups" to "Saved Edits" in the checks
- Create: `docs/saved-edits-manual-verification.md`

**Interfaces:** consumes Task 1's `exampleSavedEdit`, `isExampleSavedEdit`, `duplicateActionGroup(_:) -> UUID?`.

- [ ] **Step 1: Toolbar menu.**
  - Use the text from Global Constraints.
  - The example comes first (when present), then a divider, then the user's saved edits.
  - An empty user saved edit stays disabled, as today.
- [ ] **Step 2: Manager sheet.**
  - Two list sections, as described in Global Constraints. The example row shows the `lock` symbol.
  - Read-only editor for the example: the `ActionRow`s get `.disabled(true)` and a no-op save.
  - The `Duplicate` button and the duplicate icon button both call `model.duplicateActionGroup` and select the returned id.
  - − is disabled for the example.
  - Default selection on appear: the first user saved edit, else the example.
  - If the selection becomes invalid (for example after a mode switch), fall back the same way.
  - Footer Run uses the selected group, example or not. `selectedGroupIsEmpty` and the delete-name helpers must find the example too.
  - Apply the remaining text changes from Global Constraints.
- [ ] **Step 3: Docs.**
  - `CLAUDE.md` M6 paragraph: add one sentence. "Shown to users as **Saved Edits**, with a built-in, read-only example per tagging mode (`TaggingMode.exampleSavedEdit`) that can be run or duplicated but is never persisted; code names stay `ActionGroup*`."
  - Write `docs/saved-edits-manual-verification.md`, a numbered check with the expected result for each step:
    1. The toolbar says Saved Edits, and the example is listed first.
    2. Running the example on one file sets Genre and removes Comment (⌘Z undoes it).
    3. In Manage Saved Edits…, the example is under Examples with a lock, its controls are disabled, and − is disabled.
    4. Duplicate makes "Audiobook cleanup", which is editable; a second Duplicate makes "Audiobook cleanup 2".
    5. Switching to Music in Settings changes the example to "Album cleanup (Example)" in both the menu and the sheet.
    6. After a relaunch, the duplicates are still there and the example isn't duplicated in the file.
- [ ] **Step 4: Gate.** `make build`, then `make test-all-clean`. Expect the package suites and the app suite to pass, with `** TEST SUCCEEDED **`.
- [ ] **Step 5: Commit** `git commit -m "AG: show action groups as Saved Edits; example in menu and manager; docs"`. Stage the files above plus the spec and this plan.

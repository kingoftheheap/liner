# M8 PR 1: Behavior and Safety Fixes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix the eight behavior and safety problems in group B of `docs/m8-uiux-audit.md`.
- ⌘S ignores an edit in progress.
- ⌘Z takes over text undo.
- Action group delete has no confirmation; Return runs a group; Run has no busy state.
- `try?` hides failures.
- The "Save failed" alert title is reused for unrelated errors.
- Removing a cover has no confirmation.

**Architecture:**
- An edit being typed (Tag Panel field or inline table cell) is recorded on `LibraryModel` as a `PendingFieldEdit` on each keystroke. Save applies it first, so ⌘S saves typed text with no dependence on focus timing. Save, Undo and Redo enable from it.
- The pending edit keeps the files that were selected while typing, so changing the selection before the field loses focus can't move the edit to other files.
- `saveError: String?` becomes `alert: AppAlert?`, which carries a title.
- The remaining fixes are local to their views.

**Tech Stack:** Swift 6 strict concurrency, SwiftUI + AppKit (macOS 15), `@Observable` `LibraryModel`, Swift Testing app tests (`make test-app`).

**Spec:** `docs/superpowers/specs/2026-12-06-m8-behavior-fixes-design.md`

## Global Constraints

- Alert titles (title case):
  - `Couldn't Save` (save failures)
  - `Couldn't Rename` (rename failures)
  - `Save First` (rename blocked by unsaved changes; message unchanged: `Save your changes (⌘S) before renaming.`)
  - `Couldn't Import Cover`
  - `Couldn't Save Action Groups`
  - `Couldn't Export Cover`
  - Existing messages keep their text.
- Action group delete confirmation:
  - title `Delete "<name>"?`
  - message `Its <n> actions are deleted too. This can't be undone.` (use `^[\(n) action](inflect: true)` for the plural)
  - buttons `Delete Group` (`.destructive`) and `Cancel` (`.cancel`)
- Remove-cover confirmation:
  - title `Remove the cover from ^[\(n) file](inflect: true)?`
  - message `Nothing is written until you save. Cover changes can't be undone with ⌘Z.`
  - buttons `Remove Cover` (`.destructive`) and `Cancel`
- Shortcuts:
  - Action Groups: Run is ⌘Return (`.keyboardShortcut(.return, modifiers: .command)`) and has no `.defaultAction`. Done is `.cancelAction`.
  - Custom-source sheet: Done is `.cancelAction`, not `.defaultAction`.
- Covers stay off the undo stack (M4 decision). No VoiceOver, menu, empty-state or wording work beyond the strings above (PRs 2 and 3).
- Before the PR: `make test-all-clean`. Never commit:
  - `docs/filename_to_track_number.png`
  - `.superpowers/`
  - `audiobook-test/`

## Review Focus

1. **Blur after save:** after ⌘S saves a pending edit, the field losing focus later must not re-dirty the file or add an undo step. Task 1 test `pendingEditSavedByCommandS`.
2. **Selection change while typing:** type in a field, then click another row. The edit lands on the files selected while typing, not the new selection. Task 1 test `pendingEditKeepsTypingTargets`.
3. **Mixed field:** a pending empty value on a field that reads as "mixed" must not clear it (today's `commit()` rule). Task 1 test `pendingEditDropsNoOps`.
4. **Undo while typing:** ⌘Z while typing undoes the typing. After the field commits, ⌘Z undoes the tag edit. Manual check (Task 2).
5. **Loading clears pending edits:** opening another folder must not carry a pending edit over to new files. Task 1 test `loadClearsPendingEdit`.

---

### Task 1: Model: AppAlert and pending field edit

**Files:**
- Modify: `App/Features/FileList/LibraryModel.swift`:
  - `saveError` at line 34 and its writes at 292, 419, 470, 526 and 548
  - `setField`/`editTargets` at ~120-133
  - `loadFiles` at ~102
  - `saveChanges` at ~262
- Test: `AppTests/LibraryModelIntegrationTests.swift`

**Interfaces (produced, used by Tasks 2 and 3):**
- `struct AppAlert: Equatable, Sendable { let title: String; let message: String }`
- `var alert: AppAlert?` replaces `saveError`. Every former write sets a title from Global Constraints. A clean save or rename still sets `alert = nil`, as today.
- `struct PendingFieldEdit: Equatable, Sendable { let key: String; let value: String; let targets: Set<URL> }`
- `private(set) var pendingFieldEdit: PendingFieldEdit?`
- `func notePendingFieldEdit(_ key: String, value: String, targets: Set<URL>? = nil)`:
  - Targets default to `editTargets`.
  - Sets `pendingFieldEdit` to nil (not a pending change) in any of these cases:
    - the targets are empty
    - the field's state over the targets is `.mixed` and `value` is empty
    - the state is not mixed and `value == (uniformValue ?? "")`
  - Otherwise it stores the edit.
- `func commitPendingFieldEdit()`: if an edit is pending, clears it, then calls `setField(key, value:, targets:)` with its stored targets. Otherwise it does nothing.
- `var canSave: Bool { hasUnsavedChanges || pendingFieldEdit != nil }`
- `saveChanges()` calls `commitPendingFieldEdit()` first. `loadFiles(_:selectingAll:)` sets `pendingFieldEdit = nil`.

- [ ] **Step 1: Update the existing tests and write the new failing ones.**
  - Replace every `model.saveError` with `model.alert`:
    - `!= nil` stays as is
    - `== "Save your changes (⌘S) before renaming."` becomes `== AppAlert(title: "Save First", message: "Save your changes (⌘S) before renaming.")`
    - `.contains("Album")` becomes `model.alert?.message.contains("Album") == true`
  - Add title assertions where the failure kind is clear. For example:
    - the save-failure test near line 1331: `model.alert?.title == "Couldn't Save"`
    - the cover-import test near line 286: whichever alert the test leaves, assert its title
  - New tests (temp dir and `Harness.copy("sample.mp3", …)`, as in `editingTitleSavesToDisk`):
    - `pendingEditSavedByCommandS`:
      1. Load one file and select it. Call `notePendingFieldEdit("ARTIST", value: "Typed")`.
      2. Expect `canSave && !hasUnsavedChanges`.
      3. `await saveChanges()`. Expect the on-disk ARTIST to be `"Typed"`, `pendingFieldEdit == nil` and `!hasUnsavedChanges`.
      4. Remember `canUndo`. Call `commitPendingFieldEdit()`. Expect `!hasUnsavedChanges` and `canUndo` unchanged.
    - `pendingEditKeepsTypingTargets`:
      1. Load two files and select A. Note TITLE `"New"`.
      2. Set `selection = [B]`, then call `commitPendingFieldEdit()`.
      3. Expect `isDirty(A)` and `!isDirty(B)`.
    - `pendingEditDropsNoOps`:
      1. Two files with different TITLEs, both selected. `notePendingFieldEdit("TITLE", value: "")`. Expect `pendingFieldEdit == nil`.
      2. Select one file and note its current TITLE. Expect `pendingFieldEdit == nil` and `!canSave`.
    - `loadClearsPendingEdit`: note an edit, then `await loadFiles(urls, selectingAll: true)`. Expect `pendingFieldEdit == nil`.

- [ ] **Step 2: Run** `make test-app`. Expect a compile failure: `alert`, `AppAlert` and `notePendingFieldEdit` are undefined.
- [ ] **Step 3: Implement** as described in Interfaces. Update `LinerApp.swift`'s alert to compile:
  - `.alert(model.alert?.title ?? "", isPresented:…, presenting: model.alert)`
  - the message shows `alert.message`
  - Task 2 owns the rest of the view work.
- [ ] **Step 4: Run** `make test-app`. Expect `** TEST SUCCEEDED **`.
- [ ] **Step 5: Commit** `git commit -m "M8: AppAlert titles and pending field edit in LibraryModel"`. Stage the files by path.

---

### Task 2: Main window: Save, Undo and cover

**Files:**
- Modify:
  - `App/LinerApp.swift`: Save/Undo/Redo commands at lines 15-31, the toolbar Save at ~128-132, the alert at ~184-199
  - `App/Features/FileList/TagPanel.swift`: `TagPanelRow` at ~50-105, `CoverArtSection` at ~108-186
  - `App/Features/FileList/FileListTable.swift`: cell setup at ~115-123, `cellEdited` at ~177-186
  - `App/Features/Onboarding/GuideBar.swift:32`

**Interfaces:** consumes Task 1's `notePendingFieldEdit`, `commitPendingFieldEdit`, `pendingFieldEdit`, `canSave` and `alert`.

- [ ] **Step 1: Tag Panel row.**
  - Add `.onChange(of: text) { _, new in if focused { model.notePendingFieldEdit(key, value: new) } }`.
  - `commit()` (Return or losing focus) becomes `model.commitPendingFieldEdit()`. The mixed-field rule now lives in the model.
  - The row's clear button keeps calling `clearField`. It must also discard a pending edit for its key: call `notePendingFieldEdit(key, value: "")` before `clearField`, or add a model helper if cleaner.
- [ ] **Step 2: Inline table cells.**
  - Make the coordinator the cell field's `delegate` (`NSTextFieldDelegate`).
  - In `controlTextDidChange(_:)`, call `model.notePendingFieldEdit(spec.id, value: field.stringValue, targets: [rowURL])`.
  - `cellEdited` becomes `model.commitPendingFieldEdit()`. Ending an edit with nothing typed does nothing.
  - Resolve the row and column from the field, as `cellEdited` does today.
- [ ] **Step 3: Save enablement.** The menu Save, toolbar Save and the guide's Save step use `.disabled(!model.canSave)` instead of `!model.hasUnsavedChanges`.
- [ ] **Step 4: Undo and Redo while typing.**
  - In the Undo command: if `NSApp.keyWindow?.firstResponder` is an `NSTextView` with `isFieldEditor == true`, call `NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)`. Otherwise call `model.undo()`. Redo works the same way with `redo:`.
  - Disabled state: `.disabled(!model.canUndo && model.pendingFieldEdit == nil)`. Redo uses the same rule with `canRedo`.
- [ ] **Step 5: Alert.** Show `model.alert`'s title and message. Dismissing sets `model.alert = nil`.
- [ ] **Step 6: Cover.**
  - Remove asks first with a `confirmationDialog` (copy from Global Constraints, `n = model.selection.count`). Only `Remove Cover` calls `model.removeCoverArt()`.
  - On a failed write, `exportImage()` sets `model.alert = AppAlert(title: "Couldn't Export Cover", message: "\(error.localizedDescription) Choose another location and try again.")`.
- [ ] **Step 7: Run** `make build`, then `make test-app`. Expect `** TEST SUCCEEDED **`.
- [ ] **Step 8: Commit** `git commit -m "M8: Save commits the edit in progress; Undo while typing undoes typing; cover remove asks, export reports errors"`.

---

### Task 3: Sheets, Settings, manual script and gate

**Files:**
- Modify:
  - `App/Features/ActionGroups/ActionGroupsSheet.swift`: the button bar at ~40-44, the footer at ~138-160, `deleteSelected` and `runSelected` at ~187-201
  - `App/Features/Preferences/CustomSourceList.swift`: the binding at ~90-97, the alerts at ~150-175, add/duplicate/delete at ~205-256, the Done button at ~132-142
  - `App/Features/Preferences/SettingsView.swift:49-53`
- Create: `docs/m8-manual-verification.md`

- [ ] **Step 1: Action Groups.**
  - The minus button opens the delete confirmation (Global Constraints copy, with the selected group's name and action count). `Delete Group` calls the existing delete path.
  - Done gets `.keyboardShortcut(.cancelAction)`. Run gets ⌘Return and loses `.defaultAction`.
  - Add `@State private var isRunning = false`. `runSelected` sets it before `await model.runActionGroup` and clears it after.
  - While running: show a small `ProgressView` in the footer, disable Run and Done, and apply `.interactiveDismissDisabled(isRunning)`.
- [ ] **Step 2: Custom-source sheet.**
  - Replace `deleteErrorMessage: String?` with an `AppAlert?`-typed state shown by one `.alert`, titled from the value. The delete-secret failure keeps its message, titled `Couldn't Delete`.
  - Add, duplicate and delete use `do`/`catch`. They show `Couldn't Add Source`, `Couldn't Duplicate Source` or `Couldn't Delete` respectively, with the message `"\(error.localizedDescription) Try again."`.
  - The save that runs on every edit doesn't open an alert, which would interrupt typing. On failure it shows an inline red caption at the top of the editor pane: `Changes aren't being saved: <error>.` The caption clears on the next successful save.
  - Done becomes `.cancelAction`.
- [ ] **Step 3: Settings.** Clear uses `do`/`catch`:
  - On success it sets `message = "Cleared."` and empties the field.
  - On failure it sets `message = "Couldn't remove the token from the Keychain. Try again."` and leaves the field alone.
- [ ] **Step 4: Manual script** `docs/m8-manual-verification.md`, one numbered check per spec goal, each with the expected result:
  1. Type in a Tag Panel field without pressing Return or clicking out, then press ⌘S. The file saves and the `•` goes away. Do the same in an inline table cell.
  2. While typing, ⌘Z undoes the typing. After pressing Return, ⌘Z undoes the tag edit.
  3. Type in a field, then click another row. The edit stays on the first file.
  4. Action Groups:
     - minus asks before deleting
     - Return does not run the group
     - ⌘Return runs it
     - Esc closes the sheet
     - a running group shows a spinner and Run is disabled
  5. In the custom-source sheet, Return in a field doesn't close it.
  6. Remove cover asks first.
  7. Rename with unsaved changes shows the alert titled "Save First".
- [ ] **Step 5: Docs.** In `docs/m8-uiux-audit.md`, mark group B items 1-8 as fixed in this PR, with one line.
- [ ] **Step 6: Gate.** Run `make fmt`, then `make test-all-clean`. Expect the package suites and the app suite to pass, with `** TEST SUCCEEDED **`.
- [ ] **Step 7: Commit** `git commit -m "M8: action group delete asks, Return doesn't run, busy state; custom-source and token errors shown; manual script"`, staging the files above plus the spec and this plan.

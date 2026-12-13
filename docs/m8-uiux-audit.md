# M8 UI/UX audit (2026-12-06)

Read-only review of `App/` against a macOS HIG checklist (accessibility, keyboard, conventions, states, layout, copy). Three reviewers covered the main window, the toolbar sheets and Settings. Totals: about 21 high, 60 medium and 42 low.

The high findings in groups A and B were checked in the code by the controller. B1 was confirmed by hand. B2 comes from reading the code, without running the app. Line numbers are as of commit `76027ad`.

## A. VoiceOver: unnamed controls and color-only state (NFR-05)
- **Icon-only buttons, no label** (high):
  - `ActionGroupsSheet.swift:40-44` (+ / duplicate / −)
  - `CustomSourceList.swift:65-68` (+ / duplicate / −)
  - `CustomSourceEditor.swift:513-520` (transform chip edit / up / down / remove)
  - `CustomSourceEditor.swift:322-338, 381-383` (add/remove header, filter and map-value rows)
  - `TagPanel.swift:74-83` (per-field clear)
  - `GuideBar.swift:41-46` (✕)
  - Fix: `Label(…, systemImage:).labelStyle(.iconOnly)` or `.accessibilityLabel`, plus `.help`.
- **Unnamed fields, pickers and checkboxes** (high):
  - `TagPanel.swift:70`: `TextField(isMixed ? "Multiple values" : "")`, so every tag field is unnamed.
  - `ActionRow.swift:44-49, 131-135`: `Picker("")`, so "From" and "To" can't be told apart.
  - `TagSourceSheet.swift:282-284`: include checkbox `Toggle("")`.
  - `CustomSourceEditor.swift:373`: operator picker.
  - Fix: real titles plus `.labelsHidden()`.
- **State shown only by color or symbol** (high/medium):
  - `TagSourceSheet.swift:286-295`: length and low-confidence warnings are `.help` only.
  - `CustomSourceList.swift:78-83`: valid/error icon.
  - `CustomSourceList.swift:45`: lock icon.
  - `GuideBar.swift:24-35`: step done or not.
  - `FileListTable.swift:137`: the unsaved marker is a `"• "` text prefix inside the editable filename.
  - `TagSourceSheet.swift:279-311` (Get Tags), `RenameSheet.swift:40-50`, `QuickActionsSheet.swift:64-77`, `TrackNumberSheet.swift:33-48`: preview rows are read as fragments, and VoiceOver reads the decorative arrows. Fix: combine each row and hide the arrows.
- Medium:
  - The table has no accessibility label (`FileListTable.swift:18-26`).
  - The cover image is unlabelled (`TagPanel.swift:137-149`).
  - Progress indicators are unlabelled (`LinerApp.swift:83`, `CustomSourceTester.swift:485`).
  - Get Tags result rows are not combined into one element (`TagSourceSheet.swift:184-206`).

## B. Behavior and safety bugs found by the review

**Status: items 1-7 are fixed in the M8 behavior-fixes PR; item 8 now asks first (confirmed) and stays non-undoable by design (branch `m8-behavior-fixes`); verify with `docs/m8-manual-verification.md`.**

1. **⌘S does nothing while a Tag Panel field is mid-edit** (high). Confirmed by hand on 2026-12-06: with the cursor still in the field, Save is greyed out.
   - A field only commits on Return or blur (`TagPanel.swift:73, 90-93`).
   - Save is `.disabled(!model.hasUnsavedChanges)` (`LinerApp.swift:19-23`). Inline table cells behave the same way.
   - Fix: end editing (`makeFirstResponder(nil)`) before saving, and don't disable on the model flag alone.
2. **⌘Z takes over text-field undo** (medium). `CommandGroup(replacing: .undoRedo)` calls `model.undo()` even while typing (`LinerApp.swift:24-31`).
3. **Deleting an action group is immediate**, with no confirmation and no undo (high) (`ActionGroupsSheet.swift:43, 187-191`).
4. **Return runs the action group** (high). Run is `.defaultAction`, and Done has no `.cancelAction` (`ActionGroupsSheet.swift:141-148`).
5. **Action group Run has no busy state** (high), so a second Run can start (`ActionGroupsSheet.swift:193-200`).
6. **Failures that `try?` hides** (high):
   - custom source save on every edit, add, duplicate and delete (`CustomSourceList.swift:95, 216, 237, 254`)
   - Discogs token clear, which still reports "Cleared." (`SettingsView.swift:50`)
   - cover export (`TagPanel.swift:183`)
7. **The "Save failed" alert title is reused** for cover import, action group and "save before renaming" errors (medium) (`LinerApp.swift:184-199`, `LibraryModel.swift:419, 470, 526`).
8. **Remove cover is not undoable and not confirmed** (medium) (`TagPanel.swift:121`).

## C. Keyboard and menus (NFR-05, NFR-08)
- The menu bar has only Open Folder, Save, Undo and Redo. These have no menu item or shortcut: Get Tags, Rename, Number, Quick Actions, Action Groups, Reload, Show/Hide Inspector (`LinerApp.swift:15-31`).
- Sheets rely on implicit Esc: Cancel uses `role: .cancel` with no `.keyboardShortcut(.cancelAction)` in all six sheets.
- There is no initial focus in Get Tags, Rename or Quick Actions, or in the custom source list.
- Lists have no Delete key (`.onDeleteCommand`): action groups, actions and custom sources.
- Action reordering is drag only.
- In the custom source sheet, Done is `.defaultAction`, so Return in a field can close the sheet (`CustomSourceList.swift:132-142`).

## D. States and feedback
- With no folder open the file list is blank. Add an empty state: "Open a folder (⌘O) or drop audio files here."
- The Tag Panel says "Select files…" even when nothing is loaded.
- Save, Apply and Rename give no success feedback.
- Toolbar actions stay enabled while files load (`isLoading`).
- Disabled buttons don't say why:
  - Rename when nothing changes
  - Apply in Number and Quick Actions
  - the guide's Save step
  - toolbar items with no folder open
- Get Tags:
  - loading is a bare spinner with no text, and the results list stays clickable during a load
  - "No matches." gives no hint
  - `.decode` and `.notFound` both say "Couldn't reach…"
  - 4xx errors are called "Server error" (`TagSourceSheet.swift:450-466`)
- Custom source tester:
  - "Fix N validation errors above" points at errors that are off-screen
  - "No candidates parsed" and HTTP errors give no fix
  - it tests only the search request (a feature gap, not polish)
- Settings shows two status lines for one fact ("Token set" plus a stale "Saved.").
- Cover Paste is enabled with no image on the clipboard, and a failed drop is silent.

## E. Layout, copy and localization (NFR-04)
- Fixed-size sheets cannot resize and clip at larger text:
  - Get Tags, Rename, Number, Quick Actions, Action Groups
  - the 920×600 custom source sheet, which is wider than the 460-pt Settings window
- Fixed-width labels and columns appear in many rows. Settings lacks `.formStyle(.grouped)`.
- Numeric columns (Track, Year, Disc) are left-aligned with proportional digits (`FileListTable.swift:116`).
- Truncated filenames in preview rows have no tooltip. Rename truncates both the old and new name.
- The toolbar is one group of 10 items, which overflows at the minimum width.
- Naming:
  - "Open" vs "Open Folder…"
  - "Quick Action —" vs "Quick Actions"
  - action names in sentence case vs Title Case ("Set value" vs "Find & Replace")
  - "Tag Sources" / "Get Tags" / "Starters"
  - "Inspector" vs "tag panel"
  - bare "Save" / "Clear" for the token and secret
  - long guide step labels
- Localization blockers:
  - hand-built plurals (`n == 1 ? "" : "s"`) in `statusText`, `targetScopeLabel`, sheet titles, Settings and the tester
  - `String`-typed UI labels: `ColumnSpec` titles, `TaggingMode` labels, `QuickActionsSheet.Action.rawValue`, `friendly(_:)`, tester messages
  - Everything else is literal and `LocalizedStringKey`-friendly.

## Done well (keep)
- Every sheet that changes files previews first. Primary buttons are disabled when nothing would change.
- Running on the whole library and deleting a custom source both have destructive confirmations.
- System text styles and semantic colors are used throughout, with no hard-coded fonts or RGB colors. Durations use monospaced digits.
- The `NSTableView` gives native keyboard navigation, sorting, multi-select and column reordering.
- `ContentUnavailableView` is used for no selection, and the tester distinguishes not-resolved, empty and value with text.

## Low items (not listed individually)
About 42 in total, for example:
- Open Recent
- text selection for starter URL templates
- "—" read as "em dash"
- "sep" and "$1 refs" jargon
- the drop handler returning true when nothing was added
- per-column resizing masks
- the cover button row truncating at 260 pt

Full reviewer text is in the session transcript of 2026-12-06.

# M8 PR 2 of 3: VoiceOver and keyboard (short design)

## Intent
The M8 UI/UX audit (`docs/m8-uiux-audit.md`) groups A and C: a VoiceOver user meets unnamed buttons and fields, and state shown only by color or a symbol; a keyboard user can't reach most commands without the toolbar. PR 1 fixed behavior; this PR makes every control nameable and every command reachable from the menu bar and keyboard. Items deferred from PR 1 that fit here are included.

## Approaches
- **One PR for groups A and C (chosen, the user's three-PR split).**
- How the menu bar opens sheets (my call): the sheet flags move from `ContentView`'s `@State` into one `activeSheet` value on `LibraryModel`, which the toolbar and the menu commands both set. Rejected: SwiftUI focused-scene values, which add plumbing for a one-window app and can't be driven from app tests.

## Goals (the behavior a user should see)
1. **Every control has a name.**
   - Icon-only buttons get a VoiceOver name and a tooltip: Saved Edits + / duplicate / − ("Add Saved Edit", "Duplicate", "Delete"), custom sources + / duplicate / −, the custom-source editor's chip and row buttons, the Tag Panel's per-field clear ("Clear <field>"), the guide bar's ✕ ("Hide guide").
   - These small buttons get a full square click area (at least 24 × 24 pt), not just the drawn glyph. (The user found − hard to hit.)
   - Fields and pickers get real names, hidden visually where the layout already shows one: each Tag Panel field is named after its tag; action rows name their pickers ("Field", "From", "To", "Case"); the Get Tags include checkbox ("Include <file>"); the custom-source filter operator picker.
   - The file table, the cover image ("Cover art" / "No cover art") and progress spinners get labels.
2. **State isn't shown by color or symbol alone.**
   - Get Tags length and low-confidence warnings are readable text to VoiceOver, not tooltip-only.
   - Custom source valid/error icons and the lock on starters/examples read as "Valid", "Has errors", "Read-only".
   - Guide steps read as "done" / "not done".
   - The unsaved marker "•" reads as "Unsaved changes".
   - Preview rows in Get Tags, Rename, Quick Actions and Number read as one sentence ("old name, becomes new name"); the decorative arrows are hidden.
3. **Every toolbar command is in the menu bar with a shortcut.** (Proposed; the user can change any.)
   - File: Rename… ⇧⌘R
   - New **Tags** menu: Get Tags… ⇧⌘T, Number Tracks… ⇧⌘N, Quick Actions… ⇧⌘A, Saved Edits ▸ (the same items as the toolbar menu), Manage Saved Edits… ⇧⌘E
   - View: Reload ⌘R, Show/Hide Tag Panel ⌥⌘I (the toolbar's "Inspector" button)
   - Each is disabled when its toolbar button is (no files loaded).
4. **Sheets work from the keyboard.**
   - Esc cancels every sheet (Cancel gets `.cancelAction` in all six).
   - Focus starts in the first field of Get Tags (search), Rename (pattern) and Quick Actions, and on the custom source list.
   - The Delete key deletes the selected saved edit, action or custom source; deleting a saved edit or custom source asks first, as − does.
   - Actions in a saved edit can be reordered without dragging: "Move Up" / "Move Down" in each row's context menu.
5. **Deferred from PR 1:**
   - Undo/Redo are disabled when there is nothing to undo, including in sheet fields where only the field's own undo applies.
     - Known limit: in a sheet or Settings with no field focused, Undo stays enabled but does nothing — SwiftUI menu commands can't observe a text field's own undo history.
   - The library-window marker no longer overwrites SwiftUI's window identifier (window restoration keeps working).
   - Esc in an inline table cell always runs the deferred table reload.
   - `docs/m8-manual-verification.md` check 10 gets its precondition ("make one tag edit first").

## Non-goals
- Text under toolbar icons and toolbar regrouping, empty states, success feedback, wording, layout and localization (PR 3).
- "Why is this disabled" explanations (PR 3).
- No new features.

## Left to the builder
- Exact VoiceOver strings beyond those listed (plain, short, named after the visible label).
- Tests: app tests for `activeSheet` (each command sets it; disabled with no files), Undo/Redo enablement, and the Delete-key model paths. VoiceOver and keyboard behavior is checked by hand with a new `docs/m8-a11y-manual-verification.md` (VoiceOver on: ⌘F5).

# M8 PR 1 of 3: behavior and safety fixes (short design)

## Intent
The M8 UI/UX audit (`docs/m8-uiux-audit.md`, group B) found eight places where Liner doesn't do what you asked, does something you didn't mean, or hides a failure. Fix these before the accessibility and polish passes (PRs 2 and 3), so those passes start from correct behavior.

## Approaches (user picked 1)
1. Three PRs: behavior fixes (this one), then accessibility and keyboard, then states, layout and wording. Chosen: each PR is small enough to check by hand, and the bugs land first.
2. One PR for all ~120 findings. Rejected: too big to verify by hand.
3. Only behavior fixes and VoiceOver. Rejected for now; C to E would still be wanted.

## Goals (each with the behavior a user should see)
1. **⌘S saves what you just typed.**
   - Typing in a Tag Panel field or an inline table cell, then pressing ⌘S (or the toolbar Save, or the guide's Save step) commits the edit and saves it, with no Return needed.
   - Save stays enabled while files are loaded. With nothing to save it does nothing (today's `save()` already no-ops).
2. **⌘Z and ⇧⌘Z in a text field undo typing in that field.**
   - When a text field is being edited, Undo and Redo go to the field (the standard responder chain).
   - Otherwise they go to `model.undo()` / `model.redo()` as today.
3. **Deleting an action group asks first.** The confirmation is destructive-styled and names the group and how many actions it holds. Cancel is the default.
4. **Return no longer runs an action group.**
   - In the Action Groups sheet, Done is the cancel action (Esc).
   - Run has no Return shortcut and gets ⌘Return.
   - The custom-source sheet gets the same treatment: Done is the cancel action instead of the default, so Return in a field doesn't close the sheet.
5. **Action group Run shows it's busy.** While it runs, a progress indicator shows and Run and Done are disabled, so a second run can't start.
6. **Failures are shown, not swallowed.**
   - Custom source save (on edit, add, duplicate) and delete: show the error in the sheet's alert. Generalize the existing "Couldn't Delete" alert.
   - Discogs token Clear: show the error instead of "Cleared." when it fails.
   - Cover Export: show the error.
   - Each message says what failed and what to do.
7. **Alerts have the right title.** The main window's alert (today always "Save failed") is titled for what happened:
   - "Couldn't Save" for save failures
   - "Couldn't Import Cover"
   - "Couldn't Save Action Groups"
   - "Save First" for the rename block
8. **Removing a cover asks first.** "Remove the cover from N files?" with the note that nothing is written until Save. Cover edits stay off the undo stack, as decided in M4.

## Non-goals
- No VoiceOver labels, menu commands, empty states or wording changes beyond the messages above (PRs 2 and 3).
- Covers are not put on the undo stack.
- The custom-source tester is not changed.

## Builder's calls
- How the edit is committed before saving. For example, end editing by making the window's first responder nil, then save after the commit has reached the model. The proof is the manual check below.
- How alert titles are carried, for example a small title+message value in place of `saveError: String?`. Keep existing tests' meaning.
- Tests: app tests where a model seam exists, such as the alert title per failure kind and an action-group delete still deleting after confirmation (model level). The views are checked by hand with a short addition to the manual script, covering items 1, 2, 4 and 5.

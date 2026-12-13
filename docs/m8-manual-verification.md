# M8 behavior fixes: manual verification

Open a folder with at least 3 audio files. Each check lists the expected result.

1. Save while typing.
   - Type in a Tag Panel field without pressing Return or clicking out, then press ⌘S.
   - Expected: the file saves and the `•` goes away.
   - Repeat in an inline table cell. Expected: same result.
   - Type several characters in an inline table cell. Expected: the edit is not cancelled after the first keystroke.
2. Undo while typing.
   - While typing in a field or inline cell, press ⌘Z. Expected: the typing is undone.
   - Press Return, then ⌘Z. Expected: the tag edit is undone.
3. Selection change while typing.
   - Type in a field, then click another row. Expected: the edit stays on the first file; the second file is unchanged.
4. Saved Edits sheet.
   - Click the minus button. Expected: a confirmation titled `Delete "<name>"?` appears; Cancel keeps the saved edit, Delete Saved Edit removes it.
   - Press Return. Expected: the saved edit does not run.
   - Press ⌘Return. Expected: the saved edit runs.
   - Press Esc. Expected: the sheet closes.
   - Run a saved edit. Expected: a spinner shows, Run and Done are disabled, and the sheet cannot be dismissed until it finishes.
5. Custom-source sheet (Settings, Manage Custom Sources).
   - Press Return in a field. Expected: the sheet does not close.
   - Press Esc. Expected: the sheet closes.
6. Remove cover.
   - Click Remove Cover. Expected: a confirmation appears; nothing changes until you confirm.
7. Rename with unsaved changes.
   - Edit a tag, then open Rename. Expected: an alert titled `Save First`.
8. Esc in an inline cell.
   - Type in an inline cell, press Esc, then press ⌘S.
   - Expected: the cancelled text is NOT saved, the cell shows the old value, and Save greys out again if nothing else changed.
9. Return in confirmations.
   - Open the delete confirmation (Saved Edits sheet, minus button), press Return. Expected: the saved edit is NOT deleted.
   - Click Remove Cover, press Return in the confirmation. Expected: the cover is NOT removed.
10. Undo in a sheet field (precondition: make one tag edit in the main window first, so the model has something to undo).
   - Open Quick Actions, type in the find field, press ⌘Z. Expected: the typing is undone and no tag changes in the main window.

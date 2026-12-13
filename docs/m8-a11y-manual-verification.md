# M8 keyboard and accessibility: manual verification

Open a folder with at least 3 audio files unless a check says otherwise. Each check lists the expected result. Nothing here was run by an agent; no agent can drive the macOS UI.

## Shortcuts

1. Menu shortcuts with a folder open.
   - Press ⇧⌘R, ⇧⌘T, ⇧⌘N, ⇧⌘A, ⇧⌘E (close each sheet with Esc between).
   - Expected: Rename, Get Tags, Number Tracks, Quick Actions and Manage Saved Edits open, in that order. Tags ▸ Saved Edits lists the same items as the toolbar menu.
2. Shortcuts with no folder.
   - Launch with no folder (or close it). Open the File, Tags and View menus.
   - Expected: Rename, every Tags item and Reload are greyed out and their shortcuts do nothing. Show/Hide Tag Panel (⌥⌘I) still works.
3. Menus while a sheet is open.
   - Open any sheet, then open the Tags menu.
   - Expected: all Tags items, Rename, Reload and Open Folder are greyed out. No second sheet can open.
4. Menus while Settings is the front window.
   - Open Settings (⌘,) and open the Tags and View menus.
   - Expected: the library commands are greyed out.
5. Menu cleanup.
   - Open the View menu. Expected: "Show Tab Bar" is not there.

## Esc, focus, Delete, move

6. Esc closes each sheet.
   - Open Rename, Number Tracks, Quick Actions, Get Tags (on the search screen, the results screen and the preview screen), Manage Saved Edits, and Manage Custom Sources (Settings, then "Manage Custom Sources…"). Press Esc in each.
   - Expected: each closes. Get Tags also stops any running lookup.
7. Initial focus.
   - Open Get Tags, Rename, Quick Actions, and Manage Custom Sources.
   - Expected: the caret is already in the search field, the pattern field, the Pattern field (or the Find field after switching to Find & Replace), and the source list, respectively. Typing goes there without a click.
8. Delete in the Saved Edits list.
   - Select one of your own saved edits (click it so the list is focused), press Delete.
   - Expected: the "Delete …?" confirmation opens and nothing is deleted until you confirm. Select the example (lock icon), press Delete. Expected: nothing happens.
9. Delete in the actions list.
   - Select an action row (click the row, not a text field in it), press Delete.
   - Expected: the action is removed with no confirmation and the change persists after closing and reopening the sheet.
10. Delete while typing.
    - Click into the saved edit's Name field, type a word, press Delete several times.
    - Expected: text is deleted; the saved edit and its actions are untouched, and no confirmation opens. Repeat in a Value/Find field inside an action row, and in a Custom Source editor text field. Expected: same, text only.
11. Delete in the custom source list.
    - Select one of your sources, press Delete. Expected: the "Delete this custom source?" confirmation opens. Select a starter (iTunes, Deezer), press Delete. Expected: nothing happens.
12. Move Up / Move Down.
    - Control-click (or right-click) an action row in a saved edit with 3 or more actions.
    - Expected: the first row's Move Up and the last row's Move Down are greyed out. Choosing one moves the row and the order is still the same after closing and reopening the sheet.
13. Esc in a table cell.
    - Double-click a title cell, type new text, press Esc.
    - Expected: the cell shows the old value, the row has no unsaved marker, and Save is greyed out if nothing else changed.

## Undo and window

14. Undo in the main window.
    - Open a folder, make no edits. Open the Edit menu. Expected: Undo is greyed out. Edit a tag, press ⌘Z: the edit is undone.
15. Undo in a sheet field.
    - Make one tag edit in the main window first. Open Quick Actions, type in the Find field, press ⌘Z. Expected: the typing is undone and no tag in the main window changes.
16. Undo in a sheet with no field focused.
    - Make one tag edit, open Rename, click the sheet's blank area so no field has focus, press ⌘Z. Expected: nothing changes in the sheet or in the main window.
17a. Reload asks before discarding edits.
    - Edit a tag without saving, press ⌘R. Expected: a "Discard unsaved changes?" dialog. Cancel keeps the edit; Reload discards it. With nothing unsaved, ⌘R reloads at once.
17. Window position kept.
    - Move and resize the window, quit with ⌘Q, relaunch. Expected: the window opens at the same place and size.

## Looks

18. Empty field placeholder.
    - Select one file with an empty Comment (or other) field, then select files with different Title values.
    - Expected: the empty field shows no placeholder text. Only the field with different values shows "Multiple values".
19. Enlarged buttons still tidy.
    - Look at the custom source editor (chips and rows with Edit / Move Up / Move Down / Remove, and the Add/Remove row buttons) and the Tag Panel clear buttons.
    - Expected: rows are aligned and none is taller or cramped; each button's clickable area is about 24 pt square (click just outside the icon, inside the square).
19a. Selected action row.
    - In the Saved Edits sheet, select an action row in a saved edit. Expected: a normal selection highlight, and its controls still take clicks.

## VoiceOver (turn on with ⌘F5)

20. Icon buttons.
    - Move to the + / − buttons in the Saved Edits sheet and the Custom Sources sheet. Expected: "Add Saved Edit", "Duplicate", "Delete", "Add Custom Source". The guide bar close button reads "Hide guide".
21. Tag Panel field.
    - Move to the Title field. Expected: it reads "Title". The clear button reads "Clear Title".
22. Unsaved marker.
    - Edit a tag, then move to that file's name cell in the list. Expected: its label reads "Filename, Unsaved changes" ("Filename" when clean) and its value is the file name.
23. Get Tags preview row.
    - Run a lookup to the preview screen and move to a row. Expected: it reads as one sentence, "<old>, becomes <new>"; the include checkbox reads "Include <file name>".
24. Guide step.
    - Open a folder so the guide bar shows. Move to a step. Expected: it reads its name and "done" or "not done".

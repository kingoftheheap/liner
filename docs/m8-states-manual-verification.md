# M8 states and feedback: manual verification

Run these on the Mac host after `make build` and `make run`. The app tests and package tests cover the model logic. These checks cover what only a person can see or click.

Use a folder with at least 20 audio files for the loading checks. Use one folder with some files already numbered and one saved edit that has steps.

## 1. Toolbar

1. Names under icons, order, and minimum width.
   - Launch the app with no folder open. Read the toolbar left to right.
   - Expected: each button shows its name under its icon. Order: Open, Reload | Get Tags, Number, Quick Actions, Saved Edits | Rename, Save | Columns, Tag Panel. There is a small gap between groups.
   - If names do not show under icons, report it as a failure. A fallback is planned.
2. Toolbar at the minimum window width.
   - Drag the window narrower until it stops at 820 pt. Open a folder.
   - Expected: no button is clipped. Items that do not fit move into the » overflow menu, and each one still works from there.
3. Toolbar with no folder.
   - With no folder open, hover over Get Tags, Number, Quick Actions, Rename, Save, and Reload.
   - Expected: each button is greyed out. Its tooltip reads `Open a folder first.` (Save included.)
4. Saved Edits menu with no folder.
   - With no folder open, click Saved Edits in the toolbar.
   - Expected: the menu opens. Each saved edit is greyed out with `Open a folder first.` A saved edit with no steps is greyed out with `<name> has no steps`.

## 2. Saved Edits sheet

1. Manage Saved Edits with no folder.
   - With no folder open, choose Saved Edits ▸ Manage Saved Edits… from the toolbar.
   - Expected: the sheet opens. You can select a saved edit and read its steps.
2. Run is disabled with no folder.
   - In that sheet, select a saved edit that has steps.
   - Expected: Run is disabled. Hover over it: `Open a folder first.`
3. Duplicate naming.
   - In the sheet, select a user saved edit named `Tidy` and choose Duplicate. Duplicate selects the new copy, so click `Tidy` again, then choose Duplicate a second time.
   - Expected: the list shows `Tidy`, `Tidy 2`, `Tidy 3`, in that order. Each copy sits right after its source.
4. Built-in example is not editable.
   - Select the built-in example for the current mode and choose Duplicate.
   - Expected: a copy appears with the example's steps. The built-in example itself is unchanged and cannot be deleted.

## 3. Empty states

1. Empty window.
   - Launch with no folder open.
   - Expected: the file list shows `Open a folder (⌘O) or drop audio files here.` with an `Open Folder…` button. Clicking the button opens the folder picker.
2. Drop a folder on the empty window.
   - Quit and relaunch Liner to get the empty window (there is no Close Folder command). Drag a folder from Finder onto the empty list.
   - Expected: the folder loads. The empty message is replaced by the file list.
3. Tag Panel with no folder.
   - With no folder open, look at the Tag Panel.
   - Expected: it shows `No folder open`.
4. Tag Panel with files, nothing selected.
   - Open a folder, then click empty space in the list to clear the selection.
   - Expected: the Tag Panel shows `No Selection`.

## 4. Status bar flashes

Each message appears both as a banner over the bottom of the file list and in the status bar, and fades after about 4 seconds. The status bar then returns to the file count.

1. Save.
   - Edit one field on one file. Press ⌘S.
   - Expected: the status bar shows `Saved 1 file.` With 2 or more files it shows `Saved 2 files.` It disappears after about 4 seconds.
2. Rename.
   - Open the Rename sheet with a pattern that changes at least one name. Apply.
   - Expected: `Renamed <n> file(s).` with the correct count, singular for 1.
3. Number and Quick Actions Apply.
   - Open Number, set a start number, Apply. Then open Quick Actions, enter a change, Apply.
   - Expected: each shows `Applied to <n> file(s) — review, then Save.` The status bar also shows the flash, not just the sheet.
4. Saved edit run.
   - Select a folder. Run a saved edit with steps from the toolbar menu.
   - Expected: `Applied to <n> file(s) — review, then Save.`
5. Flash replaced.
   - Run two actions within 4 seconds.
   - Expected: the second message replaces the first and the timer restarts. The first message does not come back.
6. Banner does not block the list.
   - While a banner is showing, click a row under it and drag a folder onto the list.
   - Expected: the click selects the row and the drop loads the files. The banner never blocks either.

## 5. Loading a large folder

1. Commands are disabled while loading.
   - Open the 20-file folder, or a larger one. Watch the toolbar and the Saved Edits menu while files load.
   - Expected: the status bar shows `Loading…`. These are greyed out: Open, Reload, Get Tags, Number, Quick Actions, Saved Edits (the toolbar menu and the Tags menu items), Rename, Save, and the guide bar's Save step. The menu-bar Open Folder, Reload, Save, Rename and Tags items are greyed out too. Columns and Tag Panel stay enabled. The Tag Panel shows `Loading…` while no files have loaded yet.
2. Commands return after loading.
   - Wait for loading to finish.
   - Expected: the status bar shows the file count again. The controls listed in 5.1 are enabled again (Save only if there are unsaved changes).
3. Flash during a load.
   - Start a load, then save an edit before the load finishes if possible. This is hard to time. Skip if the load is too fast.
   - Expected: no `Saved` text stays on the status bar after the load ends.

## 6. Disabled reasons

1. Rename caption.
   - Open Rename with a pattern that produces the same names as today.
   - Expected: the primary button is disabled, with the grey caption `Nothing to rename: every name already matches.`
2. Number and Quick Actions caption.
   - Open Quick Actions with settings that change nothing. Open Number on a folder where every track already has the number it would get.
   - Expected: the Apply button is disabled, with the grey caption `No changes to apply.`
3. Guide Save step.
   - With no unsaved edits, hover over the Save step in the guide bar.
   - Expected: the tooltip reads `Nothing to save yet.`
4. Number when every track already matches.
   - Open Number on files already numbered in the same order, with the same options.
   - Expected: the Apply button is disabled, with the caption `No changes to apply.` Change Start at to a different number: Apply turns on and the caption goes away.
5. Rename when no name can change.
   - Open Rename with a pattern where every file has a problem (for example, a pattern that is empty for every file).
   - Expected: the caption reads `Nothing can be renamed: see the problems below.`

## 7. Get Tags

1. Searching text.
   - Open Get Tags. Search for a common album title. Watch the sheet while the search runs.
   - Expected: a spinner appears with the text `Searching…` beside it. The results list cannot be clicked during the search.
2. Loading release text.
   - Click a search result.
   - Expected: a spinner appears with `Loading release…` beside it. The results list cannot be clicked during the load.
3. No-match text.
   - Search for a nonsense string such as `zzqxw plimt`.
   - Expected: `No matches. Try fewer words, or search by album or book title only.`
4. Apply message.
   - Pick a result and click Apply.
   - Expected: the sheet closes and the status bar shows `Applied to N files — review, then Save.` with N the number of files changed.
5. Offline error.
   - Turn Wi-Fi off. Search again. Turn Wi-Fi back on when done.
   - Expected: `Couldn't reach MusicBrainz. Check your internet connection.` (use the source you chose).

## 8. Settings: Discogs token line

1. Steady line.
   - Open Settings (⌘,) and go to the Discogs token.
   - Expected: no Keychain password prompt. The token box is empty. One status line reads `Token set` or `No token set`, matching what is stored.
2. Save Token.
   - Enter a token and click `Save Token`.
   - Expected: the box empties. The line reads `Saved.` for about 4 seconds, then returns to `Token set`.
3. Remove Token.
   - Click `Remove Token`.
   - Expected: the line reads `Removed.` for about 4 seconds, then returns to `No token set`.

## 9. Cover art

1. Paste with no image.
   - Copy some text. Select a file and look at the cover well's Paste action.
   - Expected: Paste is greyed out. Copy an image (for example, a screenshot). Come back to the app. Paste is enabled.
2. Drop a non-image on the cover well.
   - Drag a `.txt` or `.pdf` file onto the cover well.
   - Expected: an alert titled `Couldn't Use That File` with the message `Drop a PNG or JPEG image.`
3. Drop a valid image.
   - Drag a PNG onto the cover well.
   - Expected: the cover appears in the well with no alert.

## 10. Custom source tester

1. Validation line.
   - Open Settings ▸ Manage Custom Sources…. Starters are read-only and have no tester. Duplicate a starter, then edit the copy. Clear the copy's search URL template.
   - Expected: the `Run` button in the Test section is greyed out, and an orange line reads `Fix "<first error>" (and <n> more) before testing.` If there is only one error, the parenthesis is dropped.
2. HTTP error.
   - Set a URL template that returns HTTP 404 (for example, `https://example.com/does-not-exist?q={query}`). Click Run with a query.
   - Expected: the message ends with `Check the URL template and the auth settings.`
3. No candidates.
   - Set a results path that matches nothing (for example, `nothing.here`). Click Run.
   - Expected: the message ends with `Check the results path.`

4. Empty sample query.
   - Clear the Sample query box.
   - Expected: Run is greyed out, and a grey line reads `Type a sample query, then click Run.` Hovering Run shows `Type a sample query first.`

## 11. Custom source draft guard

1. Set up a failed save.
   - An invalid edit does not make saving fail; saving fails only on disk errors. Suggested way to cause one (not guaranteed to work on every setup):
     1. In Terminal run `chmod a-w ~/Library/Application\ Support/Liner/CustomSources`.
     2. In Liner, edit a custom source (duplicate a starter first if there is none). The caption `Changes aren't being saved` appears.
     3. When you are done with section 11, run `chmod u+w ~/Library/Application\ Support/Liner/CustomSources` to restore.
2. Ask before switching.
   - Click another source in the list.
   - Expected: a dialog asks `Discard unsaved changes to "<name>"?` with buttons Discard and Keep Editing. Discard is marked destructive.
3. Keep Editing.
   - Click Keep Editing. The dialog closes and the first source stays selected with your edits.
   - Then click a different source again.
   - Expected: the dialog appears again, and the click still works after Keep Editing. If the source does not change after you choose Keep Editing and click again, report it as a failure. This is a known risk.
4. Discard.
   - Click another source, then choose Discard.
   - Expected: the other source is selected and the edits are gone.

## 12. Deferred from PR 2

These checks come from `docs/m8-a11y-manual-verification.md`. Run them there. This list repeats their titles so you can find them.

17. Window position kept.
18. Empty field placeholder.
19. Enlarged buttons still tidy.
20. Icon buttons (VoiceOver).
21. Tag Panel field (VoiceOver).
22. Unsaved marker (VoiceOver).
23. Get Tags preview row (VoiceOver).
24. Guide step (VoiceOver).

Turn on VoiceOver with ⌘F5 for checks 20 to 24.

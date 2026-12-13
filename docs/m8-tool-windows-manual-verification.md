# M8 tool windows: manual verification

Run these on the Mac host after `make build` and `make run`. The app tests and package tests cover the model logic. These checks cover what only a person can see or click.

What changed: Quick Actions, Number Tracks and Saved Edits are now movable windows, not sheets. Esc closes Settings, and the toolbar has a Settings (gear) button. Find & Replace has a `Whole field only` box. Esc closes the panels and the Custom Sources window. Manage Custom Sources opens in its own window.

Setup:
- A folder with at least 20 audio files, opened in Liner.
- Two files in a second folder, for section 5. Set the Title of one to `aaaaaa` and the Title of the other to `aaaaaaaa`, and save.
- A saved edit you made before this build, for section 5.
- A saved edit with an "Import cover" step, and a large `cover.jpg` next to the files, for section 3.

Names to look for: toolbar Quick Actions, Number, Saved Edits. Menu Tags ▸ Number Tracks… (⇧⌘N), Quick Actions… (⇧⌘A), Manage Saved Edits… (⇧⌘E). Settings (⌘,) ▸ Manage Custom Sources….

## 1. Panels open, stack and stay put

1. Open each panel three ways.
   - For Quick Actions: click the toolbar button. Close the panel. Choose Tags ▸ Quick Actions…. Close it. Press ⇧⌘A.
   - Repeat for Number (title `Number Tracks`, ⇧⌘N) and Saved Edits (Manage Saved Edits…, ⇧⌘E).
   - Expected: each way opens the same panel. Titles read `Quick Actions`, `Number Tracks`, `Saved Edits`.
2. The library window can come in front of a panel.
   - Open Quick Actions and drag it so it overlaps the file list. Click a row in the file list, or drag the library window by its title bar.
   - Expected: the library window comes in front and covers the panel. The panel stays open.
   - Press ⇧⌘A. Expected: the panel comes back in front.
3. Switching apps leaves the panel in place.
   - With a panel open, click another app (Finder).
   - Expected: the panel stays visible, like any other window. Click back to Liner: everything is as you left it.
4. Reopen while open keeps typed text.
   - Open Quick Actions (⇧⌘A). Click in the `Pattern` box, press ⌘A, type `abc`.
   - Click any row in the main window's file list. (The rows inside the panel are a read-only preview; they can't be selected.)
   - Press ⇧⌘A.
   - Expected: the same panel comes to the front with `abc` still in `Pattern`. No second Quick Actions window appears.
5. Reopen after Close keeps last values.
   - Quick Actions: set `Pattern` to `xyz`, click `Close`, press ⇧⌘A. Expected: `Pattern` shows `xyz`. This is intended. Set it back to `%track% - %title%`.
   - Number Tracks: press ⇧⌘N, click the up arrow next to `Start at` twice, click `Close`, press ⇧⌘N. Expected: `Start at` shows the raised number.
   - Saved Edits: press ⇧⌘E, click a different saved edit in the left list, click `Done`, press ⇧⌘E. Expected: that saved edit is still selected.

## 2. Live preview and Apply

1. Preview follows the selection.
   - Open Quick Actions with a change typed that affects names or tags. Click other files in the list.
   - Expected: the preview updates for the new selection. Do the same in Number Tracks.
2. Apply keeps the panel open.
   - In Quick Actions, click `Apply`. (Saved Edits: click `Run`.)
   - Expected: the panel stays open. The status bar shows `Applied to <n> file(s) — review, then Save.` The file list shows the changes.
3. ⌘Z with no field focused.
   - After step 2, click the panel's title bar or empty space so no text field is active. Press ⌘Z.
   - Expected: the last Apply is undone. The file list shows the old values.
4. ⌘Z while typing.
   - Click in the Find field. Type `hello`. Press ⌘Z.
   - Expected: only the typing is undone. The last Apply stays in place.
5. Return applies again.
   - With a panel focused, press Return.
   - Expected: Apply runs again, because Apply stays open and is the default button. Each Apply is undoable and unsaved. This is expected.
6. Number Tracks Apply.
   - Open Number Tracks, change Start at, click `Apply`.
   - Expected: the panel stays open. Track values change in the list. ⌘Z (no field active) undoes it.

## 3. Esc closes

Do this for Quick Actions, Number Tracks and Saved Edits. Click into the panel first so it is the key window.

1. Esc with a text field focused.
   - Click in a text field. Press Esc.
   - Expected: the panel closes.
2. Esc with a list focused.
   - Reopen. Click a row in a list (Saved Edits: the saved edits list). Press Esc.
   - Expected: the panel closes.
3. Esc with a checkbox focused.
   - Quick Actions: reopen, set the Action picker to Find & Replace, then click the `Whole field only` checkbox. Press Esc.
   - Number Tracks: reopen, click the `Reorder by detected chapters` checkbox. Press Esc.
   - Saved Edits has no checkbox in its main view. Skip this check for it.
   - Expected: the panel closes.
4. Esc with a closed picker focused.
   - Reopen. Click a picker so it is focused, then close it without changing it. Press Esc.
   - Expected: the panel closes.
5. Esc with nothing focused.
   - Reopen. Click the panel's empty space. Press Esc.
   - Expected: the panel closes.
6. Esc with a picker menu open.
   - Reopen. Click a picker so its menu opens. Press Esc.
   - Expected: only the menu closes. The panel stays. Press Esc again: the panel closes.
7. Esc with a confirmation dialog.
   - Open Saved Edits. Select a saved edit that has steps. Select no files in the library. Click `Run`.
   - Expected: a dialog asks `Run on all <N> files?`. Press Esc. Only the dialog closes. The panel stays and nothing ran.
8. Custom Sources window.
   - Open Settings (⌘,) ▸ Manage Custom Sources…. Press Esc.
   - Expected: the Custom Sources window closes. Settings stays open.
   - Reopen it. Click in a text field in the editor, press Esc. Expected: the window closes.
   - Settings itself: with Settings key, press Esc. Expected: Settings closes. Reopen it, click in the Discogs token field, press Esc. Expected: Settings closes.
   - Toolbar: click the gear (Settings) at the right end of the library window's toolbar. Expected: Settings opens.
9. Esc is unchanged in the library window.
   - Close all panels. Double-click a cell in the file list to edit it. Type a change. Press Esc.
   - Expected: the edit is cancelled and the old value returns. The library window stays open.
10. Esc during Saved Edits run is blocked.
    - Select the saved edit with the "Import cover" step. Select all files. Click `Run`.
    - While it runs, try each: press Esc, click `Done`, click the red close button, press ⌘W.
    - Expected: the panel stays open for all four. Some may beep. After the run ends, the panel closes normally with Esc.
    - A run is quick unless a cover is imported. Use a large `cover.jpg` and many files so you have time to try. If it ends too fast, report that, not a failure.
11. Japanese or Chinese input (optional).
    - Skip if you do not use one. Switch to a Japanese or Chinese input source. Click in a panel text field. Start typing so the text is underlined (composing). Press Esc.
    - Expected: the composition is cancelled. The panel stays open. Press Esc again: the panel closes.

## 4. Gating

A panel cannot be opened while Get Tags or Rename is showing. So open the panel first, then open the sheet from the library window.

1. Get Tags open.
   - Open Quick Actions and type a change. Click Get Tags in the library window.
   - Expected: the panel stays open. `Apply` is greyed out with the caption `Close Get Tags first.`
   - Do the same with Number Tracks (`Apply`) and Saved Edits (`Run`, with a saved edit selected).
   - Close Get Tags. Expected: `Apply` turns on and the caption goes away.
2. Rename open.
   - Open Quick Actions and type a change. Click Rename in the library window.
   - Expected: the panel stays open. `Apply` is greyed out with the caption `Close Rename first.`
   - Do the same with Number Tracks and Saved Edits.
   - Close Rename. Expected: `Apply` turns on.
3. Loading a large folder.
   - Open Quick Actions. Open the 20-file folder, or a larger one. Watch the panel.
   - Expected: while loading, `Apply` is greyed out with the caption `Wait for the folder to finish loading.` This caption takes priority over the other captions. When loading ends, the caption goes away.
4. No folder.
   - Quit and relaunch Liner with no folder open. Open Saved Edits. Select a saved edit with steps. Click `Run`.
   - Expected: `Run` is greyed out and the caption `Open a folder first.` shows (both).
5. No changes.
   - With a folder open, open Number Tracks on files already numbered in the same order.
   - Expected: `Apply` is greyed out with the caption `No changes to apply.`

## 5. Whole field only

1. Quick Actions.
   - Open the folder whose file Titles are `aaaaaa` and `aaaaaaaa`. Select both files.
   - Open Quick Actions. Set the Action picker to Find & Replace and the Field picker to `Title`. Find `aaaaaa`, Replace `X`. Turn `Whole field only` on.
   - Expected: the preview shows `aaaaaa` becoming `X`. `aaaaaaaa` is unchanged.
   - Turn the box off. Expected: `aaaaaaaa` now changes too (`aaaaaaaa` becomes `Xaa`).
2. Saved edit step.
   - Open Saved Edits. Duplicate a saved edit or add a new one. Add a Find & Replace step. Set Find `aaaaaa`, Replace `X`, turn `Whole field only` on.
   - Run it on both files.
   - Expected: only `aaaaaa` changes. `aaaaaaaa` is unchanged.
3. Old saved edits still run.
   - Run a saved edit you made before this build, on files where it should change something.
   - Expected: it runs exactly as before. Its Find & Replace steps show `Whole field only` off.

## 6. Custom Sources window

1. Opens centered.
   - Open Settings (⌘,) ▸ Manage Custom Sources….
   - Expected: a window titled `Custom Sources` opens in the center of the screen, fully on screen.
2. Opens once.
   - Click the Settings window. Click Manage Custom Sources… again.
   - Expected: the same window comes to the front. No second window appears.
3. Window menu.
   - Open the Window menu while it is open.
   - Expected: `Custom Sources` is listed. This is expected.

## 7. Position memory

1. First open position.
   - Quit and relaunch Liner. Open a folder. Open Quick Actions for the first time.
   - Expected: it opens near the top-right of the library window, fully on screen.
   - A panel taller than the screen (Saved Edits on a small display) opens with its title bar above the top of the screen. This is a known limit and does not fail this check.
2. Remembers where you left it.
   - Drag a panel to a new spot. Close it. Reopen it.
   - Expected: it opens at the spot you left it.
3. Remembers after relaunch.
   - Quit Liner. Relaunch. Open a folder. Open the same panel.
   - Expected: it opens at the same spot. Repeat for Number Tracks and Saved Edits.

## 8. VoiceOver

Turn on VoiceOver with ⌘F5. Turn it off when done.

1. Panel title.
   - Open each panel.
   - Expected: VoiceOver reads the title: `Quick Actions`, `Number Tracks`, `Saved Edits`.
2. Controls by name.
   - Move through each panel with VO+Right Arrow.
   - Expected: it reads `Close` (Saved Edits: `Done`), `Apply` (Saved Edits: `Run`), and in Quick Actions `Whole field only`, each by name.

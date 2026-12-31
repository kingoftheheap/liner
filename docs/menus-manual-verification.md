# Menus, filter and Help (#69, #70): manual verification

These checks cover what the automated tests could not see: how the new menu items, dialogs, filter box, right-click menu and Help window look and behave on screen. `MenuBarTests` already checks that the menu items exist and that no two share a shortcut, and `LibraryModelIntegrationTests` checks what lands on disk. This script is the on-screen half.

It is written to be run by Claude with computer use, or by hand.

## Instructions for the runner

- Use only the test folder `~/LinerMenuTest` made in Setup. Never open another folder: these checks remove tags and covers.
- Do the checks in order. Several rely on the state the previous check left.
- For each check, record **PASS**, **FAIL** or **BLOCKED** in the results table at the end. For a FAIL, write one line saying what was seen instead, and take a screenshot.
- If an unexpected dialog appears (for example "Save changes?"), note it, choose **Don't Save**, and continue.
- "Status bar" means the line of text at the bottom of the Liner window. "Tag Panel" means the editing panel on the right.
- After any check that changes tags, nothing is written to disk until **File ▸ Save (⌘S)**.

## Setup

Run once in Terminal. It needs the repo checked out at `~/GitHub/liner`.

```sh
# 1. Build and install the current main (has #69 and #70).
cd ~/GitHub/liner && git checkout main && git pull --ff-only && make package
hdiutil attach -nobrowse dist/Liner.dmg
ditto "/Volumes/Liner/Liner.app" /Applications/Liner.app
hdiutil detach "/Volumes/Liner"

# 2. Test folder: three audio files and a cover image.
rm -rf ~/LinerMenuTest && mkdir ~/LinerMenuTest
cp Fixtures/sample.m4a ~/LinerMenuTest/alpha.m4a
cp Fixtures/sample.mp3 ~/LinerMenuTest/beta.mp3
cp Fixtures/sample.flac ~/LinerMenuTest/gamma.flac
sips -s format png -z 300 300 \
  /System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericFolderIcon.icns \
  --out ~/LinerMenuTest/cover.png
```

Then:

1. Quit Liner if it is running, and open `/Applications/Liner.app`. If the first-launch sheet appears, choose **Music**.
2. Choose **File ▸ Open Folder… (⌘O)**. Press ⇧⌘G, type `~/LinerMenuTest`, press Return, then click **Open**.
3. Expected: the list shows `alpha.m4a`, `beta.mp3`, `gamma.flac`, all three selected. The status bar reads "3 files — 3 selected".
4. Seed known values. With all three selected, click the Tag Panel's **Album** field, type `Test Album`, and press Return. Then click only `gamma.flac` in the list, set **Artist** to `Zebra Band` (Return), and set **Title** to `Gamma Song` (Return).
5. Press ⌘S. Expected: no file name has a leading "•", and the status bar shows no "unsaved".

## Rerun after PR #75 (start here for the second run)

This section stands alone: run it instead of sections A–F. It checks only the four fixes from PR #75. The installed app and `~/LinerMenuTest` were already reset, so skip the Terminal part of Setup.

**R0. Start.**
- If Liner is open, quit it (choose **Don't Save** if asked). Open `/Applications/Liner.app`.
- Choose **File ▸ Open Folder… (⌘O)**, press ⇧⌘G, type `~/LinerMenuTest`, press Return, click **Open**.
- Expected: `alpha.m4a`, `beta.mp3`, `gamma.flac` listed, all selected.
- Select only `gamma.flac`. In the Tag Panel set **Artist** to `Zebra Band` (Return) and **Title** to `Gamma Song` (Return). Press ⌘S.

**R1. Paste Tags leaves encoder fields out (was A8).**
- Note which rows the Tag Panel shows for `beta.mp3` (select only beta and look). There should be no row labelled **Encoder** or **ENCODER**.
- Select only `gamma.flac` and choose **Edit ▸ Copy Tags**. Select only `beta.mp3` and choose **Edit ▸ Paste Tags**.
- Expected: beta shows Artist "Zebra Band" and Title "Gamma Song". **No Encoder (ENCODER) row appears** in the Tag Panel. (In the first run an Encoder row reading `Lavf62.12.101` appeared here.)
- Press ⌘Z. Expected: beta's Artist and Title go back to what they were, and its "•" goes away.

**R2. A newly shown column scrolls into view (was C2).**
- Make the window narrow enough that the list's columns don't all fit (or check that the right-most column is already near the right edge).
- Choose **View ▸ Columns ▸ Composer** (or any column without a checkmark).
- Expected: the list scrolls sideways on its own so the new column, at the right end, is visible without scrolling by hand. (In the first run it was added off-screen.)
- Choose the same column again to hide it. Expected: it disappears, and the list doesn't jump to some other column.
- Repeat with the toolbar's **Columns** menu. Expected: the same.

**R3. Help menu item has no shortcut (was E1).**
- Open the **Help** menu.
- Expected: **Liner Help** with no shortcut shown beside it. Choose it. Expected: the Liner Help window opens (seven headings, text wraps).

**R4. ⌘? opens the Help menu search (was E2).**
- Close the Help window (Esc). Click the file list so the Liner window is in front. Press ⌘? (⇧⌘/).
- Expected: the Help menu opens with the caret in its search field. Type `Liner`. Expected: **Liner Help** is listed; choose it and the Liner Help window opens.
- If ⌘? still does nothing at all, record **FAIL** and note it. That would mean macOS itself isn't sending ⌘? to the Help menu in this setup, which is outside Liner's code.

**R5. Help window minimum size (was E4).**
- With the Liner Help window open, drag its bottom-right corner up and to the left as far as it goes.
- Expected: it stops at about 420 points wide and 320 tall, not at just the title bar. No text is drawn under the title bar. The text scrolls, and the Backups section can be reached.

**R6. VoiceOver (was F1). Needs a person; computer use can't hear VoiceOver.**
- Press ⌘F5 to turn on VoiceOver. Press ⌘F to move to the filter box.
- Expected: VoiceOver says "Filter" or "Filter files", then "text field". Press ⌘F5 to turn it off.

| Check | Result | Note (FAIL only) |
|---|---|---|
| R0 | PASS |  |
| R1 | PASS |  |
| R2 | PASS |  |
| R3 | PASS |  |
| R4 | PASS (by hand) | Checked by hand with a real keyboard: ⌘⇧? (that is, ⌘? on a US keyboard) opens the Help menu search. Computer use couldn't send it: its ⇧⌘/ reached neither Liner nor Finder. Searching `Liner` lists **Liner Help**, and choosing it opens the window. |
| R5 | PASS | Stops at 420 × 352 pt (≈ 420 × 320 content plus title bar); text rewraps, scrolls, and Backups is reachable. While scrolling, text fades under the translucent title bar (standard macOS scroll-edge effect), which was accepted. |
| R6 | PASS (by hand) | Checked by hand with VoiceOver: the filter box is announced as "Filter". |

Rerun by Claude with computer use on 2026-12-11 against `/Applications/Liner.app` (Finder shows it modified today at 08:56). `~/LinerMenuTest` was already reset; R0's edits to gamma were saved. Extra observations: in R1 the paste carried only real tags, with no Encoder row; in R2 hiding the column returned the list to its left edge (File first), which is where it was before the column was added.

## A. Edit menu (#69, #70)

**A1. Menu contents.**
- Open the **Edit** menu.
- Expected: below the system's Cut/Copy/Paste items are, in groups: **Select All Files**, **Deselect All ⌥⌘A**, **Filter Files… ⌘F**; **Copy Tags**, **Paste Tags**, **Clear Field**; **Paste Cover**, **Remove Cover…**, **Remove Tags…**. Undo ⌘Z and Redo ⇧⌘Z are at the top.

**A2. What is greyed out with a selection and no Tag Panel focus.**
- Click `alpha.m4a` in the list (so the list, not a text field, has focus). Open **Edit**.
- Expected: **Paste Tags** is greyed (nothing copied yet) and **Clear Field** is greyed (no Tag Panel field focused). Every other Liner item is enabled.

**A3. Deselect All and Select All Files.**
- Press ⌥⌘A. Expected: no row is selected and the status bar has no "selected" part. Open **Edit**: Deselect All, Copy Tags, Paste Cover, Remove Cover… and Remove Tags… are now greyed; Select All Files is enabled.
- Choose **Edit ▸ Select All Files**. Expected: all three rows are selected ("3 selected").

**A4. ⌘A still selects text in a field.**
- Click into the Tag Panel's **Album** field (shows "Test Album") and press ⌘A.
- Expected: the text "Test Album" is highlighted. The file selection does not change. Press Esc, then click a row in the list to leave the field.

**A5. Paste Cover with no image on the clipboard.**
- Select only `alpha.m4a`. In the Tag Panel, select the Album field's text and press ⌘C (the clipboard now holds text). Click the `alpha.m4a` row again.
- Choose **Edit ▸ Paste Cover**.
- Expected: the system alert sound plays, the cover well stays empty, and `alpha.m4a` gets no "•".

**A6. Paste Cover with an image.**
- In Finder, open `~/LinerMenuTest/cover.png` in Preview. In Preview press ⌘A, then ⌘C. Close Preview and return to Liner.
- With `alpha.m4a` selected, choose **Edit ▸ Paste Cover**.
- Expected: the folder icon image appears in the Tag Panel's cover well, and `alpha.m4a` shows "•" (unsaved).
- Press ⌘S. Expected: the "•" goes away and the cover stays.

**A7. Remove Cover… asks first.**
- With `alpha.m4a` selected, choose **Edit ▸ Remove Cover…**.
- Expected: a dialog titled "Remove the cover from 1 file?" with the message "Nothing is written until you save. Cover changes can't be undone with ⌘Z." and buttons **Remove Cover** and **Cancel**.
- Click **Cancel**. Expected: the cover is still shown.
- Click the Tag Panel's cover **Remove** button. Expected: the same dialog appears (shared with the menu). Click **Cancel**.

**A8. Copy Tags and Paste Tags.**
- Select only `gamma.flac`. Choose **Edit ▸ Copy Tags**.
- Expected: a banner near the bottom of the list reads "Copied tags from gamma.flac."
- Select only `beta.mp3`. Open **Edit**. Expected: **Paste Tags** is now enabled. Choose it.
- Expected: `beta.mp3`'s Tag Panel shows Artist "Zebra Band", Title "Gamma Song", Album "Test Album", and `beta.mp3` shows "•". No **Encoder** row appears for beta: encoder fields describe the copied file only and are not pasted. A banner reads "Applied to 1 file — review, then Save."
- Press ⌘Z. Expected: beta's Artist and Title go back to what they were before the paste (empty if the fixture had none), and the "•" goes away.

**A9. Clear Field.**
- Select all three files (Edit ▸ Select All Files). Click into the Tag Panel's **Album** field. Open **Edit**.
- Expected: **Clear Field** is enabled now. Choose it.
- Expected: the Album field is empty and loses focus, all three files show "•", and the Album column (if shown) is empty for all three.
- Press ⌘Z. Expected: Album reads "Test Album" again and the "•" marks go away.

**A10. Remove Tags….**
- Select only `alpha.m4a` (it has a cover since A6). Choose **Edit ▸ Remove Tags…**.
- Expected: a dialog titled "Remove all tags from 1 file?" with the message "Every field and the cover art are removed. Nothing is written until you save. ⌘Z brings back the fields but not the cover." and buttons **Remove Tags** and **Cancel**.
- Click **Remove Tags**. Expected: every Tag Panel field for alpha is empty, the cover well is empty, alpha shows "•", and a banner reads "Removed tags from 1 file — review, then Save."
- Press ⌘Z. Expected: the fields come back (Album "Test Album"); the cover stays empty.
- Choose **Edit ▸ Remove Tags…** again and confirm. Press ⌘S, then **View ▸ Reload (⌘R)**.
- Expected: after the reload, alpha's fields and cover are still empty (written to disk). beta and gamma are unchanged.

## B. Filter (#70)

**B1. ⌘F focuses the filter box.**
- Click a row in the list, then press ⌘F.
- Expected: the caret is in the "Filter files" search box at the right end of the toolbar. With the Tag Panel closed it opens from a magnifying-glass button there (#117).

**B2. Filter by file name.**
- Type `beta`.
- Expected: only `beta.mp3` is listed. The status bar reads "3 files — 1 shown …". Files that were selected but are now hidden are deselected.

**B3. Filter by tag value, any case.**
- Clear the box and type `ZEBRA`.
- Expected: only `gamma.flac` is listed (its Artist is "Zebra Band").

**B4. No matches.**
- Clear the box and type `nothing matches`.
- Expected: the list area shows a "No Results" view mentioning the search text.

**B5. Esc clears the filter.**
- With the caret in the filter box, press Esc.
- Expected: the box is empty and all three files are listed again.

**B6. Select All Files selects only what is shown.**
- Type `gamma` in the filter box. Choose **Edit ▸ Select All Files**.
- Expected: the status bar shows "1 selected", not 3.

**B7. A selected row doesn't vanish while you edit it.**
- With `gamma.flac` selected and the filter still `gamma`, change its Title in the Tag Panel to `Renamed Title` and press Return.
- Expected: `gamma.flac` stays listed (its file name still matches). Now set the filter to `Zebra`. With gamma still selected and listed, change Artist to `Other` and press Return.
- Expected: `gamma.flac` stays listed even though it no longer matches, because it is selected.
- Press ⌘Z twice to undo both edits, then press Esc in the filter box.

**B8. Opening a folder clears the filter.**
- Type `beta` in the filter box. Choose **File ▸ Open Folder…** and open `~/LinerMenuTest` again (choose **Don't Save** if asked).
- Expected: the filter box is empty and all three files are listed and selected.

**B9. Filter box with no files.**
- Close the window's folder: quit and relaunch Liner without opening a folder (or skip if a folder reopens automatically).
- Expected: the filter box is greyed out. Press ⌘F: nothing happens (Filter Files… is greyed in Edit).

## C. View ▸ Columns (#69)

**C1. Same items as the toolbar.**
- Open a folder (`~/LinerMenuTest`) if B9 closed it. Open **View ▸ Columns**.
- Expected: Title, Artist, Album, Album Artist, Year, Track, Disc, Genre, Composer, Comment, with a checkmark beside each column currently shown.
- Open the toolbar's **Columns** menu. Expected: the same items with the same checkmarks.

**C2. Toggling from the View menu.**
- In **View ▸ Columns**, choose a column without a checkmark (for example **Composer**).
- Expected: a Composer column appears at the right end of the list, and the list scrolls so it is visible. Reopen **View ▸ Columns** and the toolbar **Columns** menu: both show Composer checked.
- Choose **Composer** again. Expected: the column disappears.

## D. Right-click menu on the file list (#69, #70)

**D1. Right-click an unselected row.**
- Select only `alpha.m4a`. Right-click `beta.mp3`.
- Expected: `beta.mp3` becomes the only selected row, and a menu opens with: **Rename…**; **Copy Tags**, **Paste Tags**; **Paste Cover**, **Remove Cover…**, **Remove Tags…**.

**D2. Paste Tags is greyed until something is copied.**
- Quit and relaunch Liner, open `~/LinerMenuTest`, then right-click any row.
- Expected: **Paste Tags** is greyed. Choose **Copy Tags**, right-click again: **Paste Tags** is enabled.

**D3. Items open the same dialogs as the menus.**
- Right-click a row and choose **Remove Cover…**. Expected: the "Remove the cover from 1 file?" dialog. Click **Cancel**.
- Right-click a row and choose **Remove Tags…**. Expected: the "Remove all tags from 1 file?" dialog. Click **Cancel**.
- Right-click a row and choose **Rename…**. Expected: the Rename sheet opens. Press Esc.

**D4. Right-click below the last row.**
- Press ⌥⌘A to deselect everything, then right-click the empty area below the last row.
- Expected: no menu appears (or an empty one does not show).

## E. Help (#70)

**E1. Help menu item.**
- Open the **Help** menu.
- Expected: it has **Liner Help**, with no shortcut shown beside it. Choose it. Expected: a "Liner Help" window opens with the headings Open files, Edit tags, Save, Get tags online, Rename files, Other tools, Backups. The text wraps inside the window, with nothing cut off at the right edge.

**E2. Keyboard shortcut.**
- Close the Help window (Esc). Press ⌘? (⇧⌘/).
- Expected: the Help menu opens with the caret in its search field. Type `Liner`. Expected: **Liner Help** is listed; choosing it opens the Liner Help window.

**E3. Esc closes it and it doesn't reopen on launch.**
- Press Esc with the Help window in front. Expected: it closes. Quit and relaunch Liner. Expected: the Help window does not reappear on its own.

**E4. Help window scrolls.**
- Open Liner Help and make the window as small as it goes.
- Expected: it stops at about 420 × 320 points, not at just the title bar. The text scrolls, and the Backups section can be reached without any text drawn under the title bar.

## F. Accessibility spot checks

**F1. VoiceOver names.**
- Turn on VoiceOver (⌘F5). Move to the filter box.
- Expected: VoiceOver reads "Filter" (or "Filter files"), text field. Turn VoiceOver off (⌘F5).

**F2. Keyboard only.**
- With the file list focused, press ⌘F, type `alpha`, press Tab.
- Expected: focus moves out of the filter box to another control (not stuck). Press Esc in the filter box to clear it.

## Cleanup

```sh
rm -rf ~/LinerMenuTest
```

## Results

First run below. After the follow-up PR (Help shortcut, Help window size, Encoder not pasted, new column scrolled into view), rerun **A8, C2, E1, E2, E4**, and F1 by hand.

| Check | Result | Note (FAIL only) |
|---|---|---|
| Setup | PASS |  |
| A1 | PASS |  |
| A2 | PASS |  |
| A3 | PASS |  |
| A4 | PASS |  |
| A5 | PASS |  |
| A6 | PASS |  |
| A7 | PASS |  |
| A8 | PASS |  |
| A9 | PASS |  |
| A10 | PASS |  |
| B1 | PASS |  |
| B2 | PASS |  |
| B3 | PASS |  |
| B4 | PASS |  |
| B5 | PASS |  |
| B6 | PASS |  |
| B7 | PASS |  |
| B8 | PASS |  |
| B9 | PASS |  |
| C1 | PASS |  |
| C2 | PASS |  |
| D1 | PASS |  |
| D2 | PASS |  |
| D3 | PASS |  |
| D4 | PASS |  |
| E1 | FAIL → fixed in the follow-up PR, rerun | Help menu shows **Liner Help** with no ⌘? shortcut next to it. The window itself is correct: all seven headings, text wraps, nothing cut off. |
| E2 | FAIL → fixed in the follow-up PR, rerun | ⇧⌘/ (sent as shift+cmd+/, cmd+shift+/ and cmd+?) opened nothing, neither the Liner Help window nor the system Help menu search. Other ⌘ shortcuts worked in the same run. Rerun R4 found computer use cannot send ⇧⌘/ to any app, so this row does not show the shortcut was broken; it was removed anyway (see E1). |
| E3 | PASS |  |
| E4 | PASS |  |
| F1 | BLOCKED | Computer use can't capture VoiceOver's caption panel (VoiceOver can't be granted), so what it reads isn't observable. Needs a human check. |
| F2 | PASS |  |

Run by Claude with computer use on 2026-12-11 against `/Applications/Liner.app` (Finder shows it dated Dec 8, 12:28; it has the #69/#70 menus and filter box). The Terminal part of Setup was already done; Setup steps 1–5 were run in the app. No FAIL screenshots were saved to disk.

### Notes on passing checks
- **A5:** the system alert sound can't be heard by computer use; the cover well stayed empty and no "•" appeared.
- **A8:** Paste Tags also copied gamma's **Encoder** (`Lavf62.12.101`) onto beta; after ⌘Z an empty **Encoder** row stayed in the Tag Panel.
- **A9:** with all three files selected, the cover well shows alpha's cover although only alpha has one.
- **B2:** only beta was selected, so "hidden selected files are deselected" was exercised in B3 instead (beta, hidden by the `ZEBRA` filter, was deselected).
- **C2:** a newly shown column is added off-screen to the right, so the list has to be scrolled to see it.
- **D3:** **Remove Cover…** is enabled for beta, which has no cover, and its dialog still appears.
- **E4:** the Help window has no useful minimum height: it can be shrunk to just its title bar. The text still scrolls to the end of Backups, but at that size it draws underneath the title bar and its buttons.
- **B9 (side note):** with no folder open, Edit ▸ Undo, Redo, Cut, Copy, Paste, Delete and Select All all look enabled.

Cleanup (`rm -rf ~/LinerMenuTest`) was not run; the test folder is still in place.

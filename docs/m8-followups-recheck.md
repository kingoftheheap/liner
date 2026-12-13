# Liner re-check: fixes after the first computer-use run

For a computer-use agent. Click, type and read the screen. Record pass or fail for every numbered step. For a fail, write the step number and what you saw.

This re-checks only what failed or couldn't be checked in `docs/m8-followups-results.md`. The full script is `docs/m8-followups-manual-verification.md`.

## Rules
- Use only the copy of Liner named below, and only the folders in `~/Desktop/liner-checks`.
- Don't edit any file in the Liner repository checkout.
- **If a macOS Keychain password prompt appears, stop.** Don't type a password and don't click Deny. Write down the step and ask the user. Nothing in this script uses Discogs, so a prompt is unexpected.
- Don't press ⌘S unless a step says to.
- "Make an edit" means: click `a1.mp3`, click the **Title** field in the Tag Panel on the right, type the text the step gives, and press **Return**. Expected: the status bar shows `1 unsaved`.

## 0. Setup
1. If Liner is running, choose **Liner ▸ Quit Liner**. If an alert asks about unsaved changes, click **Don't Save**.
2. "Relaunch" means: in Finder press **⇧⌘G**, go to `.worktrees/checks/DerivedData/Build/Products/Debug/` in the Liner repository checkout, and double-click **Liner.app**. (That worktree was removed after the merge; to rerun, see step 0.2 of `docs/m8-followups-manual-verification.md`.) Don't use the Dock. This is a new build from 2026-12-08, so use this path even if Liner was launched before.
3. Relaunch. Expected: the library window opens. If a "What do you tag most?" sheet appears, click **Music**.
4. "Open a folder" means: click the toolbar **Open** button, press **⇧⌘G**, go to `~/Desktop/liner-checks/<folder>`, and click **Open**.

---

## R1. File ▸ Close (⌘W)
1. Click the **File** menu. Expected: a **Close** item with the shortcut ⌘W, above **Save**. Press **Esc** to close the menu.
2. Open `GuardA` (no edits). Press **⌘W**. Expected: the window closes, with no alert. Relaunch.
3. Open `GuardA`. Make an edit, typing `CloseW1`. Press **⌘W**. Expected: the alert `Do you want to save the changes you made?`, and the window stays open. Click **Cancel**. Expected: still `1 unsaved`.
4. Press **⌘W** and click **Don't Save**. Expected: the window closes. Relaunch, then open `GuardA`. Expected: nothing unsaved, and `a1.mp3`'s Title is not `CloseW1`.
5. Make an edit, typing `CloseW2`. Press **⌘W** and click **Save**. Expected: the window closes. Relaunch, then open `GuardA`. Expected: `a1.mp3`'s Title is `CloseW2`.
6. Press **⌘,** to open Settings, then press **⌘W**. Expected: Settings closes, with no alert.

## R2. The Tag Panel box resets after Don't Save
1. Open `GuardA`. Make an edit, typing `Stale`. Leave the cursor in the Title box.
2. Open `GuardB` and click **Don't Save**. Expected: `GuardB` loads.
   - The Title box shows GuardB's own value for the selection (a title, empty, or `Multiple values`), **not** `Stale`.
   - The Title box no longer has a blue focus ring.
3. Open `GuardA`. Expected: no alert, and `a1.mp3`'s Title is `CloseW2`, not `Stale`.

## R3. Quit while a sheet is open
1. With `GuardA` open, make an edit, typing `QuitSheet`.
2. Click the toolbar **Get Tags** button. While its sheet is open, press **⌘Q**. Expected: nothing happens; Liner keeps running and Get Tags stays open. (macOS ignores Quit while a sheet is open.)
3. Click **Cancel** in Get Tags. Press **⌘Q**. Expected: the alert. Click **Cancel**. Expected: Liner keeps running, `1 unsaved`.
4. Choose **Edit ▸ Undo** until the status bar shows no "unsaved".

## R4. Sheets can be resized
1. Open `pr3b-check`. Click the toolbar **Rename** button.
2. Drag the sheet's bottom-right corner outward by about 200 points. Expected: the sheet grows.
3. Drag the same corner inward past where it started. Expected: it stops at about its original size. Click **Cancel**.
4. Click the toolbar **Get Tags** button. Repeat steps 2 and 3 on it. Expected: the same. Click **Cancel**.

## R5. Saved Edits rows fit the panel
1. Press **⇧⌘E**. Click **+** to add a saved edit.
2. From **Add Action**, add **Find & Replace**, **Merge Fields** and **Split Field**.
3. Expected, without widening the panel:
   - Each row shows its title (`Find & Replace`, `Merge Fields`, `Split Field`) on its own line, with the controls on the line below.
   - Every control is fully visible; nothing is cut off at the right edge, and there is no horizontal scroll bar.
4. Click inside the **Merge Fields** separator box (it shows `-`). Expected: a text cursor appears in the box. Press **⌘A**, then **Delete**. Expected: the box is empty and shows the placeholder `Separator`, and the Merge Fields row is still there.
5. Select the new saved edit in the left list, click **−**, and confirm. Click **Done**.

## R6. Tooltips
Hover the mouse still over each item for 3 seconds.
1. Hover over the toolbar **Tag Panel** button. Expected: the tooltip `Show or hide the Tag Panel`.
2. Click the toolbar **Rename** button. Hover over a name in the **new-name** (right) column. Expected: a tooltip with that full name. Click **Cancel**.
3. Press **⇧⌘N**. Hover over a file name in the preview. Expected: a tooltip with the full name. Close the panel.
4. If a tooltip doesn't appear, hover over the toolbar **Settings** (gear) button for 3 seconds. Write down whether its tooltip `Settings (⌘,)` appears. This tells us whether tooltips show for computer use at all.

## Cleanup
1. Choose **Liner ▸ Quit Liner**. If the alert appears, click **Don't Save**.
2. Leave `~/Desktop/liner-checks` in place.

## Report

| Step | Result | Note |
|---|---|---|
| R1.1 | | |
| … | | |

---

## Round 3 (build of 2026-12-08 ~10:55): checks for the last fixes

Quit Liner (**Liner ▸ Quit Liner**, **Don't Save** if asked) and relaunch from the same Debug path before starting.

### R7. Title box after Undo (was R3.4)
1. Open `GuardA`. Make an edit, typing `UndoBox`, and leave the cursor in the Title box.
2. Choose **Edit ▸ Undo**. Expected: nothing unsaved, and the Title box at once shows the restored value (not `UndoBox`), with no blue focus ring.

### R8. Saved Edits text boxes (was R5.4)
1. Press **⇧⌘E**, click **+**, and add **Merge Fields** from **Add Action**.
2. Click **once** inside the separator box (it shows `-`) and type `x`. Expected: the text cursor is in the box after that one click, and `x` appears. The row does **not** turn blue.
3. Press **Delete** until the box is empty. Expected: the box shows the placeholder `Separator`, and the Merge Fields action is still there.
4. Each action's title line has a **⊖** button on the right. Click it. Expected: that action is removed.
5. Add **Set Value**, right-click its row. Expected: **Move Up**, **Move Down**, and **Delete Action**. Choose **Delete Action**. Expected: removed.
6. Select the new saved edit in the left list, click **−**, confirm. Click **Done**.

### R9. Tooltips in the tool panels (was R6.3)
1. Open `pr3b-check` and press **⌘A**.
2. Press **⇧⌘N**. Hold the mouse still over a file name in the preview for 3 seconds. Expected: a tooltip with the full name. Close the panel.
3. Press **⇧⌘A**. Hold the mouse still over a file name in the left column of the preview for 3 seconds. Expected: a tooltip with the full name. Close the panel.

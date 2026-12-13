# #15 / #12 manual check: CI .dmg, String Catalog

- **Build:** branch `ci-dmg-string-catalog`, debug build.
- **Test files:** `ManualTest/LinerCatalogTest`, which holds one copy of `Fixtures/sample.mp3`.
- **Time:** about 5 minutes.
- **How to record:** write PASS or FAIL under each check. For a FAIL, add what you saw.

The interface text in English should look exactly as before. These checks cover the few places whose code changed.

---

## A. The unsaved-changes prompt (text, Return and Esc)

**Steps**
1. Open `ManualTest/LinerCatalogTest` (⌘O). Type a new Title in the Tag Panel and press Return.
2. Press ⌘O and choose the same folder.
3. Press **Esc**.
4. Press ⌘O again, choose the folder, and press **Return**.

**PASS if all are true:**
- Step 2: the prompt reads "Do you want to save the changes you made?", then "Your changes will be lost if you don't save them.", with the buttons stacked as **Save** (default), **Don't Save** and **Cancel**.
- Step 3: the prompt closes and the edit is still unsaved.
- Step 4: Return saves, and the folder opens again with the new Title.

## B. Panels and labels

**Steps**
1. Press ⌘O and look at the panel, then click Cancel.
2. Select the file. In the Tag Panel's cover area, choose the file-picker button for setting a cover, look at the panel, then click Cancel.
3. In Saved Edits (⇧⌘E), add a **Merge Fields** action.
4. In Settings ▸ Manage Custom Sources…, open a source you can edit (Duplicate a built-in one if there is none). Add a filter row with **Add Filter**, look at its operator menu, then remove the row.

**PASS if all are true:**
- Step 1: the button reads **Open**, and the message reads "Choose a folder of audio files".
- Step 2: the button reads **Set Cover**.
- Step 3: the → arrow still shows between the fields.
- Step 4: the operator menu still shows `=` and `≠`.

## D. Settings fits on the screen (found in the first run)

**Steps**
1. Open Settings (⌘,).
2. Scroll to the bottom of the window.

**PASS if all are true:**
- Step 1: the whole window is on screen, including its bottom edge. On a display taller than about 1150 pt, the window is as tall as its contents, with no empty space at the bottom.
- Step 2: scrolling reaches **Manage Custom Sources…**, and clicking it opens the Custom Sources window.

## C. CI (no action needed now)

GitHub has had no macOS runner available, so the new CI steps have not run yet. Once a runner picks up a push to main, the run's **Artifacts** list should hold `Liner-main-<commit>` containing `Liner.dmg`.

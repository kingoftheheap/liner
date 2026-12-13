# #5 / #7 manual check: Quick Actions on filenames and several fields, format patterns

- **Build:** branch `qa-filenames-patterns`, debug build (`make run`).
- **Test files:** `ManualTest/LinerQuickActions` in the project folder (git-ignored), holding `01 the first day.mp3`, `02 the second day.mp3` and `03 the third day.flac`. Copies of `Fixtures/sample.*`: Title `Liner Sample`, Artist `Test Artist`, Album `Test Album`, no Comment.
- **Time:** about 15 minutes.
- **How to record:** tick PASS or FAIL for each check. On FAIL, write what you saw.

---

## A. Several fields at once

**Steps**
1. Open `ManualTest/LinerQuickActions` (⌘O) and select all 3 files (⌘A).
2. Open Tags ▸ Quick Actions… (⇧⌘A) and choose **Change Case**.
3. Check the controls, then open the field menu (it shows "Title") and also tick **Artist** and **Album**.
4. Choose **UPPERCASE** in the case menu.

**PASS if all are true:**
- Step 3: an **Apply to** switch shows **Fields | Filename**, with Fields selected; the field menu shows "Title".
- After step 3 the menu's label reads "Title, Artist, Album".
- The preview has 9 rows (3 per file), with a column naming the field: Title `Liner Sample → LINER SAMPLE`, Artist `Test Artist → TEST ARTIST`, Album `Test Album → TEST ALBUM`.
- Click **Apply**: the file list shows the three fields in capitals, files marked unsaved. Press ⌘Z: all three fields go back in one step.

## B. Filenames: Change Case

**Steps**
1. With the files still selected and nothing unsaved (⌘Z from A, or Save), choose **Change Case**, switch **Apply to** to **Filename**, and choose **Title Case**.

**PASS if all are true:**
- The field menu is hidden.
- Preview rows: `01 the first day.mp3 → 01 The First Day.mp3`, and the same for 02 (`.mp3`) and 03 (`.flac`); the extensions don't change.
- The note at the bottom says "Renames the files on Apply. Each original is backed up first."
- Click **Apply**: the file list shows the new names; Finder shows the same names in the folder.

## C. Filenames: Find & Replace, and the unsaved-edits guard

**Steps**
1. Choose **Find & Replace**, Apply to **Filename**. Find ` Day`, Replace ` Night`.
2. Before applying, edit any file's Title in the Tag Panel so a change is unsaved. Look at the Apply button.
3. Undo that edit (⌘Z), then click **Apply**.

**PASS if all are true:**
- Preview: `01 The First Day.mp3 → 01 The First Night.mp3` (and 02, 03).
- Step 2: Apply is disabled and the caption reads "Save your changes (⌘S) first: renaming reloads the files."
- Step 3: the files are renamed to "… Night".

## D. Copy Field from a pattern

**Steps**
1. Choose **Copy Field**. Open **From** and choose **Pattern…** (below the field names).
2. Leave the pattern `%artist% - %album%`, set **To** to **Comment**.
3. Click **Apply**, then Save (⌘S). Show the Comment column (View ▸ Columns ▸ Comment).

**PASS if all are true:**
- A pattern text box and a line explaining %field% appear; "Move (clear source)" is disabled.
- Preview rows: `— → Test Artist - Test Album` for each file (or the uppercase values if you saved A).
- After Save, the Comment column shows that text.

## E. Saved Edit Set Value with a pattern

**Steps**
1. Open Tags ▸ Saved Edits ▸ Manage Saved Edits… (⇧⌘E) and click **Add Saved Edit** (+).
2. **Add Action ▸ Set Value**. Set Field to **Genre**, and Value to `%album% (%artist%)`.
3. Hover over the Value box.
4. Select all 3 files in the main window and click **Run**.

**PASS if all are true:**
- The empty Value box shows "Value, or a pattern like %artist% - %album%".
- Step 3: the tooltip explains %field% and that a file where every %field% is empty is left alone.
- After Run, Genre shows `Test Album (Test Artist)` (or the uppercase values) on all 3 files.

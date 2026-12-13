# #4 / #6 manual check: choose fields and columns, open without subfolders

- **Build:** branch `cst-fields-lib-subfolders`, debug build.
- **Test files:** `ManualTest/LinerFieldsTest` in the project folder (git-ignored):
  - `01 top.mp3` and `02 top.flac` directly inside the folder.
  - `Disc 2/03 inner.m4a` in a subfolder.
  - All are copies of `Fixtures/sample.*`.
- **Time:** about 10 minutes.
- **How to record:** write PASS or FAIL under each check. For a FAIL, add what you saw.
- **Afterwards:** these checks change your real settings (Tag Panel fields, columns, Include subfolders). Check E puts them back.

---

## A. Open a folder without its subfolders (#6)

**Steps**
1. Choose File ▸ Open Folder… (⌘O).
2. Look below the folder browser.
3. Untick **Include subfolders**, choose `ManualTest/LinerFieldsTest`, and click Open.
4. Press ⌘O again.

**PASS if all are true:**
- Step 2: an **Include subfolders** checkbox is there and ticked.
- After step 3, the list shows 2 files: `01 top.mp3` and `02 top.flac`. `03 inner.m4a` is not in the list.
- Step 4: the checkbox is still unticked. Click Cancel.

## B. Drops and Settings follow the same choice (#6)

**Steps**
1. Open Liner ▸ Settings… (⌘,), then look at the **Tagging** section.
2. In Finder, drag the `ManualTest/LinerFieldsTest` folder onto the file list.
3. In Settings, tick the checkbox, then drag the folder onto the list again.

**PASS if all are true:**
- Step 1: "Include subfolders when opening or dropping a folder" is unticked.
- After step 2 the list still shows only the 2 top-level files.
- After step 3 the list shows 3 files, including `03 inner.m4a`.

## C. Hide, show and remove Tag Panel fields (#4)

**Steps**
1. Select a file. In the Tag Panel, right-click the **Comment** row.
2. Choose **Hide Field**.
3. In the **Fields** section, type `narrator` and click **Add**. Then right-click the new **Narrator** row.
4. Open **Show or Hide Fields**.
5. Tick **Comment**.
6. Untick **Narrator**.

**PASS if all are true:**
- Step 1: the menu offers **Hide Field**. After step 2 the Comment row is gone.
- Step 3: the Narrator row's menu says **Remove Field**, not Hide Field.
- Step 4: the menu lists all 10 standard fields plus Narrator. Comment is unticked; the others are ticked.
- After step 5, Comment is back in its usual place, between Composer and Narrator.
- After step 6, the Narrator row is gone.

## D. An added field as a column (#4)

**Steps**
1. Add the field `narrator` again. Type `Nora Reader` into it and press Return.
2. Open the toolbar's **Columns** menu.
3. Tick **Narrator**.
4. In the Tag Panel, remove Narrator (right-click ▸ Remove Field). Then open Columns again.
5. Untick **Narrator** in Columns, then open Columns again.

**PASS if all are true:**
- Step 2: **Narrator** is listed after Comment.
- After step 3, a Narrator column shows `Nora Reader` for the selected files.
- Step 4: the column is still shown, and Columns still lists Narrator, ticked.
- After step 5, the column is gone and Narrator is no longer in the Columns menu.
- View ▸ Columns shows the same list as the toolbar menu.

## E. Settings survive a relaunch, then put them back

**Steps**
1. Hide **Genre** in the Tag Panel. Untick **Include subfolders** in Settings.
2. Quit Liner. When it asks about saving, choose **Don't Save**, then start Liner again.
3. Check Genre and the Settings checkbox.
4. Show Genre again (Show or Hide Fields ▸ Genre), and tick Include subfolders again.

**PASS if all are true:**
- After step 2, Genre is still hidden, and the Settings checkbox is still unticked.

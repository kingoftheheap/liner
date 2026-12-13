# #3 / #9 manual check: disc numbers and typed totals in Number Tracks

- **Build:** branch `num-02-03-disc-total`, debug build (`make run`).
- **Test files:** `ManualTest/LinerDiscTest/CD1` (in the project folder, git-ignored) holding `01 One.mp3`, `02 Two.mp3`, `03 Three.flac`, and `ManualTest/LinerDiscTest/CD2` holding `01 Four.mp3`, `02 Five.m4a`. Copies of `Fixtures/sample.*`: no Track or Disc values yet.
- **Time:** about 10 minutes.
- **How to record:** tick PASS or FAIL for each check. On FAIL, write what you saw.
- Number fields take a typed value when you press Return.

---

## A. The panel shows the new controls

**Steps**
1. Open `ManualTest/LinerDiscTest` in the project folder (⌘O). Leave the list unsorted (don't click a column header).
2. Select all 5 files (⌘A).
3. Choose Tags ▸ Number Tracks… (⇧⌘N).

**PASS if all are true:**
- The list shows the CD1 files first, then the CD2 files.
- Below "Reorder by detected chapters" there is a **Disc** control with Don't change, Same for all, One per folder. "Don't change" is selected.
- Preview rows show `01` to `05`, with no disc column.
- The note at the bottom says "Sets the Track field. Review in the list, then Save."
- No text or control is cut off.

## B. Typed track total

**Steps**
1. Turn on **Write as n/total**.
2. Look at the field to its right.
3. Click the field, type `12`, press Return.
4. Delete the `12`, press Return.

**PASS if all are true:**
- Step 2: the field is empty and shows "Auto (5)" in grey. Rows show `01/5` to `05/5`.
- Step 3: rows show `01/12` to `05/12`.
- Step 4: rows show `01/5` to `05/5` again.

## C. One disc per folder

**Steps**
1. Choose **One per folder**.
2. Turn on **Write disc as n/total**.

**PASS if all are true:**
- A disc column appears to the left of the track numbers.
- Rows, top to bottom: `1/2 01/3`, `1/2 02/3`, `1/2 03/3`, `2/2 01/2`, `2/2 02/2`.
- The track total field shows "Auto (per disc)"; the disc total field shows "Auto (2)".
- The note says "Sets the Track and Disc fields. Review in the list, then Save."

## D. Same disc for all

**Steps**
1. Choose **Same for all**.
2. Click the **Disc** stepper's up arrow once, so it reads "Disc 2".
3. Look at the rows, then type `3` in the disc total field and press Return.

**PASS if all are true:**
- Before typing: the disc total field shows "None"; rows show `2 01/5` to `2 05/5` (tracks run 01–05, not restarting at CD2).
- After typing `3`: rows show `2/3 01/5` to `2/3 05/5`.

## E. Apply, undo, save

**Steps**
1. Delete the `3` from the disc total field and press Return.
2. Choose **One per folder**. Check the rows match check C.
3. Click **Apply**.
4. In the main window, choose View ▸ Columns ▸ Disc so the Disc column shows.
5. Press ⌘Z, then ⇧⌘Z.
6. Press ⌘S, then View ▸ Reload (⌘R).

**PASS if all are true:**
- After step 3, Disc / Track in the list: `1/2` `01/3`, `1/2` `02/3`, `1/2` `03/3`, `2/2` `01/2`, `2/2` `02/2`.
- After ⌘Z, Disc and Track are empty again for all 5 files (one step); after ⇧⌘Z the values are back.
- After Reload, the values from step 3 are still there.

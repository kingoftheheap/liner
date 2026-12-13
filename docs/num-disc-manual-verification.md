# #3 / #9 manual check: disc numbers and typed totals in Number Tracks

- **Build:** branch `num-02-03-disc-total`, run with `make run`.
- **Test files:** a folder `~/LinerDiscTest` holding two subfolders, `CD1` with 3 audio files and `CD2` with 2. Any audio files work; Liner only changes them when you Save.
- **Time:** about 10 minutes.
- **How to record:** tick PASS or FAIL for each check. On FAIL, write what you saw.

---

## A. The panel shows the new controls

**Steps**
1. Open `~/LinerDiscTest` in Liner and select all 5 files.
2. Click **Number** in the toolbar.

**PASS if all are true:**
- Below "Reorder by detected chapters" there is a **Disc** control with three choices: Don't change, Same for all, One per folder. "Don't change" is selected.
- The preview list has no disc column.
- The note at the bottom says "Sets the Track field."
- No text or control is cut off at the panel's smallest size.

## B. Typed track total

**Steps**
1. Turn on **Write as n/total**.
2. Look at the field next to it, then type `12` in it.
3. Delete the `12`.

**PASS if all are true:**
- Before typing, the field is empty and shows "Auto (5)".
- With `12`, every preview row ends in `/12`.
- After deleting, the rows end in `/5` again.

## C. One disc per folder

**Steps**
1. Choose **One per folder**.
2. Turn on **Write disc as n/total**.

**PASS if all are true:**
- A disc column appears. The CD1 files show `1/2`, the CD2 files show `2/2`.
- Track numbers start again at the start value on CD2.
- With Write as n/total on and the track total empty, the track field shows "Auto (per disc)", and CD1 rows end in `/3`, CD2 rows in `/2`.
- The disc total field shows "Auto (2)".
- The note says "Sets the Track and Disc fields."

## D. Same disc for all

**Steps**
1. Choose **Same for all**, then step **Disc** to 2.
2. With Write disc as n/total on, leave the disc total empty, then type `3`.

**PASS if all are true:**
- Every row shows disc `2` while the disc total is empty (the field shows "None").
- With `3`, every row shows `2/3`.
- Track numbers run straight through all 5 files, not restarting at CD2.

## E. Apply and Save

**Steps**
1. Choose **One per folder** again, click **Apply**, then Save (⌘S).
2. Show the Disc and Track columns in the file list if they are hidden.

**PASS if all are true:**
- The Disc and Track columns show the values from the preview.
- Undo (⌘Z) before saving puts back the old Disc and Track values in one step.

# #10 manual check: save and reuse rename patterns (REN-05)

- **Build:** branch `ren-05-saved-patterns`, debug build.
- **Test files:** `ManualTest/LinerRenameTest`, which holds `a.mp3` and `b.flac`. Both are copies of `Fixtures/sample.*`: Title `Liner Sample`, Artist `Test Artist`, Album `Test Album`.
- **Time:** about 10 minutes.
- **How to record:** write PASS or FAIL under each check. For a FAIL, add what you saw.
- **Afterwards:** these checks change your real settings (your last pattern and your saved patterns). Check E removes the saved ones.

---

## A. The Presets menu

**Steps**
1. Open `ManualTest/LinerRenameTest` (⌘O), and choose File ▸ Rename Files….
2. Open **Presets**.

**PASS if all are true:**
- The menu has a **Built-in** section: Track. Title, Audiobook, Artist - Title.
- Below it are **Save Pattern As…** and **Manage Saved Patterns…**. Manage is dimmed while nothing is saved.
- There is no **Saved** section yet.

## B. Save a pattern and pick it again

**Steps**
1. Type the pattern `%album% - %title%`.
2. Choose Presets ▸ **Save Pattern As…**, type `Album first`, and click **Save**.
3. Clear the pattern box, then choose Presets ▸ **Album first**.

**PASS if all are true:**
- Step 2: a small window asks for a name, and says it saves “%album% - %title%” in the Presets menu. **Save** is dimmed while the name is empty.
- After step 2, Presets has a **Saved** section listing **Album first**.
- Step 3: the box shows `%album% - %title%` again, and the preview shows `Test Album - Liner Sample.mp3`.

## C. Saving under a name that's taken

**Steps**
1. Type the pattern `%title%`.
2. Choose Save Pattern As…, type `album FIRST`, and click Save.
3. Click **Replace**.
4. Choose Presets ▸ Album first.

**PASS if all are true:**
- Step 2: Liner asks "Replace the saved pattern “album FIRST”?"
- After step 3, the Saved section still has only one entry. It is now named `album FIRST`.
- Step 4: the box shows `%title%`.

## D. The last pattern is remembered

**Steps**
1. Set the pattern to `%album% - %title%`, then click **Rename 2 Files**.
2. Quit Liner, then start it again.
3. Open `ManualTest/LinerRenameTest` and choose File ▸ Rename Files….

**PASS if all are true:**
- Step 1: the files are renamed to `Test Album - Liner Sample.mp3` and `Test Album - Liner Sample.flac`.
- Step 3: the pattern box starts with `%album% - %title%`, not the default pattern.
- The saved pattern from C is still in Presets.

## E. Rename and delete saved patterns

**Steps**
1. Save one more pattern: type `%track%`, then Save Pattern As… `Numbers`.
2. Choose Presets ▸ **Manage Saved Patterns…**.
3. Click the name `Numbers`, change it to `album first`, and press Return.
4. Change `Numbers` to `Track only` instead, and press Return.
5. Click the trash button on both rows, then click **Done**.

**PASS if all are true:**
- Step 2: a window lists both patterns, each with its pattern text below the name.
- Step 3: the name goes back to `Numbers`, because the name is already taken (names ignore case).
- Step 4: the name stays `Track only`, and Presets shows it under that name.
- After step 5, the list is empty, Presets has no Saved section, and Manage Saved Patterns… is dimmed.

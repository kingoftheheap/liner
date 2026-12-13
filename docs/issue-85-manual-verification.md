# #85 manual check: backup settings (and #5 restore)

- **Build:** PR #86, branch `backup-settings`, installed in `/Applications`.
- **Test files:** `~/LinerBackupTest`, holding `01 First.mp3` and `02 Second.mp3`.
- **Time:** about 10 minutes.
- **How to record:** tick PASS or FAIL for each check. On FAIL, write what you saw.

---

## A. The Backups section appears in Settings

**Steps**
1. Open Liner.
2. Open Settings (⌘,) and scroll to **Backups**.

**PASS if all are true:**
- The "Back up files before changing them" switch is on.
- "Backups to keep per file" shows 5, or the number you set earlier.
- The Folder row shows `~/Library/Application Support/Liner/Backups`, with **Show in Finder** and **Choose…** buttons.
- "Space used" shows a size, for example "12 KB" or "Zero KB", within about 5 seconds.
- No text or button is cut off.

**FAIL if:**
- Any of the items above is missing.
- "Space used" stays on "Counting…".
- Anything overlaps or is cut off.

- [x] PASS  - [ ] FAIL
Notes: Switch on; Folder `~/Library/Application Support/Liner/Backups` with Show in Finder and Choose…; Space used `7.56 GB` at once; nothing cut off. "Backups to keep per file" showed **3** (not 5); presumably set earlier.

---

## B. Show in Finder opens the backup folder

**Steps**
1. Click **Show in Finder**.

**PASS if:** a Finder window opens on the `Backups` folder.

**FAIL if:** nothing opens, an error appears, or a different folder opens.

- [x] PASS  - [ ] FAIL
Notes: Finder opened `Macintosh HD › Users › x › Library › Application Support › Liner › Backups`.

---

## C. A chosen folder receives the backups

**Steps**
1. In Settings, click **Choose…**.
2. Click New Folder, name it `LinerBackupTest-backups` in your home folder, and click **Choose**.
3. In Liner, open the folder `~/LinerBackupTest`.
4. Select `01 First`, set its Title to `One`, and save (⌘S).
5. Close Settings and reopen it (⌘,).
6. Click **Show in Finder**.

**PASS if all are true:**
- The Folder row shows `~/LinerBackupTest-backups`.
- A **Use Default** button now appears.
- "Space used" is more than zero.
- Finder shows a file named `01 First.mp3.<date>-<time>.bak`, inside folders that mirror the path to `LinerBackupTest`.

**FAIL if:**
- The Folder row didn't change.
- There is no **Use Default** button.
- No `.bak` file is in the chosen folder.
- The save showed an error.

- [x] PASS  - [ ] FAIL
Notes: Folder row `~/LinerBackupTest-backups`; **Use Default** appeared; Space used `2 KB` after reopening Settings; Finder had `01 First.mp3.20261211-162142.bak` under `LinerBackupTest-backups/Users/x/LinerBackupTest/`. Save showed `Saved 1 file.`, no error.

---

## D. Restore shows a preview, then restores

**Steps**
1. Select `01 First`, set its Title to `Two`, and save (⌘S).
2. Choose **File ▸ Restore from Backup…**.
3. Select the top (newest) backup and click **Review Changes…**.
4. Read the preview, then click **Restore**.

**PASS if all are true:**
- After step 2, the list shows 2 backups, newest first, each with a date and size.
- The preview shows a row: Title, Now `Two`, After Restore `One`.
- After Restore, the file list shows `01 First` with Title `One`, and a "Restored" message appears.

**FAIL if:**
- The list is empty or has the wrong number of backups.
- The preview shows no Title row, or the wrong values.
- The title doesn't change back.
- An error appears.

- [x] PASS  - [ ] FAIL
Notes: Restore sheet listed 2 backups, newest first (Dec 11, 2026 at 16:22:25 and 16:21:42, 2 KB each). Preview: Title, Now `Two`, After Restore `One`. After Restore the list showed `One` and the message `Restored "01 First.mp3".` Side note: Space used in the still-open Settings window stayed at `2 KB` after these extra backups (not recounted until reopened).

---

## E. With backups off, saving makes no backup

**Steps**
1. In Settings, turn **Back up files before changing them** off.
2. Look at the Backups section.
3. In Liner, select `02 Second`, set its Title to `Off`, and save (⌘S).
4. With `02 Second` selected, choose **File ▸ Restore from Backup…**.

**PASS if all are true:**
- After step 1, "Backups to keep per file" is dimmed, and the footer warns that a saved change or rename can't be undone from Liner.
- The save in step 3 works: the Title shows `Off` and no error appears.
- The restore sheet says the file has no backups yet.

**FAIL if:**
- There is no warning, or the picker isn't dimmed.
- The save fails.
- The restore sheet lists a backup made in step 3.

- [x] PASS  - [ ] FAIL
Notes: Picker dimmed; footer: "Backups are off: a saved change or rename can't be undone from Liner." Save of `Off` worked (`Saved 1 file.`). Restore sheet: "This file has no backups yet. Liner makes one each time it saves or renames the file." The second sentence isn't true while backups are off; consider rewording.

---

## F. Settings go back to the defaults

**Steps**
1. Close the restore sheet (Cancel).
2. In Settings, turn backups back on.
3. Click **Use Default**.

**PASS if all are true:**
- The switch is on.
- The Folder row shows `~/Library/Application Support/Liner/Backups`.
- The **Use Default** button is gone.

**FAIL if:** the folder doesn't change back, or **Use Default** is still shown.

- [x] PASS  - [ ] FAIL
Notes: Switch on, Folder back to `~/Library/Application Support/Liner/Backups`, **Use Default** gone (Space used back to `7.56 GB`).

---

## Cleanup (optional)

Delete `~/LinerBackupTest` and `~/LinerBackupTest-backups`.

## Summary

| Check | Result |
|---|---|
| A. Section appears | PASS |
| B. Show in Finder | PASS |
| C. Chosen folder | PASS |
| D. Restore preview | PASS |
| E. Backups off | PASS |
| F. Back to defaults | PASS |

Run by Claude with computer use on 2026-12-11 against `/Applications/Liner.app` (9.5 MB, newly installed). Cleanup not done: `~/LinerBackupTest` and `~/LinerBackupTest-backups` are still in place. Test file state: `01 First` Title `One`, `02 Second` Title `Off`.

## Follow-ups from this run (fixed in PR #86, not rechecked on screen)

- D side note: "Space used" now recounts whenever a window becomes active, so returning to Settings after saving shows the new size.
- E note: with backups off, the restore sheet now says "This file has no backups. Backups are off in Settings ▸ Backups." instead of saying Liner makes one on each save.
- A note: "Backups to keep per file" showed 3 because it was set earlier in a previous test; not a defect.

## Run 2 (after the follow-ups): new checks

### G. Delete backups older than…

**Steps**
1. Open Settings (⌘,) ▸ Backups. Note "Space used".
2. Set "Delete backups older than" to **1 week** and click **Delete…**.
3. If a dialog appears, read it and click **Cancel**.
4. Set it to **any age (all backups)**, choose a test backup folder first (Choose… ▸ `~/LinerBackupTest-backups`), and click **Delete…**, then **Delete**.
5. Click **Use Default**.

**PASS if all are true:**
- Step 2 shows either "No backups are older than 1 week." or a dialog "Delete N backups (size)?" that says only backup copies are deleted.
- Cancel deletes nothing: "Space used" is unchanged.
- Step 4 says "Deleted N backups.", "Space used" for `~/LinerBackupTest-backups` drops to Zero KB, and `~/LinerBackupTest` still holds both .mp3 files.

**FAIL if:** anything is deleted after Cancel, files outside the backup folder change, or the count or size is missing.

- [ ] PASS  - [x] FAIL
Notes: Minor FAIL: everything worked except "Space used" didn't reach Zero KB. Step 2 (default folder, 2.55 GB): "No backups are older than 1 week." No dialog, so nothing to Cancel; Space used unchanged. Step 4 (folder `~/LinerBackupTest-backups`, 15 KB, any age): dialog "Delete 3 backups (7 KB)?" with "This can't be undone. Only Liner's backup copies are deleted; your audio files aren't changed." Cancel first: Space used stayed 15 KB. Then Delete: "Deleted 3 backups.", but **Space used showed 8 KB, not Zero KB**. Finder: the `.bak` files were gone, but the empty mirror folders `Users/x` were left behind, which likely account for the 8 KB (and for 15 KB vs 7 KB before). `~/LinerBackupTest` still had `01 First.mp3` and `02 Second.mp3`, with unchanged modified times. Use Default put the folder back (2.55 GB). Also noticed: the "Deleted 3 backups." line stays visible after switching folders, and the age pop-up stays on "any age (all backups)" after Use Default (I set it back to 3 months).

### H. Space used updates, and the off-message (follow-ups)

**Steps**
1. Leave Settings open. In the library window, change a Title in `~/LinerBackupTest` and save.
2. Click back into Settings.
3. Turn backups off, select a file with no backups, and choose File ▸ Restore from Backup…. Then turn backups back on.

**PASS if:** after step 2, "Space used" has changed without reopening Settings; in step 3 the sheet says "This file has no backups. Backups are off in Settings ▸ Backups."

**FAIL if:** "Space used" stays the same until Settings is reopened, or the old "Liner makes one each time it saves" text appears while backups are off.

- [x] PASS  - [ ] FAIL
Notes: Done with backups pointed at `~/LinerBackupTest-backups` so a 2 KB change would show (2.55 GB wouldn't visibly move). Settings left open at 8 KB; set `01 First` Title `Three`, ⌘S → "Saved 1 file."; brought Settings forward via Window ▸ Liner Settings → Space used **11 KB** without reopening. Backups off, `02 Second`, File ▸ Restore from Backup… → "This file has no backups. Backups are off in Settings ▸ Backups." Then backups on and Use Default (folder back to default, 2.55 GB).

### Run 2 summary

| Check | Result |
|---|---|
| G. Delete backups older than… | FAIL (minor: Space used 8 KB, not Zero KB; empty mirror folders left) |
| H. Space used updates, off-message | PASS |

Run 2 by Claude with computer use on 2026-12-11 at about 17:00 against `/Applications/Liner.app` (build with the "Delete backups older than" row). End state: backups on, default folder, 3 kept per file, age pop-up 3 months. Test files: `01 First` Title `Three`, `02 Second` Title `Off`. `~/LinerBackupTest-backups` now holds one new `01 First` backup plus the empty mirror folders.

### Run 2 follow-ups (fixed in PR #86)

- G FAIL cause, confirmed on disk: Finder had left an 8,196-byte `.DS_Store` in `LinerBackupTest-backups/Users/x`. "Space used" counted it, and the empty-folder cleanup treated the folder as not empty. Now "Space used" counts only Liner backups, and a folder holding only `.DS_Store` counts as empty and is removed.
- The "Deleted N backups." line now clears when the folder changes.
- The age pop-up goes back to 3 months after a delete, so a later Delete… doesn't start from "any age".
- Recheck: repeat G step 4 with `~/LinerBackupTest-backups`. Expect Zero KB, and no `Users` folder left in it.

Recheck result: **PASS** (2026-12-11 about 17:18, build from 17:13 in `/Applications`, run by Claude with computer use). Chose `~/LinerBackupTest-backups` (Space used `2 KB`; the old build had shown 11 KB for the same folder, so the `.DS_Store` is no longer counted). Set "any age (all backups)", Delete… → "Delete 1 backup (2 KB)?" → Delete → "Deleted 1 backup.", Space used **Zero KB**. Show in Finder: `LinerBackupTest-backups` is empty, with **no `Users` folder** left. The age pop-up went back to 3 months by itself after the delete. Then Use Default: folder `~/Library/Application Support/Liner/Backups`, 2.55 GB, and the "Deleted 1 backup." line cleared.

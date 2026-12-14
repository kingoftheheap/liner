# P1 data-safety fixes (#31, #32, #33, #37): manual check

Build: `make run` on branch `p1-data-safety`. Test files are in `ManualTest/p1-data-safety/` (git-ignored).

#31 (an edit typed during a save) and #32 (the clock going back) can't be timed by hand; package tests cover them (`editsMadeDuringASaveStayUnsaved`, `newestBackupSurvivesTheClockGoingBack`).

## A. A field name FLAC can't store fails the save (#33)
1. File ▸ Open Folder… → `ManualTest/p1-data-safety`. Select `field-check.flac`.
2. In the Tag Panel, add a custom field named `MY=KEY` with the value `x`. Also change Title to `Check A`.
3. Press ⌘S.
4. **Expect:** a "Couldn't save" message naming `field-check.flac`, saying this file type can't store the field `MY=KEY` and nothing was saved. The file stays marked unsaved.
5. Remove the `MY=KEY` field (right-click it ▸ Remove Field), then press ⌘S.
6. **Expect:** it saves. File ▸ Reload (or reopen the folder) shows Title `Check A`.

Result: PASS (2026-12-13): the "Couldn't Save" message appeared for `MY=KEY`. Note: adding "My=Key" makes the field `MY=KEY` (names are capitalized), and adding the same name again is ignored without a message.

## B. A file with a 240-character name saves, with a backup (#37)
1. In the same folder, select the file whose name is a long row of `L`s.
2. Change Title to `Check B` and press ⌘S.
3. **Expect:** it saves with no error, and the row is no longer marked unsaved.
4. File ▸ Restore from Backup… with that file selected.
5. **Expect:** one backup is listed, with today's date and time in your local time. Cancel.

Result: PASS (2026-12-13). The file's title before the edit was "Liner Sample", the fixtures' default.

## C. Backup times show correctly (#32)
1. With the long-named file still selected, open File ▸ Restore from Backup… again.
2. **Expect:** the listed time matches when you saved in B (local time, not 5 hours off).
3. Cancel.

Result: PASS (2026-12-13), checked in B step 6.

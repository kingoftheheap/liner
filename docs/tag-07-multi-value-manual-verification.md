# Multi-value fields with `\\` (TAG-07, #34): manual check

Build: `make run` on branch `tag-07-multi-value`. Test files: `ManualTest/multi-value/` (`a.flac`, `b.flac`, `c.flac`, git-ignored).

## A. Typing `\\` saves separate values
1. File ▸ Open Folder… → `ManualTest/multi-value`.
2. Click `a.flac`, then ⌘-click `c.flac`, so both are selected.
3. In the Tag Panel, click the **Artist** box, select its text (⌘A), type `Alice\\Bob` (two backslashes), and press Return.
4. Click `b.flac` alone. Set Artist the same way to `Alice\\Carol`, and press Return.
5. Press ⌘S.
6. **Expect:** it saves with no error. The Artist column shows `Alice\\Bob`, `Alice\\Carol` and `Alice\\Bob`.

Result: PASS (2026-12-13, computer use; see `tag-07-multi-value-computer-use.md`). On disk: two separate ARTIST entries per file, confirmed by Claude with `strings`.

## B. Lists that differ show as "Multiple values"
1. Select all three files (⌘A in the file list).
2. **Expect:** the Tag Panel's Artist box shows "Multiple values", not "Alice". (Before this change it showed "Alice".)
3. Select only `a.flac` and `c.flac`.
4. **Expect:** Artist shows `Alice\\Bob`.

Result: PASS (2026-12-13, computer use). Also checked: an unchanged recommit leaves no unsaved mark.

## C. Help explains it
1. Open Help ▸ Liner Help.
2. **Expect:** under "Edit tags", the text says values are separated by `\\` (two backslashes), both shown.

Result: PASS (2026-12-13, computer use). Both backslashes shown in a code font.


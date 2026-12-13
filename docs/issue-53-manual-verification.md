# Issue #53: Track value in the file list after an edit, manual check

Goal: find out whether the file list shows a new Track value as soon as Return is pressed, or keeps the old value until the row is selected again.

The original report (check 3A.5 in `docs/m8-followups-results.md`, 2026-12-08) typed the value in the **Tag Panel's Track field**, after turning on two columns. That is check A below. The issue text says "Track cell"; the automated test added in PR #79 covers the file-list cell (check C) and passes, so check A is the one most likely to fail.

Run every check with Claude computer use or by hand. Look at the list **right after** pressing Return, before clicking anything else, and again after about 2 seconds.

## Setup

1. Quit Liner if it is open.
2. Open `/Applications/Liner.app` (the build from main after PR #79).
3. File ▸ Open Folder…, choose `~/LinerMenuTest`, click **Open**. Expected: 3 files (`alpha.m4a`, `beta.mp3`, `gamma.flac`).
4. If the Tag Panel is hidden, click the toolbar **Tag Panel** button.
5. Write down the Track value each file shows in the list. Call the second file's value **old**.

## A. Tag Panel Track field, after adding columns (the original report)

1. Click the toolbar **Columns** menu and turn on **Year**. Open it again and turn on **Disc**.
2. Click the first file in the list. Click the Tag Panel's **Track** field, select all its text (⌘A), type `3`, press Return.
3. Click the second file. Click the Tag Panel's **Track** field, select all (⌘A), type `12`, press Return.
4. Without clicking anything, look at the second file's **Track** cell in the list.
   - Expected: `12`.
   - Bug: it shows **old** or `1`.
5. Wait 2 seconds and look again. Then click the third file and back on the second file, and note what the cell shows.

## B. Tag Panel Track field, no column change

1. Click the third file. In the Tag Panel's **Track** field, select all, type `12`, press Return.
2. Look at the third file's Track cell at once, then after 2 seconds.
   - Expected: `12` both times.

## C. File-list cell, edited in place

1. Click the first file's row, then click its **Track** cell once more to edit it. If editing doesn't start, double-click the cell.
2. Select all, type `12`, press Return.
3. Look at the cell at once, then after 2 seconds.
   - Expected: `12` both times.

## D. Tag Panel Track field, Tab instead of Return

1. Click the second file. In the Tag Panel's **Track** field, select all, type `7`, then press Tab (not Return).
2. Look at the second file's Track cell at once, then after 2 seconds.
   - Expected: `7` both times.

## Clean up

1. Quit Liner (⌘Q) and click **Don't Save**, so the test files keep their values.

## Results

For any FAIL, record what the cell showed, whether it changed after 2 seconds, and take a screenshot of the list and the Tag Panel.

| Check | Result (PASS / FAIL) | What the cell showed at once / after 2 s / after reselecting |
|---|---|---|
| A | PASS | `12` / `12` / `12` (first file `3`). Year and Disc were already on from earlier runs, so both were turned off and back on via the toolbar Columns menu first; the list then scrolled to show Disc. |
| B | PASS | `12` / `12` |
| C | BLOCKED | Couldn't start in-place editing of a **Track** cell: single click, a second click on the selected row (waiting 1.5 s), and double-click (selected and unselected rows) all did nothing. Title and Artist cells in the same rows do open an editor on a second click, so in-list editing works, but not for Track. PR #79's test covers the Track cell, so the UI may not allow what the test does. |
| D | PASS | `7` / `7` (Tab moved focus to the Track row's clear button) |

Run by Claude with computer use on 2026-12-11 against `/Applications/Liner.app` (Finder shows Dec 8, 12:28, but the toolbar's new "Rename Files" label shows it's a newer build). Setup: 3 files listed, Tag Panel visible, every Track cell empty (**old** = empty). Cleanup: Liner ▸ Quit Liner → Don't Save; nothing was written.

The original bug (old value or `1` until reselected) did not reproduce in A, B or D.

### Notes from the 2026-12-11 run

- **Issue #53 did not reproduce.** In A, B and D the list showed the new Track value as soon as Return (or Tab) was pressed, and it never reverted to the old value or showed `1`.
- **Follow-up for C:** the Track cell can't be opened for editing in the file list (single click, second click on a selected row, double-click; selected and unselected rows). Title and Artist cells in the same rows can be. PR #79's automated test covers the Track cell, so it may be doing something the app doesn't let a user do. Decide whether Track is meant to be editable in the list, then rerun C. Filed as #80: AppKit itself allows a click anywhere in an empty cell to start editing (checked in the test host), so the cause is unknown.
- **Setup:** Year and Disc were already on from earlier runs, so for A both were turned off and back on first. All three Track values started out empty, so "old" was empty.
- **Build:** Finder still dates `/Applications/Liner.app` Dec 8, 12:28, but the toolbar now says "Rename Files", so it's newer than this morning's build. Assumed to include PR #79.
- **Cleanup:** quit with Don't Save, so nothing was written to the test files.

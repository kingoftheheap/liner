# Split by chapters (#61): computer-use runbook

A test script for an agent driving the Mac with computer use, or for the user. Run each part in order. Record each result in the table at the end.

**Needs a real audiobook**, because the chapter list comes from the live Audible source. Keep the book's name out of this file and the results.

## What is being tested

When an audiobook's files end partway through chapters, Get Tags offers **Split by chapters…**. It makes one new file per chapter in a new folder. Automated tests cover the cutting, tags, refusals and cleanup; this covers the screen and the sound.

## Rules for the agent

- **Use menus, not shortcuts,** to open things.
- **A failure that looks like an input problem is "BLOCKED (input)", not FAIL.** Record what you saw, then continue.

## Setup, done beforehand (shell, from the repository root)

```sh
git switch split-by-chapters
ls ManualTest/split/book      # copies of the audiobook's files, not the only copy
(cd ManualTest/split/book && shasum *) > ManualTest/split/before.txt
pkill -x Liner; make run
```

## A. The warning and the button

A1. Click **File ▸ Open Folder…** and open `ManualTest/split/book`. Click **Get Tags**, choose **Audible**, search, and pick the book.
**Expect:** the warning "These files don't line up with the book's chapters…" is red with a triangle. A **Split by chapters…** button is under it.

## B. The preview

B1. Click **Split by chapters…**.
**Expect:**
- A progress bar, then a list with the columns New file, Moved, Starts and Length.
- The original files are named above it, in the right order.
- One row per chapter, numbered from 01. The first starts at 0:00.
- Below: "N files → M files in “Book – Chapters”", a **Change…** button, and "Originals are not changed."

B2. Click **Back**, then **Split by chapters…** again.
**Expect:** the match preview returns, then the same list.

## C. Cancel

C1. Click **Split**, then **Cancel** while the progress bar is moving. (If it finishes first, record "too fast" and delete the new folder.)
**Expect:** the sheet closes, and the file list still shows the original files. `ls -A ManualTest/split` shows no `.liner-split-…` folder and no "– Chapters" folder.

## D. The split

D1. Open Get Tags again and split, letting it finish.
**Expect:** the sheet closes. The list shows the new files, all selected. The status bar says "Made M files in “…”". Titles, tracks, album and cover are filled in, and nothing is unsaved.

D2. Shell: `(cd ManualTest/split/book && shasum *) | diff - ManualTest/split/before.txt`
**Expect:** no output: the originals are unchanged.

D3 (by ear). Play the first 10 seconds and the last 5 seconds of every new file.
**Expect:** each starts with its own chapter, no word is cut, and no click is heard at a join. Note which rows said "No clear pause" or "No pause found", and whether those were right.

## E. A refusal

E1. Open a folder holding all but one of the book's files. Get Tags, pick the book, **Split by chapters…**.
**Expect:** "These files are … shorter than the chapter list…" and the **Split** button is off.

## Results

| Check | Result | Notes |
|-------|--------|-------|
| A1 | Not run | |
| B1 | Not run | |
| B2 | Not run | |
| C1 | Not run | |
| D1 | Not run | |
| D2 | Not run | |
| D3 | Not run | |
| E1 | Not run | |

Earlier: on 2026-12-18 the user ran the test version on one real audiobook and reported that the red warning looked right and the split worked. The checks above were not recorded one by one.

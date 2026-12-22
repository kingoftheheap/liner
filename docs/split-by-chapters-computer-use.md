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

E2. Copy `book` to a folder named after the book, rename its files to random letters ending in different numbers that don't count up by one (`kxq7`, `abm2`, …), and make sure they have no Track tags. (Names like that never get a suggested order; plain random letters are check E3.) Open it, Get Tags, pick the book, **Split by chapters…**.
**Expect:** a red warning says the file names and Track tags don't give an order. **Split** is off until **This order is right** is ticked.

E3. Copy a long-part book (parts that cut across chapters) to `ManualTest/`, rename the parts to random letters, and clear their Track tags. Open it, Get Tags, pick the book, **Split by chapters…**.
**Expect:** "Working out the order…" first, then the right order, an orange note (instead of the red one) saying to listen after splitting, and a line giving how evenly the cuts move in this order and the next best. No **This order is right** box; **Split** is on. Each new file starts at its chapter.

## Results

| Check | Result | Notes |
|-------|--------|-------|
| A1 | PASS | Opened `ManualTest/split/book` (6 part files; **Include subfolders unticked**). Get Tags: the source was already Audible, the search was prefilled, and there was one result, which I picked. The warning "These files don't line up with the book's chapters — only book details and track order will be written." is red with a triangle, and **Split by chapters…** is directly under it. |
| B1 | PASS (progress bar not seen) | The list appeared within 0.5 s, so I didn't catch a progress bar. "Joining, in this order:" names the 6 originals in order, 01→06. Columns: New file, Moved, Starts, Length. 7 rows, `01 Chapter 1.mp3`…`07 Chapter 7.mp3`; 01 starts at 0:00. Moved −1.3 to −1.6 s at each join. Below: "6 files → 7 files in “… – Chapters”", **Change…**, and "Originals are not changed. Listen to the start of a few new files before deleting them." |
| B2 | PASS | Back returned to the match preview (red warning, button). Split by chapters… showed the identical list. |
| C1 | Too fast | The progress bar ("Writing the new files…") was visible at 0.4 s, but the split finished (about 2 s for 207 MB) before my Cancel click landed; the status read "Made 7 files…". No `.liner-split-…` folder was left. I deleted the "– Chapters" folder, as the runbook says, before D1. |
| D1 | PASS | Split again and let it finish. The sheet closed, the list showed the 7 new files **all selected**, and the status bar read "Made 7 files in “<Book> – Chapters”". Titles Chapter 1–7, tracks 1–7, album, artist and cover were filled in; Save was dimmed, with no • marks. ffprobe on disk: every file has title, track, album, artist and an embedded cover (mjpeg), and the durations match the preview (3191.95 s = 53:11, …, 2765.79 s = 46:05). |
| D2 | PASS | `(cd book && sha1sum *) | diff - before.txt` printed nothing. `sha1sum` was used, which has the same output as `shasum`. |
| D3 | Partly done, PASS so far | By ear, by the user on 2026-12-20: file 01 opens with the publisher's introduction and the title, as the book does, and file 02 opens at Chapter 2. The other files were not reported. Measured for all files: the peak level of the first and last 0.25 s of every new file is −58 dB or quieter (file 01's start −90 dB, file 07's end −84 dB), so every cut falls in near-silence rather than speech. No row showed "No clear pause" or "No pause found". |
| E1 | PASS | Opened `ManualTest/split/short` (files 01–05 only), Get Tags, picked the book, Split by chapters…. The message read "These files are 1:12:43 shorter than the chapter list. They may be a different edition, or a file may be missing." (orange, with a triangle), and **Split** was dimmed. I clicked Cancel. |
| E2 | PASS | By the user on 2026-12-22, on the 1.1 build of `main` (`cee17f6`), with a copy of a 6-part book in `ManualTest/` renamed `kxq7`, `abm2`, `wzt15`, `plc4`, `hjr21`, `dvn11` and no Track tags: the red warning said the file names and Track tags don't give an order, and **Split** stayed off until "This order is right" was ticked. The split was not run. |
| E3 | PASS | By the user on 2026-12-20, on a test build of PR #70 with a scrambled copy of a 6-part book (no Track tags, random names) in `ManualTest/`: "It was a success". An earlier try of the same build showed that a tick box before splitting asks for a guess, since Liner can't play audio; it was removed for suggested orders. |

Run by Claude with computer use on 2026-12-18, about 19:37–19:40, against the running debug Liner. Setup done by Claude: copied the 6 top-level part files (not the `chapters/` subfolder) from the user's audiobook folder into `ManualTest/split/book`, copied 01–05 into `ManualTest/split/short` for E1, and wrote `before.txt`. The copies' SHA-1 sums match the originals. Left in place for review: `book/`, `short/`, `before.txt`, and the "– Chapters" folder from D1.

**Notes for the developer:**
- **Chapter count.** Audible gave 7 chapters (`Chapter 1`–`Chapter 7`, the first 53:11 long). The user's own chapter folder has 8 files, starting with `01. Introduction`. Audible's list has no separate entry for the introduction, so it stays at the start of `01 Chapter 1.mp3` (heard by the user on 2026-12-20).
- **The folder name** replaces `:` in the book title with `_`. That's fine for the file system; just noting it.

Earlier: on 2026-12-18 the user ran the test version on one real audiobook and reported that the red warning looked right and the split worked. The checks above were not recorded one by one.

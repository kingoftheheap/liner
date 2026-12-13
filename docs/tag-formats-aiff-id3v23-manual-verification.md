# #18 / #16 manual check: AIFF text chunks, ID3v2.3 lists

- **Build:** branch `tag-formats-aiff-id3v23`, debug build.
- **Test files:** `ManualTest/LinerFormatsTest` in the project folder (git-ignored):
  - `01 ffmpeg title.aiff`: made by ffmpeg. Its title `Liner Sample` is only in an AIFF NAME chunk.
  - `02 text chunks.aiff`: NAME `Chunk Title`, AUTH `Chunk Author`, ANNO `A note from the chunk` and `(c) ` `2026 Someone` chunks, with no ID3 tag.
  - `03 two artists v23.mp3`: an ID3v2.3 tag with Title `Two Artists`, Album `Test Album`, and an Artist frame that holds two values, `Artist One` and `Artist Two`, separated by a null.
- **Time:** about 10 minutes.
- **How to record:** write PASS or FAIL under each check. For a FAIL, add what you saw.
- **Before you start:** in Settings, "ID3v2 version when saving" must be **Keep each file's version** (the default).

---

## A. AIFF text chunks are read (#18)

**Steps**
1. Open `ManualTest/LinerFormatsTest` (⌘O).
2. Look at the two AIFF rows in the list. Show the Comment column if it's hidden (Columns ▸ Comment).
3. Select `02 text chunks.aiff`, and add the field `copyright` in the Tag Panel's Fields section.

**PASS if all are true:**
- `01 ffmpeg title.aiff` shows Title `Liner Sample`. Before this change it showed no Title.
- `02 text chunks.aiff` shows Title `Chunk Title`, Artist `Chunk Author` and Comment `A note from the chunk`.
- Step 3: the Copyright row shows `2026 Someone`.

## B. Saving an AIFF moves the values into ID3 (#18)

**Steps**
1. Select `02 text chunks.aiff`. Set Album to `Saved Album`, then Save (⌘S).
2. Reload (⌘R, or View ▸ Reload). Confirm if Liner asks.
3. In Terminal, from the project folder, run:
   `ffprobe -v error -show_entries format_tags -of default=nw=1 "ManualTest/LinerFormatsTest/02 text chunks.aiff"`

**PASS if all are true:**
- After the reload, the file still shows Title `Chunk Title`, Artist `Chunk Author`, Comment `A note from the chunk`, Copyright `2026 Someone`, and Album `Saved Album`.
- Step 3: ffprobe prints `TAG:artist=Chunk Author`, not `TAG:author=Chunk Author` as before the save: it now reads the ID3 tag, because the AUTH chunk is gone. It also prints `TAG:album=Saved Album`, `TAG:title=Chunk Title`, `TAG:comment=A note from the chunk` and `TAG:copyright=2026 Someone`.
- Optional, before step 1: the same command prints `TAG:author=Chunk Author` and no `TAG:album` line.

## C. Clearing a value that came from a chunk (#18)

**Steps**
1. Select `01 ffmpeg title.aiff`. Clear its Title (the ⊗ button in the Tag Panel), then Save.
2. Reload (⌘R).

**PASS if:** the Title stays empty after the reload. It doesn't come back as `Liner Sample`.

## D. Two artists in an ID3v2.3 file (#16)

**Steps**
1. Select `03 two artists v23.mp3`, and look at the Artist column.
2. In Terminal, run:
   `ffprobe -v error -show_entries format_tags=artist -of default=nw=1 "ManualTest/LinerFormatsTest/03 two artists v23.mp3"`
3. In Liner, change this file's Title to `Joined`, then Save, then Reload (⌘R).
4. Run the ffprobe command from step 2 again.

**PASS if all are true:**
- Step 1: Artist shows `Artist One; Artist Two` (Liner's display of two values).
- Step 2: ffprobe prints `TAG:artist=Artist One`. This is the bug: a strict v2.3 reader sees only the first value.
- After step 3: Artist shows `Artist One/Artist Two`, as one value.
- Step 4: ffprobe prints `TAG:artist=Artist One/Artist Two`.

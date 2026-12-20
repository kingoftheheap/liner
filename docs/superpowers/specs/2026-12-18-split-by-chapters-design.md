# Split by chapters — design (#61)

## Intent

An audiobook often comes as a few long files whose ends fall in the middle of chapters. Example: 6 files, 8 listed parts (a 23-second opening title and 7 chapters). Get Tags can then write only book details. The user wants one file per listed part, each holding just that part, cut from the chapter list the audiobook source already supplies.

Scope approved by the user on 2026-12-18: copy-only cutting. No re-encoding and no format conversion.

## Goals

- One new file per listed part, in a new folder, named, tagged and with a cover.
- No audio lost or repeated between the first and last cut.
- Cuts fall in a pause, not in the middle of a word.
- Refuse, with the reason, when the files and the chapter list don't describe the same recording.

## Non-goals

- Re-encoding, or joining files of different formats.
- Splitting without a chapter list, or editing cut points by hand.
- Writing chapter markers into files.
- Playing audio in the preview (§18).

## What would make this a failure

- Any change to an original file.
- A partly finished folder that looks finished.
- Files cut in the wrong places with no warning.

## Approaches

1. **AudioToolbox packet copy (chosen by the user).** `AudioFileReadPacketData` reads compressed packets. They are written unchanged: appended to a plain stream for MP3, or through `AudioFileWritePackets` for M4A/M4B. It ships with macOS.
2. Bundle `ffmpeg`. A larger app, and another library to build, license and update.
3. Use the user's own `ffmpeg`. Works only for people who have installed it.

Ruled out by test: `AVAssetExportSession` passthrough can't write MP3, and failed (-11838) on an M4B chapter spanning two files.

Measured for approach 1 on generated audio (two parts, mono, 44.1 kHz, 64 kbit/s, one cut spanning both): M4B was under 1 ms off; MP3 was 16 ms off, and 46 ms after the join, because each MP3 part carries encoder padding. The first few tens of milliseconds after a cut can decode poorly. Stereo, other sample rates and real audiobooks are not tested yet.

## Decided by the user

- Approach 1.
- Every listed part gets its own file, including a short opening title.
- Refuse when total lengths don't match, giving the difference.
- MP3 and M4A/M4B only; all files in one format.
- New files get tags, chapter titles and cover as part of the split.

## Design

### When it is offered

The Get Tags preview shows **Split by chapters…** for an audiobook release when every chapter has a length and the plan isn't already one fitting file per chapter. That covers `bookLevelOnly(.chaptersDoNotFit)`, `byChapterGroups`, a single whole-book file, and a `byDuration` plan with merged or unfitting files.

The files are the ones Get Tags is working on (`actionTargets`), in `plan.orderedFiles` order.

**File order.** That order comes from Track tags, else filename numbers, else the path. A wrong order still has the right total length, so the total check can't catch it. The split step therefore lists the original files in the order they will be joined. Refuse if the order from the Track tags and the order from the filename numbers (when every file has both) disagree: "Track tags and file names give different orders. Correct the Track tags first."

If a split isn't possible, the split step says why and its Split button is off. Reasons:
- unsaved edits (the same rule as Rename);
- a format other than MP3 or AAC-LC in M4A/M4B;
- files that differ in format, sample rate or channels;
- total length mismatch;
- too little free disk space.

### Finding the cut points

1. **Start times.** Add up the chapter lengths. The source may also report a publisher opening and closing (`DurationTrim`), which the files may or may not contain. Try all four combinations (with or without each) and keep the one whose total is closest to the files' total. Use exact lengths from the packet counts, not `durationMs`.
2. **Total check.** Refuse if the remaining difference is over 5 seconds: "These files are 4:12 longer than the chapter list. They may be a different edition."
3. **Move each cut to a pause.** A difference of even one second would cut a word. For each cut, decode only a short window around the expected time (3 seconds each side, plus the remaining difference) and cut in the middle of the longest pause. The window never reaches past the middle of a neighbouring part, so cuts stay in order.
4. **No clear pause.** Ordinary narration has short pauses everywhere, so finding one proves little. A pause counts as clear only if it is noticeably longer than the other pauses in its window. If none is clear, cut at the longest pause, or at the listed time if there is none, and mark the row: "No clear pause here. Check the start of this file." If more than half the cuts are marked, show a warning above the list that this may be a different edition.

**Test this on a real audiobook first.** It is the least certain part of the design. Before building the interface, measure the pauses at true chapter starts and at deliberately shifted times. If the two can't be told apart, stop and bring the result back to the user.

*Result (2026-12-18):* the user asked for a test version instead, ran it on one real audiobook, and reported that the split worked. The shifted-time measurement was not done, so how well the "No clear pause" mark separates right from wrong cuts is not known.

A matching total doesn't prove that every cut is right. The preview says: "Listen to the start of a few new files before deleting the originals."

### Preview

A new step in the Get Tags sheet, after the match preview:

```
Split by chapters
  Joining, in this order: Part 1.mp3, Part 2.mp3, … Part 6.mp3

  New file             Starts     Length
  01 Opening title     0:00       0:23
  02 Chapter 1         0:23       52:50
  03 Chapter 2         53:13      1:02:26   ⚠ No clear pause here
  …
  6 files → 8 files in “Book Title – Chapters”   [Change…]
  Originals are not changed.
                          [Back]  [Cancel]  [Split]
```

Finding the pauses shows progress. Splitting shows progress and can be cancelled.

### Writing the files

1. Check that no source file has changed (size and modification date) since the preview.
2. Write everything into a hidden staging folder next to the destination.
3. Copy each part's packets, crossing source files where needed. Skip the encoder start and end packets that M4B files declare.
4. Give each MP3 a Xing/Info header with its frame and byte counts. Without one, a 45.0 s variable-bitrate cut was reported as 45.4 s.
5. Write tags and cover (below).
6. Check the result: every source audio packet, except the M4B start and end packets skipped in step 3, was copied exactly once, and each new file reopens holding exactly the packets planned for it.
7. Rename the staging folder to the final name.

On a failure or a cancel, delete the staging folder. Quitting during a split cancels it, deletes the staging folder, then quits (`terminationDecision` currently waits only for a save or a Saved Edits run). The final folder therefore appears only when complete. Originals are opened read-only, so `BackupStore` isn't involved.

### Names, tags and cover

- **Folder:** "‹Album› – Chapters", beside the folder that holds the first file. Never an existing folder: a number is added. **Change…** picks another place.
- **File names:** "01 Title.ext", with as many digits as the count needs (at least 2), cleaned by `sanitizeFilename` and cut to the 255-unit limit. A part with no title gets its number only. The extension is the originals'.
- **Tags:** start from the fields Liner reads in the source file where the part begins, then apply the release exactly as Get Tags does, following the field checkboxes. Title and Track (1…n) are always written, because the old values describe the old files. A part with no title in the chapter list gets no Title tag. Disc, any track total, and fields that describe the old file's audio (such as `LENGTH`) are removed.
- **Cover:** the source's if "Include cover art" is on, otherwise the original file's.
- Frames Liner can't read, and embedded chapter markers, aren't carried over. Chapter times would be wrong in the new files, and the originals keep them.

### Afterwards

The new folder loads into the file list with nothing unsaved. Get Tags and Save are ticked in the step guide. A message says "Made 8 files in “Book Title – Chapters”."

## Where the code goes

| Piece | Place |
|---|---|
| Start times, trim choice, total check, names (pure logic) | `AudioSplit/SplitSchedule.swift` (moved from `TagSources` while building: only the splitter uses it) |
| Packet reading and writing, pause search, Xing header, staging | New package target `AudioSplit` (macOS only), depends on `MetaCore` |
| Running it, unsaved-edits rule, tags, loading the result | `LibraryModel`, with an awaitable function for tests |
| The split step | New view file in `App/Features/TagSourcesUI/` |

Audio work runs off the main thread. The book-level rules (Artist, Album, Album Artist, Date, Composer) are first moved out of `applyAudiobookMatch` into a shared function, so there is one copy. Its Title and Track rules are not reused: they keep an old Title when the new one is blank, and prefer filename numbers for Track.

## Documents

- Requirements: a new section with SPL-01… IDs, and §18 reworded to allow copy-only cutting and still exclude re-encoding.
- README feature list, CLAUDE.md, and a hand-check file `docs/split-by-chapters-computer-use.md`.

## Testing

- **Planner:** the 6-file / 8-part case; each trim combination; a mismatch; very short parts; duplicate and blank titles.
- **Audio:** small generated MP3 (constant and variable bitrate) and M4B fixtures in the repo, with a cut inside a file, across two files and across three. Assert packet counts, lengths and that decoded audio matches the source on both sides of a cut.
- **Pauses:** a fixture with a known gap off the listed time, and one with no gap.
- **Safety:** originals byte-identical after success, failure and cancel; no staging folder left behind.
- **App:** load, split, then check the files and tags on disk.
- **Before release:** one real audiobook, checked by ear by the user. Its name stays out of the repo.

## Builder's calls

- The pause test: the level that counts as quiet, the shortest pause (start at 0.5 s), and how much longer a clear pause must be. Set these from the real-audiobook measurement.
- The 5-second limit, if real books show it is wrong. Loosening it needs the user's agreement.
- HE-AAC: may be allowed if tests show it cuts cleanly; refused until then.

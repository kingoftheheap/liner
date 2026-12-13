# Chapters per file (audiobook parts) — design

## Intent

Many audiobook downloads come as a few long parts, each holding several chapters (example: a real audiobook, 13 parts of 41–76 min against 39 Audible chapters). Today the duration matcher only pairs one file with one chapter, so these folders get "don't line up with the book's chapters" and no titles. The user wants each part titled with the chapters it holds.

Measured on the example: every part boundary falls within 1.5 s of a chapter boundary, so the chapters each file holds can be found from lengths alone.

## Goals

- When one-to-one duration matching fails and there are fewer files than chapters, find for each file a run of consecutive chapters whose lengths add up to the file's length.
- Title: the first and last chapter titles joined by ` – ` (`Opening Credits – Chapter 1`); a file holding one chapter gets that chapter's title (`Chapter 11`).
- Track: the file's position, 1…n. Every other field (Album, Artist, Album Artist, Date, Composer, cover) as in duration mode today.

## Non-goals

- Files that end partway through a chapter: stay book-level only (today's warning). No guessed titles for split chapters.
- Working out the right file order from lengths: files must already be in order (tags, filename numbers, or name sort, as today).
- Writing chapter markers into the files (ID3 chapter editing is out of scope, requirements §18).

## Approaches

1. **Best partition (chosen; revised during planning).** Split the chapters into consecutive groups, one per file, each file taking at least one chapter, choosing the split with the smallest total length error (dynamic programming over file × chapter boundary; tiny for books of a few hundred chapters). Every file must then pass the fit test against its group, else book-level only.
2. Cumulative boundaries: snap each file's end time on the whole-book clock to the nearest chapter boundary. Approved at first, rejected while planning: rounding drift adds up across the book (the 27-chapter sample book's file lengths run about 1 s short per chapter, ~18 s by the end), which is enough to put a 4–6 s boundary chapter (`Part Three`, a credits chapter) on the wrong side.
3. Greedy per file: add chapters until the sum fits the file. Rejected: a few-second chapter at a boundary goes to whichever side the loop reaches first.
4. Assign each chapter to the file containing its start time, with no fit check. Rejected: always "succeeds", so a wrong book or a split chapter would still produce confident titles.

## Design

- **Where:** `ReleaseMatcher.durationPlan`, `Packages/Core/Sources/TagSources/ReleaseMatcher.swift`. After the one-to-one fit test fails (`fitCount * 2 < files.count`), and when `2 <= files.count < chapters.count`, try grouping before returning `.bookLevelOnly(.chaptersDoNotFit)`. A single whole-book file stays book-level only (a title like `Opening Credits – End Credits` says nothing).
- **Lengths:** expected chapter lengths as today (first/last trimmed by `durationTrim`); file lengths from `durationMs`, in `durationOrder`.
- **Fit test per file:** `|fileMs − groupMs| <= max(fitToleranceMs, fileMs * fitToleranceFraction)` (6 s floor, 2%), same constants as the one-to-one fit test.
- **Plan:** new `MatchMode.byChapterGroups`. Each pair's `track` is a `SourceTrack` built for the file: title as above, `position` = file number, `discNumber` 1, `durationMs` = the group's sum; `fits: true`, confidence 1.0. Apply needs no change, because it already writes `pair.track.title` and `pair.track.position`.
- **Preview:** shown like duration mode (per-file checkboxes, file / group length column), with the new titles and a one-line note "Each file holds several chapters." No new column.

## Builder's calls

- Tie-breaking between two boundaries equally close to a file end.
- Test fixture shape (synthetic durations are enough; the numbers from a real audiobook make a good real-shaped case).

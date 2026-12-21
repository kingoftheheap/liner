# Suggest an order for scrambled long parts (#68)

## Why

Some audiobook downloads come as a few long parts that cut across chapters. When their names
are scrambled and they have no Track tags, Split by chapters can't know their order: since
#64 it shows a red warning, joins them in name order, and waits for "This order is right". The
person has no way to find the right order except listening. Lengths don't help (#65 needs one
file per chapter).

## What we found

In the right order, the pause search moves every chapter cut from its listed time by almost the
same amount (the publisher's chapter list and the files differ by a near-constant offset). In a
wrong order, the listed times land in the wrong audio and the moves scatter.

Tested 2026-12-20, read-only, books labelled by letter only:

- One real book in 6 long parts, 7 chapters, all 720 orders: the right order's cuts moved
  within 0.24 s of each other; the next best order 1.07 s.
- Four one-file-per-chapter books (15 to 26 chapters, 7.5 to 13 hours) treated as if they came
  in 5, 6 or 7 parts cut at random points, 3 tries each (36 tries, up to 5,040 orders each):
  the right order had the smallest spread every time. Its spread was 0.07 to 0.91 s, and the
  next order's was at least 1.18 s larger.
- Across all 37 tries, the smallest gap between the right order and the next was 0.83 s (the
  real book).
- Ranking by the number of clear pauses first was wrong in 6 of 36 tries (one book where 4 of
  24 right cuts weren't clear). The spread alone was right in 37 of 37.

The case is rare: of 21 books in the owner's folder, 1 comes as long parts.

### Chapters that run on (added after QA, 2026-12-20)

A chapter can start with no pause before it (music across the start, a tight edit). Its cut
then finds nothing, or a pause between two sentences, so the right order is out or looks
uneven, and a wrong order could be suggested. Tested with every order of each book:

| Books | Without rule 5: right / wrong / none | With it |
|---|---|---|
| 1,090 made-up, one chapter runs on (12 to 24 s chapters) | 105 / 52 / 933 | 31 / 0 / 1,059 |
| 120 made-up, every chapter after a pause (same lengths) | 46 / 0 / 74 | 9 / 0 / 111 |
| 72 made-up splits of 6 real books | 56 / 0 / 16 | 56 / 0 / 16 |
| The real 6-part book | right | right |

Counting only orders with a missing pause as rivals still left 13 wrong. The cost is fewer
suggestions when a single cut tells two orders apart: one of two 8-part splits of a real book
lost its (right) suggestion that way.

## Approaches

- **A. Suggest on the split screen (chosen).** When the order is unknown, the split screen
  works out the order with the smallest spread and lists the files in it. Nothing is written
  until the person splits; the new files go in a new folder, and the originals are not
  changed.
- **B. Also write Track numbers in Get Tags from the suggestion.** Rejected: a wrong
  suggestion would be saved as tags and later count as a known order, the problem #66 fixed.

## Design

**Where.** Split by chapters only (`SplitChaptersView`, `LibraryModel+Split`). Get Tags, its
Track numbers and `fileOrderIsKnown` are unchanged.

**When.** Only when `fileOrderIsKnown(files)` is false and there are 2 to 8 files. With a known
order, nothing changes.

**How the order is found** (new, in `AudioSplit`, pure apart from reading audio):

1. For a candidate order, the listed chapter times are placed on the joined files
   (`SplitSchedule`, as now), and `PauseFinder` looks for a pause in each window, as now.
2. Each cut's move = found pause minus listed time. Spread = largest move minus smallest.
3. An order where any cut finds no pause is out.
4. The order with the smallest spread is suggested if **its spread is at most 1.5 s** and
   **the next order's is at least 0.5 s larger**, there are at least 3 chapter cuts, and a second
   valid order exists. Otherwise no suggestion. (Both thresholds are
   my call from the numbers above: right orders were at most 0.91 s, gaps at least 0.83 s.)
5. Nothing is suggested when any other order, with its one worst cut left out, is as even as
   the best (needs at least 4 cuts, so that 3 are left). See "Chapters that run on" below.
6. Searching every order is too slow past 6 parts (7 parts took minutes). What a window holds
   depends only on which files come before it and which file it falls in, so loudness and
   pause results are cached by that, and the search stops extending an order once it can no
   longer be the best, the next best or a rival under rule 5. The builder picks the exact search; the
   result must equal trying every order.

**What the person sees.** While searching, the progress bar reads "Working out the order…";
Cancel and Back work as now. Then:

- **Suggestion found:** "Joining, in this order:" lists the suggested order. The red warning is
  replaced by an orange one: "The file names and Track tags don't give an order, so it was
  worked out from where the chapter cuts land. After splitting, listen to the start of a few
  new files; if a chapter starts in the wrong place, delete the new folder." Below it, the
  evidence: how evenly the cuts move in this order and in the next best one. There is no
  "This order is right" box: Liner can't play audio (out of scope), so the person can only
  check by listening after splitting, and a tick before that would be a guess (owner's
  decision, 2026-12-20, after trying it). Splitting only writes a new folder, so a wrong
  order costs a deleted folder.
- **No suggestion:** as today (name order, red warning, tick box).

**Speed limit.** The search must be cancellable and finish in about 10 s for 8 parts of a
long book on an M-series Mac; if it can't, the limit drops to the largest count that does.

## Tests

- Package: the split fixtures' parts, renamed out of order, give back the right order; a case
  with no pauses (or two orders within 0.5 s) gives no suggestion; the faster search returns
  the same order as trying every order on the fixtures and on made-up 6-part books; a book
  with a chapter that runs on never gives a wrong order.
- App: an unknown order with a suggestion plans the split in the suggested order.
- Hand check (added to `docs/split-by-chapters-computer-use.md`): a scrambled copy of a
  long-part book shows the suggested order and the orange message, and the new files start at
  their chapters.

## Not in this

- Writing Track numbers from the suggestion (approach B).
- More than 8 parts.
- Suggesting an order anywhere other than the split screen.

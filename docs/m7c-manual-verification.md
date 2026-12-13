# M7c — Manual verification script

**Run this before merging the custom-tag-sources branch.** No agent in the build environment had Accessibility or Screen Recording permission, so nothing in the UI has been clicked by anyone. Everything here is verified only by compilation, unit tests, and code review.

Parts A–D cover the milestone's own verification gate. Parts E–H were added by the final whole-branch review, which found that A–D build a *keyless* source with *no cover* — leaving the entire auth/Keychain/redaction path, both shipped starter definitions, and all custom cover-art handling unexercised by a human. Those are three of the four highest-consequence surfaces in the milestone.

Follow in order. Each step says what to click and what "correct" looks like.

## Setup

1. Build and launch: `make run`. Confirm the main window shows an empty file list.
2. Prepare `~/Desktop/liner-smoke/` with 2–3 real audio files (mp3/m4a/flac) whose tags you don't care about — this run overwrites them (backed up automatically).
3. **File → Open Folder…** (or drag the folder onto the window), select that folder, confirm the list populates.

## Part A — MusicBrainz cover-art redirect check

**The single most important check on this list.** Task 5 added an `HTTPSRedirectGuard` to the HTTP client shared by all sources. The Cover Art Archive answers with a 307 redirect, so if any `Location` is `http://`, cover art silently stops working for the *already-shipped* MusicBrainz source. CI has no network and cannot catch this; the risk was deliberately left to a human.

4. Select all files (⌘A). Click **Get Tags**.
5. Source picker opens on the source used last (**MusicBrainz** the first time). Query a well-known release, e.g. `Radiohead OK Computer`, and click **Search** (a pre-filled query searches automatically when the sheet opens).
6. Click a result to pick it — this fetches the release and its cover from the Cover Art Archive.
7. **Check:** the preview shows actual cover artwork, not a blank or broken placeholder, for a release known to have art. **If the image area is blank, that is the redirect regression — stop and report it. Do not merge.**
8. Click **Cancel** (this part is read-only).

## Part B — Build a custom source from scratch

9. **Settings (⌘,) → Custom Sources → Manage Custom Sources…**
10. Click **+**. A **New Source** appears under "Custom", pre-selected, with a generated read-only id.
11. In the editor:
    - **Display name**: `Open Library`
    - **Search → URL template**: `https://openlibrary.org/search.json?q={query}`
      (a real keyless public JSON API — safe to hit live. This validates the mechanical path, not music metadata.)
    - **Results path**: `docs[]`
    - Field mappings: `id` → `key`, `title` → `title`, `artist` → `author_name[0]`, `date` → `first_publish_year`. Add a **Change Case** transform on `title` (Title Case) to exercise the transform pipeline.
    - **Release → URL template**: `https://openlibrary.org/works/{id}.json`, map `title` → `title`. Leave `track.*` unmapped (this API has no tracks).
    - Leave **Cover** and **Authentication** off.
12. **Check:** validation errors clear as required fields are filled, and the sidebar validity badge stops showing an error.
13. **Type a long URL template quickly, or paste and then edit mid-string.** **Check:** no dropped or reordered characters, no focus loss, no lag. Every keystroke writes the definition file and reloads the whole directory, so typing lag would show here.
14. Set **Seconds between requests** to `0.01`. **Check:** the editor shows the clamp warning and the source still runs — it is clamped to 0.2s, not rejected.
15. Scroll to **Test**. Enter `the hobbit` and run it.
16. **Check:** "Request Sent" shows the real URL with `{query}` percent-encoded, and below it the parsed candidates, each expandable to a per-field trace distinguishing **not-resolved / empty / a real value**. At least one candidate should resolve `id` and `title` to non-empty values.

## Part C — Filter-row deletion identity check

The item a prior review most wanted clicked by hand — SwiftUI view-identity behaviour cannot be settled from source.

17. In the **Search** section, open **Results Filter**. Click **Add** three times. Type distinct paths in order: `a`, `b`, `c`.
18. **Check before deleting:** each row shows its own value.
19. Delete the **first** row (`a`).
20. **Check:** exactly two rows remain showing `b` and `c` — **not** `a` and `b`, and not blank or stale text. Either of those is the regression this check exists to catch; stop and report it.
21. Delete the remaining rows to clear the filter, then **Done**.

## Part D — Apply over real files, verify on disk, undo

22. Select all files (⌘A) → **Get Tags**.
23. **Check:** your custom source now appears in the Source picker alongside MusicBrainz and Discogs. Select it.
24. Query `the hobbit`, **Search**, confirm results.
25. Pick a result. The preview shows the per-file match plan. (Open Library has no track-level data, so expect release-level fields only, or some files in "Unmatched" — both fine; this is a plumbing check.)
26. Leave all field toggles on. Click **Apply**.
27. **Check tags on disk:** `mdls -name kMDItemTitle <file>`, or reopen in Liner. Title/Artist should hold the picked values.
28. **Check backup:** browse `~/Library/Application Support/Liner/Backups`, sorted by date. A timestamped copy should exist for each modified file, mirroring the source path structure.
29. **Check undo:** press **⌘Z** once. All files revert in a single step — one undo covers the whole batch, not one file.
30. Optionally **⇧⌘Z** to redo.

## Part E — Auth, redaction, and Keychain lifecycle

Closes the entire secret-handling design. No test drives this through the real Keychain.

31. On your custom source, set **Auth**: placement **Header**, name `X-Test-Key`, format `Bearer {secret}`, **required on**. Type a recognizable secret — `SENTINEL-abc123` — into the Secret field and **Save**. The caption must change to "Secret set".
32. Run the tester. **Check:** "Request Sent" shows `Bearer «redacted»`, and the string `SENTINEL-abc123` appears **nowhere** on screen. Switch placement to **Query**, re-run: the displayed URL must contain `«redacted»`, not the sentinel.
33. Open **Keychain Access**, search `com.liner.credentials`. Confirm exactly one item with account `custom.<your-id>`.
34. Delete the source and confirm. **Check:** the Keychain item is gone. Then click **+**; if it regenerates the same id, open Auth and confirm it reads "No secret set".
35. With auth required and no secret set, close Settings and open **Get Tags**. **Check:** the source is **absent** from the picker.

## Part F — Starters against live APIs

The starters are the worked examples every user copies. Only fixture tests stand behind them.

36. Select **iTunes Search**, click **Duplicate**. Select the copy, run the tester with a real album query, confirm candidates parse.
37. Close Settings → select files → **Get Tags** → pick the iTunes copy → search the same album → pick a result. **Check the preview's first row:** track 1 must be a real song title, **not** a blank or album-titled phantom at position 1. That is `resultsFilter` working against a live response — the milestone's headline data-corruption guard.
38. **Check the cover is not a 100×100 thumbnail.** That confirms the cover transform pipeline plus the scheme/host/port invariant end to end. Apply, then verify on disk the embedded art is 600×600.
39. Repeat 37 with the **Deezer** starter on a **two-disc** album. **Check:** every track reports disc 1 and positions run straight through 1..N across both discs. This is known and accepted — Deezer's album endpoint omits the position/disc keys entirely. Confirm it's visible in the preview before Apply, and don't apply unless you want those numbers.

## Part G — Invalid definition is withheld but retained

40. Edit your custom source's search URL to remove `{query}`. **Check:** an inline validation error appears in the editor and a badge on the list row. Close Settings, open **Get Tags** — the source is **gone from the picker**. Reopen Settings — the definition is **still there** with its error text. Saved, not discarded.

## Part H — Cover invariant is silently enforced

41. On a source with a `.path` cover, add a **Replace** transform changing the host (e.g. `mzstatic.com` → `example.com`). **Check:** the cover simply doesn't appear, with no error anywhere. Confirm that's the behaviour, and treat the absence of any explanation as a UX finding to file.

## Cleanup

42. Delete any custom sources you created (the two starters remain).
43. Delete `~/Desktop/liner-smoke/` if you don't need the files or backups.

## Report back

- [ ] A — MusicBrainz cover art loaded (no blank from the 307 redirect)
- [ ] B — custom source built; tester showed parsed candidates with correct traces; no typing lag; clamp warning shown
- [ ] C — after deleting the first of three filter rows, the rest show `b`/`c`
- [ ] D — apply worked; correct tags on disk; backup exists; one ⌘Z reverted the batch
- [ ] E — secret never displayed; Keychain item created and removed with the source; required-secret source withheld from picker
- [ ] F — iTunes track 1 is a real song (no phantom); cover is 600×600; Deezer multi-disc behaves as documented
- [ ] G — invalid definition withheld from picker but retained with its error
- [ ] H — host-changing cover transform yields no cover, silently

# M8 follow-ups: computer-use hand-check findings

Run on 2026-12-07 with computer use against the check build at
`.worktrees/checks/DerivedData/Build/Products/Debug/Liner.app`, following
`docs/m8-followups-manual-verification.md`.

Status: **complete.** Sections 0–2.4 run 2026-12-07; the user answered the Keychain prompt at 2.5, and 2.5–5 were run 2026-12-08.

Outcome: every check passed or was resolved (see the last section). The fixes merged on 2026-12-08 in PRs #54 (#50), #55 (#48), #56 (PR 3b), #57 (#39) and #58 (#43).

How it was run:
- Terminal is click-only for computer use, so `pkill -x Liner` was replaced with **Liner ▸ Quit Liner**, and every "relaunch" was done by double-clicking `Liner.app` in a Finder window opened at the exact Debug path above (not the Dock). The path bar was checked.
- Folders were opened through the toolbar **Open** button, then ⇧⌘G in the picker to `~/Desktop/liner-checks/<folder>`.

## Results

| Step | Result | Note |
|---|---|---|
| 0.1–0.4 | pass | See "How it was run". No "What do you tag most?" sheet appeared. |
| 1A.1 | pass | |
| 1A.2 | pass | |
| 1A.3 | pass | 4 files, no prompt. |
| 1A.4 | **fail** | ⌘W does nothing. Neither the File menu (Open Folder…, Save, Rename…) nor the Window menu has a **Close** item. |
| 1A.5 | pass | |
| 1B.1 | pass | `1 unsaved` shown. |
| 1B.2 | pass (note) | Title and message are correct. The alert is a sheet centred in the library window, with the buttons stacked vertically: **Save** (blue), **Don't Save** (red, in the middle), **Cancel** (focus ring). The spec describes it sliding from the title bar with Don't Save on the left. It appears after the folder picker closes, not before. |
| 1B.3 | pass | |
| 1B.4 | pass | Esc acts as Cancel. |
| 1B.5 | pass | See finding F2. |
| 1B.6 | pass | `Saved 1 file.` shown, then GuardB loaded; a1 Title `Edited` after reopening GuardA. |
| 1B.7 | pass | Uncommitted typing (`Typed`) triggers the alert and is saved. |
| 1C.1 | pass | Typed `Edit1C` instead of `Edited`: a1 was already saved as `Edited`, so the same text would not create a change. |
| 1C.2 | pass | |
| 1C.3 | pass | |
| 1C.4 | pass | 4 files, nothing unsaved, a1 back to `Edited`. |
| 1C.5 | pass | 4 files, a1 `Dropped`, nothing unsaved. The `Saved 1 file.` message wasn't caught on screen (status bar already showed `Loading…`). |
| 1D.1 | pass | |
| 1D.2 | pass | Red close button shows the alert; window stays. |
| 1D.3 | pass | |
| 1D.4 | **fail (⌘W)** | ⌘W does nothing (same cause as 1A.4). The same path through the red close button passed: Don't Save closed the window; after relaunch GuardA listed, nothing unsaved, Title back to saved value. |
| 1D.5 | pass (red button) | Save via the red close button; after relaunch Title is `Closed`. |
| 1D.6 | pass (red button) | ⌘W did nothing, so the red close button was used. Alert appeared on the library window; Save closed the library window and both panels. Edit was saved. |
| 1E.1 | pass | |
| 1E.2 | pass | |
| 1E.3 | pass | |
| 1E.4 | pass | Quit; after relaunch the edit was not saved. |
| 1E.5 | pass | Title `Quit` after relaunch. |
| 1E.6 | pass | Window came back from the Dock with the alert. |
| 1E.7 | pass | Library window came forward with the alert while Quick Actions was in front. |
| 1E.8 | **fail** | With the Get Tags sheet open, ⌘Q and **Liner ▸ Quit Liner** both do nothing: no alert. Liner keeps running and Get Tags stays open (nothing lost), but the expected separate alert never appears. |
| 1E.9 | skipped | The Dock's right-click menu isn't visible to computer use, so it couldn't be operated. Quit with ⌘Q + Don't Save instead to reset. |
| 1F.1 | pass | Close (red button) → Don't Save → ⌘Q quit with no second prompt. |
| 1F.2 | pass | Quit from the menu did nothing while the Open Folder alert was showing; the alert stayed. |
| 1F.3 | skipped | Needs the Dock right-click menu (see 1E.9). |
| 1F.4 | pass | Older `Discard unsaved changes?` dialog with Cancel and Reload. |
| 1F.5 | pass | `Saved 1 file.` |
| 2.1 | pass | No prompt. `Token set`; empty box with placeholder `Saved. Paste a new token to replace it.`; **Remove Token** enabled; **Save Token** greyed out; caption under the box. |
| 2.2 | pass | No prompt on reopening. |
| 2.3 | pass | No prompt. Selected source (`iTunes Search copy`) has no secret box, so that part doesn't apply. |
| 2.4 | pass | No prompt when Get Tags opened; **Discogs** is in the Source picker. |
| 2.5 | pass (note) | Exactly one Keychain prompt, answered by the user. It appeared as soon as **Discogs** was chosen in the Source picker, before `Abbey Road` was typed or Search clicked (choosing a source runs a search straight away). After it was allowed, results appeared; the `Abbey Road` search then returned results with no second prompt. |
| 2.6 | pass | |
| 3A.1 | **fail** | The Rename sheet couldn't be resized: dragging its bottom-right corner and its right edge did nothing. (Ordinary windows resized fine with the same kind of drag this session, but this could still be a computer-use limit.) |
| 3A.2 | partial | Hovering an old name (`sample.flac`) shows a tooltip with the full name. Hovering a new name (`Liner Sample.flac`) shows no tooltip. None of the 3 names is long enough to be cut off, so middle truncation couldn't be checked. |
| 3A.3 | **fail** | The Get Tags sheet couldn't be resized from its right edge. Same caveat as 3A.1. It already opens almost as tall as the screen. |
| 3A.4 | pass | Grouped boxes **Tagging**, **Online Sources**, **Custom Sources** with rounded backgrounds; nothing cut off, no scroll bar, no large empty area. Dragging the bottom edge up left the window at its content height (562 pt); **Manage Custom Sources…** stayed visible. |
| 3A.5 | pass | Track values right-aligned, and the `3` lines up under the `2` of `12`. Year and Disc headers are right-aligned (no values in these files, so their values couldn't be checked). Title, Artist, Album and File are left-aligned. Note: right after pressing Return on `12`, the list showed `1` until the row was reselected (redraw lag). Year and Disc were added at the far right, off screen until scrolling. |
| 3A.6 | not verifiable | The Find & Replace panel wouldn't get narrower (it seems to be at its 700 pt minimum), and no names were cut off. Hovering a name showed no tooltip. |
| 3A.7 | **fail** | Hovering the file name in the Number Tracks preview shows no tooltip. |
| 3B.1 | pass | Section titled **Online Sources**; caption `1 custom source defined, plus 2 built-in sources.` |
| 3B.2 | pass | First list section is **Built-in Sources**. |
| 3B.3 | pass | Add Action order is exactly: Set Value, Change Case, Find & Replace, Copy / Move Field, Import from Filename, Remove Field, Merge Fields, Split Field, Import Cover. |
| 3B.4 | partial | Row titles match the menu and aren't cut off; the first control in every row starts at the same x. **But:** at the panel's default width the rows overflow on the right (Merge Fields' separator box and Split Field's last picker were cut off until the panel was widened). Both separator boxes start with `-` filled in, so the empty `Separator` placeholder couldn't be checked: clicking a separator box selects the whole action row instead of focusing the box, and Backspace/Delete then removes the action (see F8). |
| 3B.5 | pass | Confirmation `Delete "New Saved Edit"?` (`This also deletes its 0 actions.`); deleted. The two pre-existing "New Saved Edit" entries were left alone. |
| 3B.6 | pass | Header `Applies to 1 selected file` (no "Quick Action —"); Find & Replace has a `Use $1 groups` toggle (greyed until Regex is on). |
| 3B.7 | **fail** | No tooltip on the toolbar **Tag Panel** button after hovering 4 seconds. |
| 3B.8 | pass | Guide bar steps read `Get Tags`, `Save`, `Rename`. |
| 3C.1 | pass | `3 files — 2 unsaved` with none selected; `3 files — 1 selected — 2 unsaved` with one (the unsaved count is from the Track edits in 3A.5). |
| 3C.2 | pass | `Rename 1 File`, then `Rename 3 Files` after ⌘A. The sheet also shows `Save your changes (⌘S) before renaming.` while there are unsaved edits. |
| 3C.3 | pass | Dialog title `Run on all 3 files?` (`No files are selected, so this runs on the whole list.`). |
| 3D.1 | pass | No copy badge while dragging; list unchanged, no prompt. |
| 3D.2 | pass | With unsaved edits: refused, no prompt. |
| 3D.3 | pass | Dragging GuardB showed the alert; dragging `notes.txt` while it showed was refused with no second alert. Cancel kept `2 unsaved`. |
| 3D.4 | pass (note) | At the Tag Panel's minimum width, `Set…`, `Paste`, `Export…`, `Remove` wrap onto two rows and are fully readable. **Note:** one fast drag of the divider to the window's right edge collapsed the Tag Panel completely (brought back with the toolbar **Tag Panel** button). |
| 3D.5 | pass | Reload confirmed; test edits discarded. |
| 4.1 | pass | 57 files. |
| 4.2 | pass | Source switched to **Audible (audiobooks)**; search `an arcane inheritance` found *An Arcane Inheritance* by Kamilah Cole. Preview has one row per file, with no "These files don't line up…" and no "Each file holds several chapters." message. Get Tags opened on Discogs (last source used) and searched immediately. |
| 4.3 | pass | `an-arcane-inheritance-10.mp3 → Chapter 4 – Chapter 5` (en dash; Audible numbers the book's chapters from 1, so these are the joined chapters); no warning triangle; ticked; length `41:08 / 41:08`. |
| 4.4 | pass | `-09 → Chapter 3`, `-12 → Chapter 6`, no warning triangles. |
| 4.5 | pass | No "Unmatched tracks:" line; preview ends at `-58 → Credits`. |
| 4.6 | pass | Cancelled, nothing applied. |
| 5.1 | pass | ⌘Q quit with no alert (nothing unsaved). |
| 5.2 | pass | `~/Desktop/liner-checks` left in place. |

## Other findings

- **F1. No Close command (⌘W).** The library window can only be closed with the red button. Blocks 1A.4, 1D.4 and the ⌘W parts of 1D.5–1D.6.
- **F2. Stale Title box after Don't Save.** After Don't Save loaded another folder (1B.5, 1C.4), the Tag Panel's Title box kept the previous text (`Edited` / `Edit1C`), highlighted and focused, while the new selection's files were titled "Liner Sample". It never turned into an edit during these steps, but it's misleading and could be committed by accident.
- **F3. Quit is ignored while Get Tags is open** (1E.8).
- **F4. Keychain prompt comes on choosing Discogs**, not on Search (2.5), because choosing a source runs a search immediately. Only one prompt; later searches were prompt-free.
- **F5. Custom Sources layout:** the "Seconds between requests" label wraps one syllable per line ("Sec- / onds / be- / tween / re- / quests").
- **F6. Get Tags default source** is Audible (audiobooks) even with "What I tag most" set to Music.
- **F7. Sheets can't be resized** (Rename, Get Tags; 3A.1, 3A.3). *Superseded by the re-check (R4): both sheets now resize. The first-run build really couldn't: a SwiftUI sheet is resizable only with `.presentationSizing(.fitted)`, which was added after the first run (checked with a probe: not resizable without it). The resize edge also sits a couple of points outside the visible border.*
- **F8. Saved Edits separator box can't be focused by clicking.** Clicking it selects the whole action row, and Backspace/Delete then deletes the action (happened twice, both on the throwaway saved edit). Rows also overflow the panel's default width on the right.
- **F9. Missing tooltips:** Rename's new-name column, Number Tracks preview names, and the toolbar **Tag Panel** button (3A.2, 3A.7, 3B.7).
- **F10. Tag Panel can collapse to zero** when the divider is dragged quickly to the window edge (3D.4).
- **F11. Track column redraw lag:** after committing `12`, the list showed `1` until the row was reselected (3A.5).


---

# Re-check (`docs/m8-followups-recheck.md`), 2026-12-08

Run with computer use against the new build at the same Debug path (launched from Finder; File ▸ Close was present, confirming the new build). No Keychain prompt appeared at any point.

| Step | Result | Note |
|---|---|---|
| 0.1–0.4 | pass | Liner wasn't running; relaunched from the Debug folder. No "What do you tag most?" sheet. |
| R1.1 | pass | File menu: **Close ⌘W** above **Save**. |
| R1.2 | pass | ⌘W with no edits closed the window, no alert. |
| R1.3 | pass | Edit `CloseW1`, ⌘W → `Do you want to save the changes you made?`; window stayed; Cancel kept `1 unsaved`. |
| R1.4 | pass | ⌘W → Don't Save closed the window; after relaunch GuardA had nothing unsaved and a1 was `Edited`, not `CloseW1`. |
| R1.5 | pass | Edit `CloseW2`, ⌘W → Save closed the window; after relaunch a1 is `CloseW2`. |
| R1.6 | pass | ⌘, then ⌘W closed Settings, no alert. |
| R2.1 | pass | Edit `Stale`; cursor left in the Title box. |
| R2.2 | pass | Don't Save loaded GuardB; Title box shows GuardB's `Liner Sample`, with no focus ring. |
| R2.3 | pass | Opening GuardA: no alert; a1 is `CloseW2`. |
| R3.1 | pass | |
| R3.2 | pass | ⌘Q with Get Tags open: nothing happened; Liner and Get Tags stayed open. |
| R3.3 | pass | After cancelling Get Tags, ⌘Q showed the alert; Cancel kept `1 unsaved`. |
| R3.4 | pass (note) | One **Edit ▸ Undo** cleared the unsaved change (list shows `CloseW2`). **But** the Title box kept showing `QuitSheet`, selected and focused, until the row was reselected. It didn't commit (clicking another row and back showed `CloseW2`, nothing unsaved). Same stale-box issue as F2, now after Undo instead of Don't Save. |
| R4.1 | pass | `pr3b-check` open, Rename sheet shown. |
| R4.2 | pass | Rename sheet grows when the right edge is grabbed exactly (a couple of points outside the visible border). Several attempts a few points off did nothing, which explains the first run's 3A.1 fail. |
| R4.3 | pass | Dragged far inward, it stopped at its original size. |
| R4.4 | pass | Get Tags sheet grows from the right edge (grows symmetrically) and from the corner; dragged far inward it stopped at its original width. |
| R5.1–R5.2 | pass | Panel reset to its 780 pt default first (it had been widened in the first run). |
| R5.3 | pass | Each row shows its title on its own line with controls below; everything visible at 780 pt, no horizontal scroll bar. Find & Replace's `Whole field only` label wraps onto two lines but is fully visible. |
| R5.4 | **fail** | Clicking the Merge Fields separator box selects the whole row (blue highlight) instead of placing a text cursor. ⌘A then Delete removed **all three actions** from the saved edit. Re-added Merge Fields and double-clicked the box, then typed `x`: the box still showed `-`. The separator box can't get keyboard focus. |
| R5.5 | pass | Deleted the new saved edit (`This also deletes its 1 action.`); the existing saved edits are untouched. |
| R6.1 | inconclusive | No tooltip on **Tag Panel** after 3.5 s, but see R6.4. |
| R6.2 | **fail** | No tooltip on a new-name (right column) entry in Rename. Control: the old-name (left column) entry right beside it does show its tooltip, so list tooltips do appear for computer use. |
| R6.3 | **fail** | No tooltip on a file name in the Number Tracks preview. |
| R6.4 | info | No tooltip on the toolbar **Settings** gear either, so toolbar tooltips don't show for computer use. R6.1 needs a human check. |
| Cleanup | pass | Liner ▸ Quit Liner, no alert. `~/Desktop/liner-checks` left in place. |

## Still open after the re-check
- **R5.4 / F8:** Saved Edits separator box can't be focused; keyboard Delete removes actions.
- **R6.2, R6.3 / F9:** missing tooltips on Rename's new-name column and the Number Tracks preview. Toolbar tooltip (R6.1) unverified.
- **R3.4:** stale Title box after Undo (display only).
- Not in the re-check and still open from the first run: F5 (Custom Sources label wrap), F6 (Get Tags defaults to Audible in Music mode; seen again here), F10 (Tag Panel can collapse to zero), F11 (Track redraw lag), and the Dock-quit steps 1E.9 / 1F.3 (not drivable by computer use).

## Tooltip re-check (R6.2, R6.3), 2026-12-08 10:43

Run against the Liner already running from the dev path (new process, presumably the latest build), with `arcane-merged` open (57 files, all selected via ⌘A).

| Step | Result | Note |
|---|---|---|
| R6.2 | pass | Rename (`Rename 57 selected files`): hovering the first new name in the right column showed the tooltip `an-arcane-inheritance-01.mp3`. |
| R6.3 | **fail** | Number Tracks (`Number 57 selected files`): hovering a file name in the right-most preview column for 3.5–4 s showed no tooltip, tried on two rows, including after clicking the panel so it was the active window (traffic lights coloured). |

## Number Tracks tooltip re-check (R6.3), 2026-12-08 10:47

Run against a newly launched Liner from the dev path (new process), with `pr3b-check` opened (3 files, all selected via ⌘A), then ⇧⌘N.

| Step | Result | Note |
|---|---|---|
| R6.3 | pass (test build) | Holding the mouse still over `sample.flac` in the Number Tracks preview for 3.5 s showed the tooltip `sample.flac`. **This was a temporary diagnostic build** with the row's `.accessibilityLabel` removed. It confirms the cause (an accessibility label on a combined row hides its tooltips); the committed code still fails until that is fixed. |

## Round 3 (R7–R9), 2026-12-08 10:55

Run against the newly launched build from the dev path (new process). No Keychain prompt. Nothing saved.

| Step | Result | Note |
|---|---|---|
| R7.1 | pass | GuardA; a1 Title `UndoBox` + Return → `1 unsaved`, cursor left in the box. |
| R7.2 | pass | Edit ▸ Undo: status bar `2 files — 1 selected` (nothing unsaved); the Title box immediately shows `CloseW2` with no blue ring. |
| R8.1 | pass | New saved edit + Add Action ▸ Merge Fields. |
| R8.2 | pass | One click in the separator box gave it a blue focus ring; typing `x` showed `x` in the box; the row did not turn blue. |
| R8.3 | pass | The ⊖ at the right of the Merge Fields title line removed the action. |
| R8.4 | pass | Deleted the new saved edit (`This also deletes its 0 actions.`); Done. Existing saved edits (incl. `Test Add`) untouched. |
| R9.1 | pass | `pr3b-check`, ⌘A → 3 selected. |
| R9.2 | pass | Number Tracks: tooltip `sample.flac` after holding still. |
| R9.3 | pass | Quick Actions, left column: tooltip `sample.flac` after holding still. |

All Round 3 checks pass. Still open from earlier: R6.1 (toolbar Tag Panel tooltip, needs a human check; toolbar tooltips don't appear for computer use), F5, F6, F10, F11, and the Dock-quit steps 1E.9 / 1F.3.

## Resolution of the remaining items (2026-12-08)
- **R6.1:** checked by hand: the toolbar **Tag Panel** and **Settings** tooltips both show. Pass.
- **F5, F10, F11:** already on main, not caused by these branches; opened as #51, #52, #53.
- **F6:** expected. Get Tags starts on the last source used (`LibraryModel.initialSourceID`); the Music/Audiobooks setting applies only when no source is remembered.
- **F3 / 1E.8:** expected. macOS ignores Quit while a sheet is open and never asks the app (checked with a probe); the script now expects that.
- **1E.9 / 1F.3 (Dock quit):** not drivable by computer use; quitting by hand worked.

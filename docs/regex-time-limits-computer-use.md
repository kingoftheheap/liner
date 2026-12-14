# Regex time limits (#35, #36): computer-use runbook

A test script for an agent driving the Mac with computer use: screenshots, clicks, typing. Run each part in order. Record each result in the table at the end.

**Before handing this over (done by Claude or the user, not the computer-use agent):** the agent can't run `git switch` or `make run`. So the branch is checked out, the test files exist, and the debug Liner is running before the session starts. See "Setup, done beforehand".

## What is being tested

- **#35:** a Find & Replace regex that backtracks badly used to freeze the app for seconds on every keystroke. Now it stops after about 0.25 s, and the panel says so.
- **#36:** an Import from Filename pattern with many tokens used to take seconds per file. Now it is stopped the same way.
- Normal patterns must still work.

## Rules for the agent

- **Use menus, not shortcuts,** to open things. Typing into a focused text field is fine.
- **Check typed text before going on.** Zoom into the box and compare it character by character with the text given. If it differs, select all (⌘A) and type it again.
- **"Responsive" means:** within 2 seconds of typing the last character, a new screenshot shows the typed text and the panel's caption. A spinning cursor, or a screenshot that doesn't update for more than 2 seconds, is a FAIL.
- **A failure that looks like an input problem is not a failed check.** A click that does nothing or a shortcut that doesn't arrive counts as "BLOCKED (input)", not FAIL. Record what you saw, then continue.

## Setup, done beforehand (shell, from the repository root)

```sh
git switch regex-time-limits
ls ManualTest/regex-time-limits    # Band - Song.flac, slow-title.flac, word word … word.flac
pkill -x Liner; make run
echo "Test folder: $(git rev-parse --show-toplevel)/ManualTest/regex-time-limits"
```
`slow-title.flac` has the Title `aaaaaaaaaaaaaaaaaaaaaaaaaaaaaab` (30 a's, then b).

## S. Open the test folder (agent)

S1. If a "What do you tag?" sheet appears, click **Music**.

S2. Click the menu **File ▸ Open Folder…**. In the Open panel press ⇧⌘G, type the test folder path you were given, press Return, then click **Open**.
**Expect:** the list shows 3 files: `Band - Song.flac`, `slow-title.flac`, and one whose name starts with `word word word`.

S3. Click the menu **Tags ▸ Quick Actions…**.
**Expect:** a Quick Actions window.

## A. A slow Find & Replace regex is stopped (#35)

A1. In the file list (main window), click the row `slow-title.flac` so only it is selected.

A2. In Quick Actions, set **Action** to **Find & Replace**. **Apply to** must be **Fields**, with the field menu reading **Title**.

A3. Turn **Regex** on. Make sure **Whole field only** is off.

A4. Click in the **Find** box and type `(a+)+$`. Click in the **Replace** box and type `X`.
**Expect:**
- The window stays responsive (see the rules).
- The caption at the bottom right reads "The pattern took too long and was stopped. Try a simpler one."
- The preview shows the title unchanged (before and after both end in `aaab`).

A5. Click in **Find**, press ⌘A, and type `a+b`.
**Expect:** the caption no longer mentions the pattern being stopped, and the preview's after value is `X`. A new pattern gets a fresh time limit.

## B. A slow filename-import pattern is stopped (#36)

B1. In the main window's file list, click the row whose name starts with `word word word`, so only it is selected.

B2. In Quick Actions, set **Action** to **Import from Filename**.

B3. Click in the **Pattern** box, press ⌘A, and type `%a% %b% %c% %d% %e% %f% %g% %h%.x` exactly: 8 tokens separated by single spaces, ending in `.x`.
**Expect:**
- The window stays responsive.
- The caption reads "The pattern took too long and was stopped. Try a simpler one."
- The preview row has no values.

## C. Normal filename import still works

C1. In the main window, click the row `Band - Song.flac` so only it is selected.

C2. In Quick Actions (still Import from Filename), click in **Pattern**, press ⌘A, and type `%artist% - %title%`.
**Expect:** the preview row shows `ARTIST=Band, TITLE=Song`, with no "stopped" caption.

C3. Click **Close** in Quick Actions. Don't click Apply anywhere in this runbook: nothing needs saving.

## Cleanup

Quit Liner with **Liner ▸ Quit Liner**. If it asks about unsaved changes, click **Don't Save**.

## Results

| Step | Result (PASS / FAIL / BLOCKED (input)) | What was seen |
|---|---|---|
| S1–S3 setup | PASS | No "What do you tag?" sheet appeared. File ▸ Open Folder…, ⇧⌘G, the path, then Open: the list showed `Band - Song.flac`, `slow-title.flac` and `word word word…`. Tags ▸ Quick Actions… opened the window. I selected `slow-title.flac` (A1) just before opening Quick Actions, so the panel wouldn't drop behind the main window. |
| A4 slow regex stopped | PASS | Find & Replace, Apply to Fields, field Title, Regex on, Whole field only off. Typed Find `(a+)+$` and Replace `X`, both checked by zoom. The screenshot about 1 s after the last character showed the typed text and the caption "The pattern took too long and was stopped. Try a simpler one." There was no spinning cursor. The preview kept the title unchanged on both sides (`…aaab` → `…aaab`). |
| A5 normal regex works | PASS | Find ⌘A, then `a+b`: the preview after-value was `X`, and the caption was back to just "Edits the field(s) shown. Review in the list, then Save." |
| B3 slow import stopped | PASS | Selected the `word word word…` file, then Import from Filename. Pattern ⌘A, then `%a% %b% %c% %d% %e% %f% %g% %h%.x`, checked by zoom. About 1 s later the window was responsive and the caption read "The pattern took too long and was stopped. Try a simpler one." The preview row showed `— → —`, no values. |
| C2 normal import works | PASS | Selected `Band - Song.flac`. Pattern ⌘A, then `%artist% - %title%`: the preview showed `ARTIST=Band, TITLE=Song` with no "stopped" caption. I clicked Close (C3); nothing was applied. |

Run by Claude with computer use on 2026-12-13, about 20:03–20:05. There were no input problems and nothing was BLOCKED. After clicking a row in the main window, I brought Quick Actions back with Tags ▸ Quick Actions…, as the runbook's menu rule asks. Cleanup: Liner ▸ Quit Liner, with no unsaved-changes prompt.

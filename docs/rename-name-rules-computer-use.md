# Rename name rules (#38, #43): computer-use runbook

A test script for an agent driving the Mac with computer use: screenshots, clicks, typing. Run each part in order. Record each result in the table at the end.

**Before handing this over (done by Claude or the user, not the computer-use agent):** the branch is checked out, the test files exist, and the debug Liner is running. See "Setup, done beforehand".

## What is being tested

- **#38:** Rename limited names to 255 *bytes*. A long Japanese title (250 "あ" + `.flac` = 255 characters, which APFS accepts) was refused as "too long". Now the limit is 255 characters.
- **#43:** a title containing a line break, a tab and an invisible right-to-left override character went into the file name as-is. Now the line break and tab become spaces and the override is removed.

## Rules for the agent

- **Use menus, not shortcuts,** to open things. Typing into a focused text field is fine.
- **Check typed text before going on.** Zoom into the box. If it differs from the text given, select all (⌘A) and type it again.
- **Don't judge Japanese text by eye.** Use the shell check in A3 for that.
- **A failure that looks like an input problem is not a failed check.** A click that does nothing or a shortcut that doesn't arrive counts as "BLOCKED (input)", not FAIL. Record what you saw, then continue.

## Setup, done beforehand (shell, from the repository root)

```sh
git switch rename-name-rules
ls ManualTest/rename-name-rules     # control-chars.flac, japanese.flac
pkill -x Liner; make run
echo "Test folder: $(git rev-parse --show-toplevel)/ManualTest/rename-name-rules"
```
- `japanese.flac` has a Title of 250 "あ".
- `control-chars.flac` has the Title `Line one` + line break + `Line two` + tab + `Tab` + U+202E (right-to-left override) + `3pm`.

## S. Open the test folder (agent)

S1. If a "What do you tag?" sheet appears, click **Music**.

S2. Click the menu **File ▸ Open Folder…**. In the Open panel press ⇧⌘G, type the test folder path you were given, press Return, then click **Open**.
**Expect:** the list shows `control-chars.flac` and `japanese.flac`.

## A. A long Japanese title is renamed (#38)

A1. In the file list, click `japanese.flac` so only it is selected. Click the menu **File ▸ Rename Files…**.

A2. Click in the **Pattern** box, press ⌘A, and type `%title%`. Make sure **Shorten long names** is off.
**Expect:**
- The preview's new name is a long row of "あ" ending in `.flac`.
- There is no "too long" note on the row, and no "Some names are longer than macOS allows" message.
- The rename button is enabled and says it renames 1 file.

A3. Click the rename button.
**Expect:** no error. Then run in the shell:
```sh
ls ManualTest/rename-name-rules | python3 -c "import sys; [print(len(n.strip()), n.strip()[:3], n.strip()[-5:]) for n in sys.stdin]"
```
**Expect:** a line `255 あああ .flac`: 250 characters + `.flac`, exactly the limit. Python counts each "あ" as 1. `control-chars.flac` is also listed, still `18`.

## B. Control characters stay out of file names (#43)

B1. In the file list, click `control-chars.flac` so only it is selected. Click the menu **File ▸ Rename Files…**.

B2. Click in the **Pattern** box, press ⌘A, and type `%title%`.
**Expect:** the preview's new name reads `Line one Line two Tab3pm.flac`, on one line. It must not show a line break, and must not end with a reversed-looking name like `mp3…` or `calf.`.

B3. Click the rename button.
**Expect:** no error. Then run in the shell:
```sh
ls ManualTest/rename-name-rules | python3 -c "import sys; [print(repr(n.strip())) for n in sys.stdin if 'Line' in n]"
```
**Expect:** exactly `'Line one Line two Tab3pm.flac'`. Any `\n`, `\t` or `‮` in the output is a FAIL.

## Cleanup

Quit Liner with **Liner ▸ Quit Liner**. If it asks about unsaved changes, click **Don't Save**.

## Results

| Step | Result (PASS / FAIL / BLOCKED (input)) | What was seen |
|---|---|---|
| S1–S2 setup | PASS | No "What do you tag?" sheet appeared. File ▸ Open Folder…, ⇧⌘G, the path, then Open: the list showed `control-chars.flac` and `japanese.flac`. |
| A2 preview, no "too long" | PASS | `japanese.flac` selected, File ▸ Rename Files…, pattern `%title%`. The preview's new name was `ああああ…ああああ.flac` (shortened with an ellipsis in the middle by the display). There was no "too long" note, no "longer than macOS allows" message, and the button read **Rename 1 File**, enabled. Note: no **Shorten long names** switch was visible in the sheet, so I couldn't confirm it was off; it may only appear when a name is too long. |
| A3 renamed on disk | PASS | "Renamed 1 file.", no error. Shell: `255 あああ .flac` (also 755 bytes in UTF-8, in NFC form) and `18 con .flac` for control-chars.flac. |
| B2 preview on one line | PASS | `control-chars.flac` selected, File ▸ Rename Files…, pattern `%title%`. The preview read `Line one Line two Tab3pm.flac` on one line, with nothing reversed. |
| B3 renamed on disk | PASS | "Renamed 1 file.", no error. Shell: `'Line one Line two Tab3pm.flac'`, with no `\n`, `\t` or U+202E. |

Run by Claude with computer use on 2026-12-13, about 20:18–20:19. There were no input problems and nothing was BLOCKED. Side note (outside this check): the Title *tag* of control-chars still holds the line break, tab and U+202E. The Tag Panel's Title box shows only "Line one", and the list's Title column shows two lines with "Line two Tabmp3" visually reversed by the override. That's expected for #43, which only cleans file names. Cleanup: Liner ▸ Quit Liner, with no prompt. On disk the test files are now named `ああ…あ.flac` (250 × あ) and `Line one Line two Tab3pm.flac`.

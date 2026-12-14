# Invisible characters shown as symbols (#52): computer-use runbook

A test script for an agent driving the Mac with computer use: screenshots, clicks, typing. Run each part in order. Record each result in the table at the end.

**Before handing this over (done by Claude or the user, not the computer-use agent):** the branch is checked out, the test folder exists, and the debug Liner is running. See "Setup, done beforehand".

## What is being tested

Tag values can hold line breaks, tabs and invisible text-direction marks. Before #52:
- the Tag Panel showed only the first line;
- the file list showed several lines;
- a right-to-left override made the end of a value display reversed.

Now each one is shown as a symbol, on one line: line break `⏎`, tab `⇥`, right-to-left override `⟨RLO⟩`. A value that isn't edited is saved unchanged, and editing the shown text keeps the characters the symbols stand for.

## Rules for the agent

- **Use menus, not shortcuts,** to open things. Typing into a focused text field is fine.
- **Edit only in the Tag Panel** (the right-hand side), not by clicking cells in the file list.
- **Check typed text before going on.** Zoom into the box. If it differs from the text given, select all (⌘A) and type it again.
- **Don't judge invisible characters by eye.** Use the shell checks for what's in the file.
- **A failure that looks like an input problem is not a failed check.** A click that does nothing or a shortcut that doesn't arrive counts as "BLOCKED (input)", not FAIL. Record what you saw, then continue.

## Setup, done beforehand (shell, from the repository root)

```sh
git switch visible-control-chars
ls ManualTest/visible-control-chars     # control-chars.flac
pkill -x Liner; make run
echo "Test folder: $(git rev-parse --show-toplevel)/ManualTest/visible-control-chars"
```
`control-chars.flac` has:
- Title: `Line one` + line break + `Line two` + tab + `Tab` + U+202E (right-to-left override) + `3pm`;
- Comment: `First line`, `Second line`, `Third line` on three lines.

The shell check used below (run from the repository root) prints both values with their hidden characters spelled out:
```sh
ffprobe -v error -show_entries format_tags=title,comment,album -of json ManualTest/visible-control-chars/control-chars.flac | python3 -c "import json,sys; t=json.load(sys.stdin)['format']['tags']; [print(k, repr(v)) for k,v in sorted(t.items())]"
```

## S. Open the test folder (agent)

S1. If a "What do you tag?" sheet appears, click **Music**.

S2. Click the menu **File ▸ Open Folder…**. In the Open panel press ⇧⌘G, type the test folder path you were given, press Return, then click **Open**.

S3. Click `control-chars.flac` in the file list. If the Tag Panel isn't showing, click the menu **View ▸ Show Tag Panel**.

## A. Values are shown whole, on one line

A1. Look at the file list's **Title** column for the file (zoom in if needed).
**Expect:** one line reading `Line one⏎Line two⇥Tab⟨RLO⟩3pm`. Nothing displays reversed (no `mp3` at the end).

A2. Look at the Tag Panel's **Title** box.
**Expect:** the same text, `Line one⏎Line two⇥Tab⟨RLO⟩3pm`, not only `Line one`.

A3. Look at the Tag Panel's **Comment** box.
**Expect:** `First line⏎Second line⏎Third line`.

## B. Editing another field leaves these values unchanged

B1. Click in the Tag Panel's **Album** box, select all (⌘A), type `Edited Album`, and press Return.

B2. Click the menu **File ▸ Save**.

B3. Run the shell check.
**Expect** exactly:
```
album 'Edited Album'
comment 'First line\nSecond line\nThird line'
title 'Line one\nLine two\tTab‮3pm'
```

## C. Editing the shown text keeps the hidden characters

C1. Click in the Tag Panel's **Title** box. Press the End key (or click at the very end of the text), then type ` (edit)`, with a space before it. Press Return.
**Expect:** the box reads `Line one⏎Line two⇥Tab⟨RLO⟩3pm (edit)`.

C2. Click the menu **File ▸ Save**.

C3. Run the shell check.
**Expect** the title line to be exactly:
```
title 'Line one\nLine two\tTab‮3pm (edit)'
```

## Cleanup

Quit Liner with **Liner ▸ Quit Liner**. If it asks about unsaved changes, click **Don't Save**.

## Results

| Step | Result (PASS / FAIL / BLOCKED (input)) | What was seen |
|---|---|---|
| S1–S3 setup | | |
| A1 list Title on one line, not reversed | | |
| A2 Tag Panel Title whole | | |
| A3 Tag Panel Comment whole | | |
| B3 values unchanged after another edit | | |
| C1 box shows the edited text | | |
| C3 hidden characters kept after edit | | |

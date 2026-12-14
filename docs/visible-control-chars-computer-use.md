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

The test file's comments are written directly as Vorbis comments, because ffmpeg stores a comment under `DESCRIPTION`, which Liner doesn't show as Comment (run 1, A3).

The shell check used below (run from the repository root) prints the file's raw Vorbis comment keys and values, with hidden characters spelled out (`\n` line break, `\t` tab, `\u202e` right-to-left override). It reads the keys as stored, not ffprobe's renamed ones:
```sh
python3 -I - ManualTest/visible-control-chars/control-chars.flac <<'PY'
import struct, sys
d = open(sys.argv[1], 'rb').read(); p = 4
while True:
    h = d[p]; n = int.from_bytes(d[p+1:p+4], 'big')
    if h & 0x7F == 4:
        b = d[p+4:p+4+n]; v = struct.unpack('<I', b[:4])[0]; q = 8 + v
        for _ in range(struct.unpack('<I', b[4+v:8+v])[0]):
            m = struct.unpack('<I', b[q:q+4])[0]; k, _, val = b[q+4:q+4+m].decode().partition('='); print(k, repr(val)); q += 4 + m
    p += 4 + n
    if h & 0x80: break
PY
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
**Expect** these lines, in any order, among the output:
```
ALBUM 'Edited Album'
COMMENT 'First line\nSecond line\nThird line'
TITLE 'Line one\nLine two\tTab\u202e3pm'
```

## C. Editing the shown text keeps the hidden characters

C1. Click in the Tag Panel's **Title** box. Clicking selects all of its text, so first press **⌘→** (Command–Right Arrow) to move the cursor to the end. (The End key only scrolls a macOS text field; it doesn't move the cursor.) Then type ` (edit)`, with a space before it, and press Return.
**Expect:** the box reads `Line one⏎Line two⇥Tab⟨RLO⟩3pm (edit)`.

C2. Click the menu **File ▸ Save**.

C3. Run the shell check.
**Expect** the title line to be exactly:
```
TITLE 'Line one\nLine two\tTab\u202e3pm (edit)'
```

## Cleanup

Quit Liner with **Liner ▸ Quit Liner**. If it asks about unsaved changes, click **Don't Save**.

## Results

### Run 2 (A3 only, with the regenerated test file)

| Step | Result (PASS / FAIL / BLOCKED (input)) | What was seen |
|---|---|---|
| S1–S3 setup | PASS | No "What do you tag?" sheet appeared. Opened the folder via File ▸ Open Folder… and ⇧⌘G, then selected `control-chars.flac`. The Tag Panel was shown. Before the run I confirmed the regenerated file holds a real `COMMENT=First line\nSecond line\nThird line` Vorbis field. |
| A3 Tag Panel Comment whole | PASS | The Comment box showed `First line⏎Second…` on one line. The box is narrower than the text, so I clicked in and moved the cursor without typing. Start (⌘←): `First line⏎Second l`. End (⌘→): `ond line⏎Third line`. Together: `First line⏎Second line⏎Third line`, one line, with ⏎ for each line break. |

Run 2 by Claude with computer use on 2026-12-13, about 21:05–21:06. There were no input problems. Nothing was typed or saved, and Liner ▸ Quit Liner gave no prompt.

### Run 1

| Step | Result (PASS / FAIL / BLOCKED (input)) | What was seen |
|---|---|---|
| S1–S3 setup | PASS | No "What do you tag?" sheet appeared. Opened the folder via File ▸ Open Folder… and ⇧⌘G, then selected `control-chars.flac`. The Tag Panel was already shown. |
| A1 list Title on one line, not reversed | PASS | The Title cell shows one line: `Line one⏎Line two⇥T…`, cut off by the column width. I couldn't see the end in the list: dragging the column divider moved columns instead of resizing (since put back), and no hover tooltip appeared. The end of the same value is checked in A2 and isn't reversed. |
| A2 Tag Panel Title whole | PASS | The box is narrower than the text, so I scrolled it. Start: `Line one⏎Line two`. End: `…wo⇥Tab⟨RLO⟩3pm`. One line, not reversed, and more than just `Line one`. |
| A3 Tag Panel Comment whole | BLOCKED (test data) | The **Comment** box is empty because the test file has no `COMMENT` field. ffmpeg wrote the comment as Vorbis **`DESCRIPTION`**: the raw comment block holds `DESCRIPTION=First line\nSecond line\nThird line`. ffprobe reports `DESCRIPTION` as "comment", which is why the shell check looks right. To check #52 on that value anyway, I added a `description` field in the Tag Panel: it showed `First line⏎Second l…` on one line with ⏎. I removed the field again afterwards. **Fix the test file**, e.g. write `COMMENT=` with metaflac, or make ffmpeg keep the key, and rerun A3. |
| B3 values unchanged after another edit | PASS | Album was set to `Edited Album` (checked by zoom), then File ▸ Save showed "Saved 1 file.". Shell check: `ALBUM 'Edited Album'`, `TITLE 'Line one\nLine two\tTab\u202e3pm'`, `comment 'First line\nSecond line\nThird line'`. The values match exactly. Two differences from the expected text, both cosmetic: Liner writes field names in capitals, so ffprobe prints `ALBUM`/`TITLE`; and my Python prints U+202E as `\u202e` rather than the literal character. The untouched `DESCRIPTION` value was kept too. |
| C1 box shows the edited text | PASS (after an input retry) | First try: clicking the box selected all its text, and **the End key doesn't move the cursor in a macOS text field**, it only scrolls. So typing ` (edit)` replaced the whole value. Seen before Return; ⌘Z restored it and nothing was committed. Second try: ⌘→ to the end, then type ` (edit)`. End of box: `Tab⟨RLO⟩3pm (edit)`; start (⌘←): `Line one⏎Line two`. Then Return. |
| C3 hidden characters kept after edit | PASS | File ▸ Save showed "Saved 1 file.". Shell check: `TITLE 'Line one\nLine two\tTab\u202e3pm (edit)'`. The line break, tab and U+202E are all kept. |

Run by Claude with computer use on 2026-12-13, about 21:00–21:02. Cleanup: removed the added Description field (no unsaved change), restored the column order I had disturbed (File, Track, Title, Artist, Album, Year, Disc), then Liner ▸ Quit Liner with no prompt. Final file state: `ALBUM=Edited Album`, `TITLE=Line one⏎Line two⇥Tab⟨RLO⟩3pm (edit)`, `DESCRIPTION` unchanged.

**For the runbook / developer:**
- **Test file:** the "comment" is stored as `DESCRIPTION`, so A3 can't pass with the Comment box. Regenerate the file with a real `COMMENT` field, and consider checking the raw Vorbis key in the shell check instead of ffprobe's mapped name.
- **C1 wording:** replace "Press the End key" with "Press ⌘→ (Command–Right Arrow)". End only scrolls a macOS text field, and because the click selects all the text, typing then replaces the whole value.
- **Expected output in B3/C3:** after Liner saves, the keys print in capitals (`ALBUM`, `TITLE`). The runbook's expected block shows lower case.

# Multi-value fields (TAG-07, #34): computer-use runbook

A test script for an agent driving the Mac with computer use: screenshots, clicks, typing. It covers the same checks as `tag-07-multi-value-manual-verification.md`, plus setup and on-disk checks. Run each part in order. Record each result in the table at the end.

## Rules for the agent

- **Use the Tag Panel, never a file-list cell, to edit.** Clicking a cell to edit it has failed under computer use while working by hand (#80). A cell edit is not part of this test.
- **Prefer menu clicks over shortcuts.** Each step names the menu item. A shortcut is given only where it acts on a focused text field (⌘A, Return). ⇧⌘/ is known not to reach the app under computer use; it isn't used here.
- **Check typed text before pressing Return.** Some typing tools turn `\\` into `\`. After typing, zoom into the box. If it shows one backslash, select all (⌘A) and type again until it shows exactly `Alice\\Bob`.
- **A failure that looks like an input problem is not a failed check.** A click that does nothing or a shortcut that doesn't arrive counts as "BLOCKED (input)", not FAIL. Record what you saw, then continue.
- Take a screenshot after every **Expect** line and judge it against the stated text.

## Setup (shell, from the repository root)

S1. Check out the branch and reset the test files:
```sh
git switch tag-07-multi-value
rm -rf ManualTest/multi-value && mkdir -p ManualTest/multi-value
for n in a b c; do cp Fixtures/sample.flac ManualTest/multi-value/$n.flac; done
echo "Test folder: $(git rev-parse --show-toplevel)/ManualTest/multi-value"
```
Note the printed path; S4 types it.

S2. Confirm the starting state. Each file should list one line, `artist=Test Artist`. The field name may be in any letter case, here and in A5:
```sh
for n in a b c; do echo "$n:"; strings ManualTest/multi-value/$n.flac | grep -i '^artist='; done
```

S3. Quit any running Liner, then build and launch the debug app:
```sh
pkill -x Liner; make run
```
**Expect:** a Liner window opens. If a "What do you tag?" sheet appears, click **Music**.

S4. Open the test folder:
1. Click the menu **File ▸ Open Folder…**.
2. In the Open panel, press ⇧⌘G (Go to Folder). Type the path from S1 and press Return.
3. Click **Open**.
4. **Expect:** the file list shows `a.flac`, `b.flac` and `c.flac`.

S5. Make the needed views visible:
1. Open the menu **View**. If it lists **Show Tag Panel**, click it. If it lists **Hide Tag Panel**, close the menu with Escape.
2. Open **View ▸ Columns**. If **Artist** has no checkmark, click it.
3. **Expect:** a Tag Panel on the right with an **Artist** box, and an **Artist** column in the file list.

## A. Typing `\\` saves separate values

A1. In the file list, click the row `a.flac`, then hold ⌘ and click the row `c.flac`. **Expect:** both rows are highlighted, and `b.flac` is not.

A2. In the Tag Panel, click inside the **Artist** box. Press ⌘A, then type `Alice\\Bob`. Check the box shows two backslashes (see the rules), then press Return.

A3. Click the row `b.flac` (a plain click, so only it is selected). Click inside **Artist**, press ⌘A, type `Alice\\Carol`, check the backslashes, and press Return.

A4. Click the menu **File ▸ Save**.
**Expect:**
- No error message.
- No row name starts with "•" (the unsaved mark).
- The Artist column reads `Alice\\Bob` for a.flac and c.flac, and `Alice\\Carol` for b.flac.

A5. On-disk check (shell). Each file should now list two ARTIST lines:
```sh
for n in a b c; do echo "$n:"; strings ManualTest/multi-value/$n.flac | grep -i '^artist='; done
```
**Expect:**
- a.flac and c.flac: `ARTIST=Alice` and `ARTIST=Bob` on separate lines (any letter case in `ARTIST`).
- b.flac: `ARTIST=Alice` and `ARTIST=Carol` on separate lines.
- No line contains a backslash. One line holding both names means the values were not split, which is a FAIL.

## B. Lists that differ show as "Multiple values"

B1. Click the row `a.flac`, then hold ⇧ and click the row `c.flac`, so all three are selected.
**Expect:** the Artist box is empty, with grey placeholder text "Multiple values". It must not show `Alice`.

B2. Click the row `a.flac`, then hold ⌘ and click the row `c.flac`.
**Expect:** the Artist box shows `Alice\\Bob` as normal (not grey) text.

B3. With a.flac and c.flac still selected, click inside **Artist** and press Return without typing.
**Expect:** no row gets the "•" unsaved mark. Recommitting an unchanged list changes nothing.

## C. Help explains the separator

C1. Click the menu **Help ▸ Liner Help**.
**Expect:** a Liner Help window. Under **Edit tags**, the text says values are "separated by `\\` (two backslashes)". Both backslashes are shown, in a code font. A single backslash is a FAIL.

C2. Close the Help window (click its red close button).

## Cleanup (shell)

Quit the debug Liner. The test files can stay until the results are reviewed:
```sh
pkill -x Liner
```

## Results

| Step | Result (PASS / FAIL / BLOCKED (input)) | What was seen |
|---|---|---|
| S1–S5 setup | PASS | S1 and S3 were already done before the run: the test files were dated 19:48, and a fresh debug Liner was running from the dev path (pid 93750). I didn't run them myself; Claude's shell can't run `git switch` or `make run`. S2 printed one `artist=Test Artist` for each of a, b and c. S4: File ▸ Open Folder…, ⇧⌘G, the path, then Open, and the list showed `a.flac`, `b.flac`, `c.flac`. S5: the Tag Panel was already shown with an Artist box, and the Artist column was already shown, so no View changes were needed. No "What do you tag?" sheet appeared. |
| A1–A4 | PASS | A1: a.flac and c.flac highlighted, b.flac not. A2: the box showed `Alice\\Bob` with two backslashes on the first try (10 characters typed). A3: `Alice\\Carol` with two backslashes on the first try. Before saving, all three rows had the • unsaved mark. A4: File ▸ Save showed "Saved 3 files." with no error and no • marks. Artist column: a and c `Alice\\Bob`, b `Alice\\Carol`. |
| A5 on disk | PASS | a: `ARTIST=Alice` / `ARTIST=Bob`. b: `ARTIST=Alice` / `ARTIST=Carol`. c: `ARTIST=Alice` / `ARTIST=Bob`. Each value is on its own line, with no backslash. |
| B1 | PASS | All three selected (click a, ⇧-click c): the Artist box was empty, with grey "Multiple values". |
| B2 | PASS | a and c selected (click a, ⌘-click c): the Artist box showed `Alice\\Bob` in normal text. |
| B3 | PASS | Clicked in Artist and pressed Return without typing: no • mark on any row, and the status bar stayed "3 files — 2 selected". |
| C1 | PASS | Help ▸ Liner Help ▸ Edit tags: "…they are shown separated by `\\` (two backslashes), and typing `\\` between names saves them as separate values." Both backslashes were shown, in what looked like a code font. I closed it with the red button (C2). |

Run by Claude with computer use on 2026-12-13, about 19:51–19:53. There were no input problems: no step needed retyping, and nothing was BLOCKED. Cleanup: I quit Liner from Liner ▸ Quit Liner instead of `pkill`. The test files in `ManualTest/multi-value` were left as saved: a and c Artist Alice + Bob, b Artist Alice + Carol.

# Adding a field that already exists (#47): computer-use runbook

A test script for an agent driving the Mac with computer use: screenshots, clicks, typing. Run each part in order. Record each result in the table at the end.

**Before handing this over (done by Claude or the user, not the computer-use agent):** the branch is checked out, the test folder exists, and the debug Liner is running. See "Setup, done beforehand".

## What is being tested

Field names ignore case: they are stored in capitals and labelled capitalized, so `My=Key` and `MY=KEY` are the same field, labelled `My=Key`. Before #47, adding a field that was already in the Tag Panel did nothing, with no message. Now:
- while you type, a note under the box says what Add will do: add the field under its label, or that it is already in the panel, or that it will be shown again;
- adding a field already in the panel says so and puts the cursor in that field;
- adding a hidden standard field says it was shown again.

## Rules for the agent

- **Use menus, not shortcuts,** to open things. Typing into a focused text field is fine.
- **Edit only in the Tag Panel** (the right-hand side), not by clicking cells in the file list.
- **Check typed text before going on.** Zoom into the box. If it differs from the text given, select all (⌘A) and type it again.
- **A failure that looks like an input problem is not a failed check.** A click that does nothing or a shortcut that doesn't arrive counts as "BLOCKED (input)", not FAIL. Record what you saw, then continue.

## Setup, done beforehand (shell, from the repository root)

```sh
git switch custom-field-duplicate
ls ManualTest/custom-field-duplicate     # song.flac
pkill -x Liner; make run
echo "Test folder: $(git rev-parse --show-toplevel)/ManualTest/custom-field-duplicate"
```

## S. Open the test folder (agent)

S1. If a "What do you tag?" sheet appears, click **Music**.

S2. Click the menu **File ▸ Open Folder…**. In the Open panel press ⇧⌘G, type the test folder path you were given, press Return, then click **Open**.

S3. Click `song.flac` in the file list. If the Tag Panel isn't showing on the right, click the menu **View ▸ Show Tag Panel**.
**Expect:** the Tag Panel shows the fields (Title, Artist, …) and, near the bottom, a **Fields** section with a "Field name" box and an **Add** button. Scroll the panel down if needed.

## A. The label is shown while typing

**Starting state:** if the panel already has a `My=Key` field from an earlier run, right-click it, choose **Remove Field**, and note that in the results.

A1. Click in the **Field name** box and type `MY=KEY`.
**Expect:** a small note under the box reads `Adds “My=Key”: field names ignore case.`

A2. Click **Add**.
**Expect:**
- A field labelled `My=Key` appears in the Tags list.
- The cursor is in that field's box (it has the blue focus ring).
- The "Field name" box is empty, and no note is under it.

## B. Adding the same field again (the #47 case)

B1. Click in the **Field name** box and type `my=key`.
**Expect:** while typing, the note already reads `“My=Key” is already in this panel.`

B2. Click **Add**.
**Expect:**
- The note still reads `“My=Key” is already in this panel.`
- There is still only one `My=Key` field.
- The cursor is in the `My=Key` field's box.

B3. Click in the **Field name** box and type `title`.
**Expect:** while typing, the note reads `“Title” is already in this panel.`

B4. Click **Add**.
**Expect:** the panel scrolls to the Title field if needed, and the cursor is in the Title box.

## C. A hidden standard field is shown again

C1. Right-click the **Comment** field's label or box in the Tag Panel and choose **Hide Field**.
**Expect:** the Comment field disappears from the panel.

C2. Click in the **Field name** box and type `comment`.
**Expect:** while typing, the note reads `Shows “Comment” again.`

C3. Click **Add**.
**Expect:**
- The note reads `Showed “Comment” again.`
- The Comment field is back, and the cursor is in its box.

## Cleanup

1. Right-click the `My=Key` field and choose **Remove Field**.
2. Quit Liner with **Liner ▸ Quit Liner**. If it asks about unsaved changes, click **Don't Save**.

## Results

### Run 2

| Step | Result (PASS / FAIL / BLOCKED (input)) | What was seen |
|---|---|---|
| S1–S3 setup | PASS | No "What do you tag?" sheet appeared. Opened the folder via File ▸ Open Folder… and ⇧⌘G, then selected `song.flac`. The Tag Panel was shown, with the Fields section ("Field name", **Add**) at the bottom after scrolling. Starting state: no `My=Key` field was present (run 1's cleanup removed it), so nothing needed removing. |
| A1 note while typing | PASS | Typed `MY=KEY`: the note read `Adds “My=Key”: field names ignore case.` |
| A2 field added and focused | PASS | After Add, a field labelled `My=Key` appeared below Copyright with the blue focus ring in its box. The Field name box was empty, with no note. |
| B1 "already" note while typing | PASS | Typed `my=key`: before clicking Add, the note read `“My=Key” is already in this panel.` |
| B2 one field, focused | PASS | After Add, the note still read `“My=Key” is already in this panel.`, there was one `My=Key` field, and the cursor was in its box. |
| B3 Title note while typing | PASS | Typed `title`: the note read `“Title” is already in this panel.` |
| B4 Title: scroll, focus | PASS | After Add, the panel scrolled to the top and the cursor was in the Title box, with `Liner Sample` selected. |
| C1 Comment hidden | PASS | Right-click Comment ▸ **Hide Field**: the Comment row disappeared. |
| C2 "Shows … again" while typing | PASS | Typed `comment`: the note read `Shows “Comment” again.` |
| C3 "Showed … again", focused | PASS | After Add, the note read `Showed “Comment” again.`, and Comment was back between Composer and Copyright with the cursor in its box. |

Run 2 by Claude with computer use on 2026-12-13, about 20:49–20:51, against the rebuilt debug Liner. There were no input problems and nothing was BLOCKED. Cleanup: removed `My=Key` (right-click ▸ Remove Field), then Liner ▸ Quit Liner, with no unsaved-changes prompt. Nothing was saved to `song.flac`.

### Run 1 (before the wording change)

Labels show stored names capitalized (`My=Key`), but the typing note then promised `MY=KEY`, so A2 and B1 failed on text only; the note also didn't warn about an existing field before Add. Fixed: the note uses the label, says case is ignored, and warns while typing. Steps below are run 1's numbering.

| Step | Result (PASS / FAIL / BLOCKED (input)) | What was seen |
|---|---|---|
| S1–S3 setup | PASS | No "What do you tag?" sheet appeared. Opened the folder via File ▸ Open Folder… and ⇧⌘G, then selected `song.flac`. The Tag Panel was already shown, and the Fields section with "Field name" and **Add** was at the bottom. **Starting-state note:** the panel already had a `My=Key` row, and a Copyright row, left from earlier test runs; song.flac has no such tag. I removed `My=Key` (right-click ▸ Remove Field) before A, so A tested a new field. |
| A1 capitals note while typing | PASS | Typed `My=Key`: the note under the box read `Adds “MY=KEY”: field names are capitals.` (The typed text is right-aligned in the box.) |
| A2 field added and focused | FAIL (text only) | Clicking Add added the field, with the blue focus ring in its box. The Field name box was empty, with no note. **But the label reads `My=Key`, not `MY=KEY`** as the Expect line says, and as the A1 note promised. Other added fields are shown title-cased too (`Copyright`), so this is probably display formatting of the stored `MY=KEY`. Either the label or the runbook/note wording should be made to match. |
| B1 "already in this panel", focused | FAIL (text only) | Typed `MY=KEY`, then Add: there was still exactly one field, with the cursor in its box. **But the note reads `“My=Key” is already in this panel.`**, not `“MY=KEY”`. This is the same casing difference as A2, and the behavior is correct. |
| B2 Title: note, scroll, focus | PASS | Typed `title`; while typing, the note read `Adds “TITLE”: field names are capitals.` (it doesn't yet know Title is already shown). After Add, the panel scrolled to the top, the cursor was in the Title box with its text selected, and the note at the bottom read `“Title” is already in this panel.` I scrolled down to read it. |
| C1 Comment hidden | PASS | Right-click Comment ▸ **Hide Field**: the Comment row disappeared. |
| C2 "Showed … again", focused | PASS | Typed `comment` (the note while typing read `Adds “COMMENT”…`). After Add, the note read `Showed “Comment” again.`, and Comment was back between Composer and Copyright, with the cursor in its box. |

Run by Claude with computer use on 2026-12-13, about 20:43–20:44. There were no input problems and nothing was BLOCKED. Cleanup: removed `My=Key` (right-click ▸ Remove Field), then Liner ▸ Quit Liner, with no unsaved-changes prompt. Nothing was saved to `song.flac`.

**For the developer:**
- **Casing in labels and notes.** A2 and B1 behave correctly, but the label and the "already in this panel" note show `My=Key`, while the typing note says `MY=KEY`. Pick one: show stored names in capitals everywhere, or update the runbook and the typing note.
- **Typing note for existing fields.** While typing a name of a field that's already shown (`title`, `comment`), the note still says "Adds “TITLE”…". It could say it's already in the panel before Add is clicked. This is minor.

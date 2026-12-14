# Adding a field that already exists (#47): computer-use runbook

A test script for an agent driving the Mac with computer use: screenshots, clicks, typing. Run each part in order. Record each result in the table at the end.

**Before handing this over (done by Claude or the user, not the computer-use agent):** the branch is checked out, the test folder exists, and the debug Liner is running. See "Setup, done beforehand".

## What is being tested

Field names are stored in capitals, so `My=Key` and `MY=KEY` are the same field. Before #47, adding a field that was already in the Tag Panel did nothing, with no message. Now:
- while you type a name with lowercase letters, a note under the box shows the capitalized name;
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

## A. The capitalized name is shown while typing

A1. Click in the **Field name** box and type `My=Key`.
**Expect:** a small note under the box reads `Adds “MY=KEY”: field names are capitals.`

A2. Click **Add**.
**Expect:**
- A field labelled `MY=KEY` appears in the Tags list.
- The cursor is in that field's box (it has the blue focus ring).
- The "Field name" box is empty, and no note is under it.

## B. Adding the same field again (the #47 case)

B1. Click in the **Field name** box and type `MY=KEY`. Click **Add**.
**Expect:**
- A note under the box reads `“MY=KEY” is already in this panel.`
- There is still only one `MY=KEY` field.
- The cursor is in the `MY=KEY` field's box.

B2. Click in the **Field name** box and type `title`. Click **Add**.
**Expect:** the note reads `“Title” is already in this panel.`, the panel scrolls to the Title field if needed, and the cursor is in the Title box.

## C. A hidden standard field is shown again

C1. Right-click the **Comment** field's label or box in the Tag Panel and choose **Hide Field**.
**Expect:** the Comment field disappears from the panel.

C2. Click in the **Field name** box, type `comment`, and click **Add**.
**Expect:**
- The note reads `Showed “Comment” again.`
- The Comment field is back, and the cursor is in its box.

## Cleanup

1. Right-click the `MY=KEY` field and choose **Remove Field**.
2. Quit Liner with **Liner ▸ Quit Liner**. If it asks about unsaved changes, click **Don't Save**.

## Results

| Step | Result (PASS / FAIL / BLOCKED (input)) | What was seen |
|---|---|---|
| S1–S3 setup | | |
| A1 capitals note while typing | | |
| A2 field added and focused | | |
| B1 "already in this panel", focused | | |
| B2 Title: note, scroll, focus | | |
| C1 Comment hidden | | |
| C2 "Showed … again", focused | | |

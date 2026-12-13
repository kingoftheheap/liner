# Liner hand checks: unsaved-changes guard (#50), Keychain prompt (#48), PR 3b, merged chapters (#39)

For a computer-use agent. Click, type and read the screen; no audio is needed.
Record pass or fail for every numbered step. For a fail, write the step number and what you saw.

## Rules
- Use only the copy of Liner named below, and only the folders in `~/Desktop/liner-checks`.
- Don't edit any file in the Liner repository checkout.
- **If a macOS Keychain password prompt appears at any point, stop.** Don't type a password, and don't click Deny. Write down which step you were on and ask the user. A prompt when Settings opens is a failure of check 2.
- Don't press ⌘S unless a step says to.
- "Make an edit" means: click one file row, click the **Title** field in the Tag Panel on the right, type `Edited`, and press **Return**. Expected: the status bar at the bottom shows `1 unsaved`.

## 0. Setup
1. In Terminal, quit any running Liner: `pkill -x Liner`
2. Launch the check build. **Use this exact command every time a step says "relaunch":**
   ```
   open .worktrees/checks/DerivedData/Build/Products/Debug/Liner.app
   ```
   Run it from the repository root. That worktree held the five branches merged together (#50, #48, PR 3b, #39, #43) and was removed after they merged. To rerun these checks, build the commit under test with `xcodebuild -project Liner.xcodeproj -scheme Liner -derivedDataPath DerivedData build` and open `DerivedData/Build/Products/Debug/Liner.app` instead.
   - Expected: the Liner library window opens. If a "What do you tag most?" sheet appears, click **Music**.
   - Don't relaunch from the Dock; the Dock may open a different copy.
3. The test folders are already in `~/Desktop/liner-checks`:
   - `GuardA` (`a1.mp3`, `a2.mp3`) and `GuardB` (`b1.mp3`, `b2.mp3`)
   - `pr3b-check` (3 sample files)
   - `notes.txt` (a non-audio file)
   - `arcane-merged` (an audiobook, 57 files; chapters 10 and 11 are joined into `an-arcane-inheritance-10.mp3`)
4. "Open a folder" below means: click the toolbar button **Open**, go to `Desktop/liner-checks`, select the folder, and click **Open**.

---

## 1. Unsaved changes are no longer lost without asking (#50)

The prompt is an alert with the title `Do you want to save the changes you made?`, the message `Your changes will be lost if you don't save them.`, and the buttons **Save** (highlighted), **Don't Save** and **Cancel**. macOS 15+ stacks them vertically in that order.

### 1A. No changes: nothing asks
1. Open `GuardA`. Expected: 2 files, no prompt.
2. Open `GuardB`. Expected: B's files load, no prompt.
3. Drag the `GuardA` folder from Finder onto the file list. Expected: 4 files listed, no prompt.
4. Press **⌘W**. Expected: the window closes with no prompt. Relaunch with the setup command. Expected: the window comes back.
5. Press **⌘Q**. Expected: Liner quits, no prompt. Relaunch.

### 1B. Open Folder
1. Open `GuardA`. Make an edit on `a1.mp3`.
2. Open `GuardB`. Expected: after the folder picker closes, the alert appears as a sheet on the library window.
3. Click **Cancel**. Expected: `GuardA` still listed, status bar still `1 unsaved`.
4. Open `GuardB` again, then press **Esc**. Expected: same as step 3.
5. Open `GuardB` again and click **Don't Save**. Expected: `GuardB` loads, no "unsaved" in the status bar. Open `GuardA`. Expected: no prompt; `a1.mp3`'s Title is not `Edited`.
6. Make an edit on `a1.mp3`. Open `GuardB` and click **Save**. Expected: a message `Saved 1 file.`, then `GuardB` loads. Open `GuardA`. Expected: `a1.mp3`'s Title is `Edited`.
7. Click `a2.mp3`, click the Title field, type `Typed` and **don't** press Return. Open `GuardB`. Expected: the same alert. Click **Save**. Open `GuardA`. Expected: `a2.mp3`'s Title is `Typed`.

### 1C. Drag and drop
1. Open `GuardA`. Make an edit on `a1.mp3`.
2. Drag the `GuardB` folder from Finder onto the list. Expected: the same alert.
3. Click **Cancel**. Expected: still 2 files, `1 unsaved`.
4. Drag `GuardB` again and click **Don't Save**. Expected: 4 files, nothing unsaved; `a1.mp3`'s Title is back to its saved value.
5. Make an edit on `a1.mp3`, typing `Dropped` as the Title. Drag `GuardB` again and click **Save**. Expected: `Saved 1 file.`, 4 files; `a1.mp3`'s Title is `Dropped`.

### 1D. Closing the window
1. Open `GuardA`. Make an edit.
2. Click the red close button. Expected: the alert; the window stays open.
3. Click **Cancel**. Expected: the window stays open, `1 unsaved`.
4. Press **⌘W**, then click **Don't Save**. Expected: the window closes. Relaunch. Expected: `GuardA` listed, nothing unsaved, and the edited Title back to its saved value.
5. Make an edit, typing `Closed` as the Title. Press **⌘W** and click **Save**. Expected: the window closes. Relaunch. Expected: the Title is `Closed`.
6. Make an edit. Press **⇧⌘A** (Quick Actions) and **⇧⌘N** (Number Tracks). Click the library window, then press **⌘W**. Expected: the alert appears on the library window. Click **Save**. Expected: the library window and both panels close. Relaunch.

### 1E. Quit
1. Open `GuardA`. Make an edit.
2. Press **⌘Q**. Expected: the alert on the library window; Liner keeps running.
3. Click **Cancel**. Expected: Liner keeps running, `1 unsaved`.
4. Press **⌘Q** and click **Don't Save**. Expected: Liner quits. Relaunch and open `GuardA`. Expected: the edit was not saved.
5. Make an edit, typing `Quit` as the Title. Press **⌘Q** and click **Save**. Expected: Liner quits. Relaunch and open `GuardA`. Expected: the Title is `Quit`.
6. Make an edit. Press **⌘M** to minimize the window, then choose **Liner ▸ Quit Liner** from the menu bar. Expected: the window comes back from the Dock and shows the alert. Click **Cancel**.
7. Press **⇧⌘A** so Quick Actions is in front, then press **⌘Q**. Expected: the library window comes forward with the alert. Click **Cancel**. Close Quick Actions.
8. Click the toolbar **Get Tags** button so its sheet opens, then press **⌘Q**. Expected: nothing happens (macOS ignores Quit while a sheet is open), Liner keeps running and Get Tags is still open. Click **Cancel** in Get Tags, then press **⌘Q**. Expected: the alert. Click **Cancel**.
9. Right-click Liner's Dock icon and choose **Quit**. Expected: the alert. Click **Don't Save**. Expected: Liner quits. Relaunch.

### 1F. More cases
1. Open `GuardA`, make an edit, press **⌘W**, click **Don't Save**, then press **⌘Q** right away. Expected: Liner quits with no second prompt. Relaunch.
2. Open `GuardA`, make an edit, then open `GuardB` so the alert is showing. Choose **Liner ▸ Quit Liner**. Expected: nothing happens, and the Open Folder alert stays. Click **Cancel**.
3. Press **⌘H** to hide Liner, then right-click the Dock icon and choose **Quit**. Expected: Liner comes back with the alert on the library window. Click **Cancel**.
4. Click the toolbar **Reload** button. Expected: the older dialog `Discard unsaved changes?` with **Reload** and **Cancel**, not the new alert. Click **Cancel**.
5. Click the toolbar **Save** button so nothing is unsaved.

---

## 2. Settings opens without a Keychain password prompt (#48)

1. Press **⌘,** (or click the toolbar gear **Settings**).
   - Expected: **no Keychain password prompt.**
   - Find the section **Online Sources**.
     - If the status reads `Token set`: the token box is empty with the placeholder `Saved. Paste a new token to replace it.`, **Remove Token** is enabled, and **Save Token** is greyed out.
     - If it reads `No token set`: the placeholder is `Paste a Discogs token`, and **Remove Token** is greyed out.
   - The caption `Create a personal access token at discogs.com → Settings → Developers.` is under the box.
2. Close Settings and open it again. Expected: still no prompt.
3. Click **Manage Custom Sources…**. Select any source. Expected: no prompt. If its editor shows a secret box, it is empty, and the buttons read **Save Secret** and **Remove Secret**. Close the window.
4. Open `GuardA` and click the toolbar **Get Tags** button. Expected: no prompt when the sheet opens. If step 1 said `Token set`, **Discogs** is in the **Source** picker.
5. Only if `Token set`: choose **Discogs**, type `Abbey Road`, and click **Search**.
   - Expected: at most **one** Keychain prompt. It can appear as soon as **Discogs** is chosen, because choosing a source runs a search straight away. **Stop and ask the user** if it appears (it needs their password).
   - After the user allows it, results appear. A second search shows no prompt.
6. Click **Cancel** in Get Tags.
- Don't click **Remove Token**.

---

## 3. Layout, wording and plural text (PR 3b)

Open `pr3b-check`. Expected: 3 files.

### 3A. Layout
1. Click the toolbar **Rename** button. Drag the sheet's bottom-right corner outward. Expected: the sheet grows. Dragging back inward stops at about its original size.
2. In Rename, hover over a file name in the old-name column and in the new-name column. Expected: if a name is cut off, the middle is cut ("sam…mp3") so the extension stays visible, and a tooltip shows the full name. Click **Cancel**.
3. Click the toolbar **Get Tags** button and drag its bottom-right corner outward. Expected: the sheet grows, and it can't shrink below its original size. Click **Cancel**.
4. Press **⌘,**. Expected: Settings shows grouped boxes with rounded backgrounds (**Tagging**, **Online Sources**, **Custom Sources**). Nothing is cut off, and there is no scroll bar and no large empty area. Drag the bottom edge of Settings upward. Expected: the window doesn't get shorter than its content, and **Manage Custom Sources…** stays visible. Close Settings.
5. Click the **Columns** toolbar menu and turn on **Year**, then open it again and turn on **Disc**. Click the first file and type `3` in the Tag Panel **Track** field, then press Return. Click the second file, type `12` in **Track**, and press Return.
   - Expected: Track, Year and Disc values are right-aligned, and digits line up ("3" sits under the "2" of "12").
   - Title, Artist, Album and the file name stay left-aligned.
6. Press **⇧⌘A**. Click **Find & Replace**. Drag the panel narrower, then hover over a cut-off file name. Expected: a tooltip with the full name. Close the panel.
7. Press **⇧⌘N**. Hover over a file name in the preview. Expected: a tooltip with the full name. Close the panel.

### 3B. Wording
1. Press **⌘,**. Expected: the section is titled **Online Sources** (not "Tag Sources"). The Custom Sources caption says "built-in sources" (not "starters"), for example `0 custom sources defined, plus 2 built-in sources.`.
2. Click **Manage Custom Sources…**. Expected: the first list section is **Built-in Sources** (not "Starters"). Close the window and Settings.
3. Press **⇧⌘E**. Click **+** to add a saved edit. Open the **Add Action** menu.
   - Expected, in this order: `Set Value`, `Change Case`, `Find & Replace`, `Copy / Move Field`, `Import from Filename`, `Remove Field`, `Merge Fields`, `Split Field`, `Import Cover`.
4. Add **Merge Fields**, **Split Field** and **Import from Filename**.
   - Expected: each row's title matches the menu, isn't cut off, and sits on its own line above the row's controls.
   - The first control in every row starts at the same horizontal position, and no control is cut off at the panel's right edge.
   - Click inside the Merge Fields separator box (it shows `-`), press **⌘A**, then **Delete**. Expected: the box shows the placeholder `Separator`, and the row is still there.
5. Select the new saved edit and click **−** to delete it (confirm). Click **Done**.
6. Press **⇧⌘A**. Expected: the header reads `Applies to all 3 files` (nothing selected) or `Applies to 1 selected file`. It no longer starts with "Quick Action —". Click **Find & Replace**. Expected: a toggle reads `Use $1 groups`. Close the panel.
7. Hover over the toolbar **Tag Panel** button. Expected: the tooltip `Show or hide the Tag Panel`.
8. If a guide bar shows above the list, its steps read `Get Tags`, `Save`, `Rename`. If none shows, skip this step.

### 3C. Plural text
1. With 3 files and none selected, look at the status bar. Expected: `3 files`. Select one file. Expected: `3 files — 1 selected`.
2. With one file selected, click **Rename**. If its button shows a count, it reads `Rename 1 File`. Select all (**⌘A**) and reopen. Expected: `Rename 3 Files`. Click **Cancel**.
3. Deselect all files (**⌘-click** the selected rows). Press **⇧⌘E**, select the built-in example under **Examples**, and click **Run**. Expected: the dialog title is `Run on all 3 files?`. Click **Cancel**, then **Done**.

### 3D. Small fixes
1. Drag `~/Desktop/liner-checks/notes.txt` from Finder onto the file list. Expected: the drop is refused (the icon slides back), the list doesn't reload, and no prompt appears.
2. Make an edit, then drag `notes.txt` onto the list again. Expected: refused, and no prompt.
3. Still with the unsaved edit, drag `GuardB` onto the list. Expected: the Save / Don't Save / Cancel alert. While it shows, drag `notes.txt` onto the list. Expected: refused, and no second alert. Click **Cancel**.
4. Select a file. Drag the divider between the list and the Tag Panel to the right until the Tag Panel stops shrinking. Expected: the cover buttons `Set…`, `Paste`, `Export…` and `Remove` are all fully readable (they may wrap onto two rows). Widen the panel again.
5. Click the toolbar **Reload** and confirm **Reload** to discard the test edits.

---

## 4. A file holding two chapters gets both chapter names (#39)

Before the change, the merged file got only its first chapter's name with a length warning, and its second chapter was listed as unmatched.

1. Open `arcane-merged`. Expected: 57 files listed.
2. Click the toolbar **Get Tags** button. Set **Source** to **Audible (audiobooks)**. If the search box is empty, type `An Arcane Inheritance`. Click **Search**. Click the matching book in the results.
   - Expected: a preview with one row per file. There is no "These files don't line up…" message and no "Each file holds several chapters." message.
   - If one of those messages appears, or the book is not found, write that down and skip to step 6.
3. Find the row for `an-arcane-inheritance-10.mp3`.
   - Expected: its title shows two chapter names joined by an en dash, for example `Chapter 4 – Chapter 5` (Audible numbers chapters from 1, so they do not match the file number).
   - There is no orange warning triangle, and its checkbox is ticked.
   - The length column shows two close values, both about 41 minutes.
4. Look at the rows just before and after it (`-09` and `-12`). Expected: each shows one chapter title with no warning triangle.
5. Look below the list. Expected: no "Unmatched tracks:" line naming either joined chapter.
6. Click **Cancel**. Don't apply.

---

## 5. Cleanup
1. Quit Liner (**⌘Q**). If the alert appears, click **Don't Save**.
2. Leave `~/Desktop/liner-checks` in place. The user will delete it.

## 6. Report
Write a table with one row per numbered step (for example `1B.3 | pass`), and a short note for every fail or skip.

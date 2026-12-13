# First-launch wizard and step guide: manual verification

Run on the Mac host with the app built (`make run`). Use a copy of the sample audiobook folder, never the original.

## Steps

1. Reset first launch. Run `defaults delete app.local.liner.Liner onboarding.taggingMode` and `defaults delete app.local.liner.Liner onboarding.showGuide`. Ignore "does not exist" errors.
2. Launch Liner. Expect: the "What do you tag?" sheet with "Audiobooks" and "Music" buttons.
3. Choose "Audiobooks". Expect: the sheet closes.
4. Quit Liner and launch it again. Expect: no wizard.
5. Open a folder (File > Open Folder…) containing audio files. Expect: the step guide bar shows three steps: "Get Tags", "Save (⌘S)", "Rename".
6. Click step 1 ("Get Tags …") in the bar. Expect: the Get Tags window opens. Pick a result, click "Apply". Expect: step 1 is ticked.
7. Click step 2 ("Save (⌘S)") in the bar. Expect: the files are saved and step 2 is ticked. (Step 2 is greyed out while there is nothing to save.)
8. Click step 3 ("Rename …") in the bar. Expect: the Rename window opens, with the starting pattern is `%track%. %chaptertitle%`. Run the rename. Expect: step 3 is ticked, the bar shows "Done", then the bar hides.
9. Open another folder. Expect: the bar is back with no ticks.
10. Click ✕. Expect: the bar hides until the next folder is opened.
11. Open a folder. Click "Don't show again" in the bar. Expect: the bar stays hidden for later folders.
12. Open Settings (⌘,) > Tagging and turn on "Show step guide after opening a folder". Open a folder. Expect: the bar is back.
13. In Settings > Tagging, switch the mode to Music. Expect: the bar labels change at once to the music variants ("album", "track", "Track. Title preset").
14. Narrow the window to its minimum width. Expect: the bar's buttons stay fully visible; long step labels may end in … and show the full text on hover.

## Report

For each step, write pass or fail. For any fail, note what differed from "Expect".

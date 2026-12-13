# Saved Edits manual verification

Setup: open a folder with a few audio files; choose Audiobooks in Settings -> Tagging.

1. Look at the toolbar. Expected: the menu is labelled "Saved Edits", and "Audiobook cleanup (Example)" is listed first, then a divider, then "Manage Saved Edits…".
2. Select one file and run the example from the menu. Expected: Genre becomes "Audiobook", Comment is removed, and no error appears. Press Cmd-Z. Expected: the tag changes are undone.
3. Open "Manage Saved Edits…". Expected: the example sits under "Examples" with a lock icon; selecting it shows its name, then (above the steps) a lock with the line "This example can't be changed. Duplicate it to make your own copy." and a Duplicate button, then its actions with disabled controls; the minus button is disabled. Run is the blue button in the footer.
   - With no saved edits of your own, "Your Saved Edits" shows the grey line "None yet. Duplicate the example, or click +.", and clicking it selects nothing.
4. Click Duplicate. Expected: "Audiobook cleanup" appears under "Your Saved Edits", is selected, and is editable. Click Duplicate on the example again. Expected: "Audiobook cleanup 2" appears at the top.
5. Open Settings and switch to Music. Expected: the example changes to "Album cleanup (Example)" in both the toolbar menu and the sheet (reopen the sheet; if it was open with the old example selected, the selection moves to the first of your saved edits without a crash).
6. Quit and relaunch. Expected: both duplicates are still there, and `~/Library/Application Support/Liner/ActionGroups.json` contains no group named "... (Example)".

# M8 PR 3a: what you see and click (short design)

## Intent
The M8 UI/UX audit (`docs/m8-uiux-audit.md`) group D, plus the items the user deferred while approving PRs #45 and #46. Liner is quiet when it shouldn't be: the window is blank with no folder, Save gives no sign it worked, greyed-out buttons don't say why, and toolbar icons have no names. This PR makes each of those visible. Layout, wording and localization are PR 3b.

## Decisions (user)
- PR 3 is split: 3a (this) is states, feedback and the toolbar; 3b is layout, wording and localization.
- Text under every toolbar icon (the standard macOS "Icon and Text" toolbar), with the toolbar regrouped so nothing is cut off at the narrowest window.
- The user runs the deferred PR 2 hand checks (window position, looks, VoiceOver) as part of this PR's hand check; anything found is fixed here.

## Approaches (my calls, stated for correction)
- **Toolbar text:** set the window's `NSToolbar.displayMode = .iconAndLabel` through the existing library-window marker. Fallback if SwiftUI resets it: `.labelStyle(.titleAndIcon)` (text beside the icon). Regroup into three groups, left to right: **Files** (Open, Reload), **Tags** (Get Tags, Number, Quick Actions, Saved Edits), **Finish** (Rename, Save), with Columns and Tag Panel last. At the 820 pt minimum width macOS moves whatever doesn't fit into its » overflow menu, so nothing is clipped.
- **Success feedback:** a short message in the existing status bar at the bottom of the window ("Saved 12 files.", "Renamed 12 files.", "Applied to 12 files — review, then Save."), shown for 4 seconds, then the normal status returns. Rejected: a floating banner, which macOS apps rarely use and which would cover the file list.
- **"Why is this greyed out":** inside sheets, a one-line grey caption next to the disabled button; on toolbar buttons, the tooltip says why when disabled.

## Goals (the behavior a user should see)
1. **Toolbar:** every icon has its name underneath, grouped as above; the Saved Edits menu and "Manage Saved Edits…" work with no folder open (running a saved edit still needs files), so a new user can see the example.
2. **Empty states:**
   - No folder: the file list shows "Open a folder (⌘O) or drop audio files here." with an Open Folder button.
   - The Tag Panel says "No folder open" with no folder, and today's "No Selection" once files are loaded.
3. **Success feedback** after Save, Rename, Apply (Number, Quick Actions, Get Tags) and running a saved edit, as above.
4. **Busy and disabled states:**
   - While files load, the toolbar and menu commands that need files are disabled.
   - Disabled buttons say why: Rename ("Nothing to rename: every name already matches."), Apply in Number and Quick Actions ("No changes to apply."), the guide's Save step ("Nothing to save yet."), toolbar items with no folder ("Open a folder first."), an empty saved edit in the menu ("<name> has no steps").
5. **Get Tags messages:**
   - Loading shows "Searching…" / "Loading release…" next to the spinner, and the results list can't be clicked during a load.
   - "No matches." adds a hint: "Try fewer words, or search by album or book title only."
   - Errors say what happened: not found ("No results from <source>."), bad response ("<source> sent a response Liner couldn't read."), 4xx ("<source> refused the request (<code>)."), 5xx ("<source> had a server error (<code>). Try again later."), no connection ("Couldn't reach <source>. Check your internet connection.").
6. **Smaller fixes:**
   - Settings shows one status line for the Discogs token, not two.
   - Cover Paste is disabled when the clipboard has no image; a drop that isn't an image says so.
   - Custom source tester: "Fix N validation errors above" names the first error, and an HTTP error or "no candidates" gives one line on what to check.
   - Duplicating your own saved edit names the copy "<name> 2" (then 3…), like the example, instead of "<name> copy".
   - After a failed save in the custom source editor, switching to another source asks first instead of dropping the draft.

## Non-goals
- Sheet resizing, column alignment, truncation tooltips, naming consistency, localization (PR 3b).
- The custom source tester testing the release request (a feature, not polish).
- No new features.

## Left to the builder
- Exact wording beyond what is listed (short, plain, says what to do).
- Tests: app tests for the success-message model state (set, then cleared), the disabled-reason strings where they come from the model, duplicate numbering, and Get Tags error mapping (`SourceError` → message). Views are checked by hand with a new `docs/m8-states-manual-verification.md`, which also carries the deferred PR 2 checks (`docs/m8-a11y-manual-verification.md` 17–24).

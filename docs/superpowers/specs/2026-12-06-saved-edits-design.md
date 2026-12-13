# Saved Edits: rename and built-in example (short design)

## Intent
"Action Groups" says nothing to a new user about what the feature is for. An action group is a saved, reusable list of tag edits that you run in one click on the selected files, or on all of them. The user picked a plain name, **Saved Edits**, and wants a ready-made example on every install. The example shows what the feature does and gives a starting point to copy.

## Decisions (user)
- Visible name: **Saved Edits**. The user also considered "Custom Edits" and "Custom Presets". Both were rejected because they clash with existing words: Rename already has presets ("Audiobook preset"), and the app has Custom Sources and custom fields.
- The example is **read-only** (approach A). It can be run, but not edited or deleted. Duplicate makes an editable copy. This is the same pattern as the Custom Sources starters (iTunes, Deezer).
- The example matches the tagging mode chosen in the first-launch wizard, and switching the mode in Settings swaps it:
  - **Audiobook cleanup (Example)**:
    1. Set Genre to `Audiobook`.
    2. Remove Comment.
  - **Album cleanup (Example)**:
    1. Change Title to Title Case.
    2. Remove Comment.
  - The cover step (`Import cover from cover.jpg`) was removed after the hands-on check: most folders have no `cover.jpg`, so the example showed an error on first run, and Get Tags already sets the cover.
  - A proposed "copy Artist into Album Artist (blank fields only)" step was dropped. Copy Field always overwrites the destination, so it would clobber an Album Artist set by Get Tags. The user agreed to drop it if no blank-only option existed.

## Approaches
- **A. Read-only built-in example. Chosen.** It is always available as a reference, and it reuses the starter pattern. Customizing costs one click (Duplicate).
- B. A normal saved edit, created once on first launch. Rejected: once it is deleted or changed, the template is gone for good.

## Design
- **Rename (visible text only):**
  - The toolbar menu becomes "Saved Edits".
  - "Manage Groups…" becomes "Manage Saved Edits…", along with the sheet title.
  - Buttons and confirmations follow: "Delete Saved Edit", `Delete "<name>"?`.
  - Help text, the manual scripts and the CLAUDE.md wording change to match.
  - The alert title "Couldn't Save Action Groups" becomes "Couldn't Store Saved Edits" (my call).
  - Code type names (`ActionGroup`, `ActionGroupStore`, the file on disk) stay, so stored groups keep loading.
- **Example:**
  - Defined in code as app policy, next to `TaggingMode`, with a fixed id per mode.
  - Never written to the saved-edits file, and not counted as one of the user's saved edits.
  - Listed first in the manager under an "Examples" heading, with a lock icon. Its action rows are shown but disabled, and Delete is disabled.
  - In the toolbar menu it is listed first and runs like any saved edit.
  - Duplicate creates a normal, editable saved edit named without "(Example)", e.g. "Audiobook cleanup", or "Audiobook cleanup 2" if taken.
  - With no tagging mode chosen (only before the wizard is answered), no example is shown.
- Existing installs also get the example. It is built in, not seeded, so there is no "new install only" logic.

## Non-goals
- No new action types and no "blank fields only" copy option.
- No import/export (AG-05 is still deferred).
- No other wording changes. Those stay in M8 PR 3.

## Left to the builder
- Where the example definitions live (an app file beside `TaggingMode`), and how the manager and menu merge examples with user groups.
- Tests (app tests):
  - each mode yields its example
  - the example is never persisted
  - Duplicate persists an editable copy
  - the model refuses to delete or edit an example
  - running the audiobook example writes Genre and clears Comment on disk

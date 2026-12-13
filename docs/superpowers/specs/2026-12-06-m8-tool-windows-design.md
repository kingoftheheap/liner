# M8: movable tool windows — design

Date: 2026-12-06. Branch: `m8-tool-windows`. Follows PR 3a (#47); comes before M8 PR 3b.

## Intent

Quick Actions, Number Tracks and Saved Edits open today as sheets. A sheet is attached to the library window, covers the file list, and blocks it. The user wants to look at the field values in the list (and the Tag Panel) while choosing what to find and replace. In their words: "to be able to view the fields I may want to search in order to replace."

So these three tools become movable, non-modal windows. The file list stays visible and usable behind them. Two related fixes ride along:

- Find & Replace gets a **Whole field only** option. Today finding `aaaaaa` also changes `aaaaaaaa`, because find matches substrings.
- Settings ▸ Manage Custom Sources opens a 920×600 sheet on the small Settings window, and the sheet runs off the bottom of the screen. It becomes its own centered window.

The user also reported that **Esc did not close the tool sheets** during testing. Esc must close every tool window.

## Goals

1. Quick Actions, Number Tracks and Saved Edits each open in a floating panel (`NSPanel`, utility style) instead of a sheet.
2. Each panel is movable and stays above Liner's library window, so clicking the file list does not bury it. It hides when the user switches to another app and returns when they come back (`hidesOnDeactivate`).
3. The user can select files, scroll, and edit in the library window and Tag Panel while a panel is open. Previews follow the current selection live. They already read `model.actionTargets`, so this mostly happens without extra work.
4. **Apply / Run keeps the panel open** (user's choice). The panel closes with its Close button, Esc, or the window's close button. The success flash still shows in the library window, as today.
5. **Esc closes the panel from anywhere in it, including while the cursor is in a text field.** Exceptions:
   - while a confirmation dialog or an open menu/picker is showing, Esc closes that first (system behavior);
   - while Saved Edits is running a saved edit, Esc does nothing, matching today's `interactiveDismissDisabled(isRunning)`. The Close button, the window's close button and ⌘W are blocked too.
6. Find & Replace has a **Whole field only** checkbox next to Ignore case, in Quick Actions and in the Saved Edits "Find & replace" step.
7. Manage Custom Sources opens as its own ordinary (non-floating) window, centered on screen on first open, 920×600 default. Esc closes it too.

## Non-goals

- Rename and Get Tags stay sheets. Get Tags runs a multi-step lookup against a fixed file set, and Rename moves files on disk. Neither needs the list visible while it is open.
- No docking the tools inside the main window (considered and dropped: the user asked for windows they can move).
- No new tools as panels, and no multiple instances of one tool. Opening a tool that is already open brings its panel to the front.

## Anti-goals (failure even if it "works")

- A panel that drops behind the library window when the user clicks the list.
- Esc that does nothing because focus is in a text field.
- A panel applying to a stale or wrong file set, for example while a folder is loading or while Get Tags is mid-lookup.
- Saved edits the user already has failing to load because the Find & replace step gained a field.
- Losing PR 2's keyboard and VoiceOver work in these tools: initial focus, Delete in lists, move up/down, labels.

## Constraints

- macOS 15 minimum, arm64, Swift 6 strict concurrency, ad-hoc signing (hard scope locks in CLAUDE.md).
- One `LibraryModel`, shared by the library window and all panels. No second model and no copies of state.
- All tag edits still go through the existing model paths (`applyFieldEdits`, `applyTrackNumbers`, `runActionGroup`). They stay undoable and dirty until Save.
- `make test-all-clean` before the PR.

## Approaches (user picked 1)

1. **Floating `NSPanel` per tool, hosting the existing SwiftUI views (picked).** This is the macOS idiom for Find-style utility windows: it floats above the app's windows only and hides when the app is inactive. It costs a small AppKit controller to own the panels (about 1 day for the whole PR).
2. **SwiftUI `Window` scenes with `.windowLevel(.floating)`.** Slightly less code (about ¾ day). The windows would float above other apps' windows too, and each adds a Window-menu entry. Rejected for those two reasons.
3. **Dock the tools inside the library window,** like the Tag Panel. Dropped: the user asked for movable windows.

## Decisions

### Panels

- One panel per tool: `quickActions`, `numbering`, `savedEdits`. Several different panels may be open at once.
- These three leave `ActiveSheet`. `ActiveSheet` keeps `rename` and `tagSource`, and its "the one modal sheet" comment stays true.
- Opening a panel:
  - Uses the same entry points as today (toolbar, Tags menu, shortcuts ⇧⌘N / ⇧⌘A / ⇧⌘E, the Saved Edits toolbar menu's Manage item).
  - Uses today's open conditions. Quick Actions and Number need files loaded, no load running, no sheet open and onboarding done. Saved Edits needs no files.
  - If the panel is already open, it comes to the front instead.
- **Apply/Run gating while open.** A panel's Apply/Run is disabled when any of these is true:
  - a load is running;
  - a sheet (Rename, Get Tags) is open on the library window;
  - there are no files (Saved Edits Run, as today).

  The existing caption style says why: `Wait for the folder to finish loading.` / `Close Rename first.` / `Close Get Tags first.` Rename and Get Tags may be opened while a panel is open; their own previews are already live.
- **Reload / Open Folder while a panel is open** are allowed. The panel stays open and its preview follows the new files.
- **Closing the library window** closes all panels.
- **Menu commands and Undo while a panel is key.**
  - A tool panel counts as part of the library window for menu enablement (`libraryWindowIsKey`), so ⇧⌘A etc. keep working while a panel is focused.
  - For Undo/Redo routing: with a text field active, Undo goes to the field (as today). With no text field active, Undo/Redo go to the model, so ⌘Z right after Apply undoes the Apply.
  - Settings and the Custom Sources window keep today's rule: tags never change from Undo there.
- Each panel's buttons today read Cancel / Apply (Quick Actions, Number) and Done / Run (Saved Edits). Cancel becomes **Close**, because nothing is cancelled: changes already applied stay applied. Apply and Run keep their names.
- PR 2's sheet keyboard support carries over: initial focus (`defaultFocus`), Delete in lists, the move menu, accessibility labels. ⌘↩ still triggers Apply/Run.

### Esc

- First find the actual cause of Esc failing during the hand check, and record it in the plan. The suspected cause is the text field's field editor taking Esc (`cancelOperation:` → completion), so `.keyboardShortcut(.cancelAction)` never fires.
- The fix must work in all three panels and the Custom Sources window, with focus on: a text field, a list, a checkbox, a picker (closed), or nothing.

### Whole field only

- Meaning: the find text must match the **entire value**, not part of it. With Ignore case, a case-insensitive whole match counts. Multi-value fields are checked value by value.
- Literal mode: the value equals the find text → the whole value becomes the replacement. Otherwise it is unchanged.
- Regex mode: the pattern must match the whole value, as if wrapped in `^(?:…)$`. Capture group numbering is unchanged, so `$1` still works with group references on.
- Lives in `MetaCore` (`TextTransform.findReplace` / `Replacer` gain a `wholeField: Bool = false` parameter) so Quick Actions and saved edits share one implementation.
- `Action.findReplace` gains the option. **Saved edits written before this change must still decode** (missing value = off), and a test pins it with today's JSON shape.
- UI: a "Whole field only" toggle next to Ignore case in both places, off by default.

### Manage Custom Sources

- Settings' `.sheet` becomes an ordinary window scene (not floating) opened from the same "Manage Custom Sources…" button.
- It opens centered on first open, at a default size of 920×600. The existing draft guard and Done button stay.
- Opening it again while open brings it to the front.

## Testing

- **Package tests (`make test`):**
  - Whole field literal, with and without Ignore case
  - Regex whole-match, including group references
  - Multi-value
  - Empty find stays a no-op
  - `Action` JSON written without the new key decodes with whole field off
- **App tests (`make test-app`):** model-level gating. Panel Apply is disabled while loading, while a sheet is open and with no files. Opening a tool that is already open does not open a second one (where testable at model level).
- **Manual script** `docs/m8-tool-windows-manual-verification.md`:
  - Panels float above the list and hide on app switch.
  - Selecting files updates the preview; Apply keeps the panel open; ⌘Z undoes Apply.
  - Esc closes each panel from every focus position above.
  - Gating captions show.
  - Custom Sources opens centered.
  - VoiceOver reads the panels.

## Calls made after the builder check (designer's calls, not user decisions)

- **Closing during a Saved Edits run.** While a saved edit runs, every close path is blocked: Esc, the Close button, the window's close button and ⌘W. The run state (`isRunning`, today `@State` in `ActionGroupsSheet`) moves to where the panel controller can read it, either the model or the controller. The builder chooses which.
- **Esc mechanism.** AppKit is fine. For example, a shared `NSPanel` subclass that handles `cancelOperation:` / Esc in `performKeyEquivalent` for the three panels. The Custom Sources window is a SwiftUI scene, so it may need a different hook. One shared mechanism is preferred but not required. The bar is the hand check: Esc closes from every focus position listed above.
- **Custom Sources window.** A SwiftUI `Window` scene (single instance, id such as `customSources`), opened from Settings with the `openWindow` environment action. `.defaultPosition(.center)`, `.defaultSize(width: 920, height: 600)`.
- **One library window.** Liner has exactly one library window: New is replaced, tabbing is off, and `LibraryWindowMarker.window` assumes one. The panels belong to that window. No multi-window support.
- **`Action.findReplace` decoding.** Keep the enum case and add the value. Use either a hand-written decode for that case or an optional associated value that synthesized `Codable` decodes as absent. Either way, no file-format migration and no version bump. Existing JSON loads with whole field off.
- **Regex whole match.** Only the `^(?:…)$` wrap changes. The regex options stay exactly as in non-whole mode: `TimeLimitedRegex` uses `[]` or `[.caseInsensitive]`, with no multiline or dotall. With alternation, `a|ab` becomes `^(?:a|ab)$`, which matches the value `ab`.
- **Detecting an active text field** in a panel reuses the app's existing `fieldEditorIsActive` check (key window's first responder is a field-editor `NSTextView`).
- **Custom Sources and Undo/menus.** It keeps today's rule: it is not part of the library window, so Undo never changes tags there and library commands stay disabled while it is key.

## Changed during the hand check (user decisions, 2026-12-07)

- **Panels no longer float.** The user asked that the library window can be dragged or clicked in front of an open panel. Panels are now at normal window level (`isFloatingPanel = false`) and stay visible when Liner is inactive (`hidesOnDeactivate = false`). This replaces Goal 2 and the anti-goal "a panel that drops behind the library window when the user clicks the list". ⇧⌘A / ⇧⌘N / ⇧⌘E bring a covered panel back to the front.
- **Esc closes Settings** too (same `.closesOnEscape()` as Custom Sources).
- **Settings button in the toolbar:** a gear (`SettingsLink`) at the right end, after Tag Panel.
- Settings asking for the Keychain password on open is a pre-existing issue, tracked separately as #48.

## Left to the builder

- Panel default sizes (start from today's sheet sizes), whether panels are resizable, and their minimum sizes.
- First-open position. Suggested: near the library window's top-right, so it does not cover the list's left columns. After that, remember the user's position per panel (frame autosave).
- How the panel controller is owned and wired, for example a small `@MainActor` `ToolPanels` object created by the app and given the model.
- Exact caption wording beyond the three given above, following PR 3a's style (short, plain, says what to do).

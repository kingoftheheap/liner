# First-launch wizard and step guide — short design

## Intent

A new user opens a folder and doesn't know what to do next (the user selected all files by hand and searched for the Search button). Liner should ask once what the user tags, set sensible defaults from that, and show the next steps after a folder opens, with a way to turn the guide off.

## Goals

- First launch: a wizard asks **Audiobooks** or **Music** (never both; the user's own framing). Changeable later in Settings (⌘,).
- The answer sets:
  - the starting Get Tags source when none has been picked yet: Audible / MusicBrainz (after that the remembered last source wins, as today);
  - the Rename sheet's starting pattern: Audiobook `%track%. %chaptertitle%` / Track. Title `%track%. %title%` (today it always starts on `%artist% - %title%`);
  - the wording of the step guide.
- After a folder opens, a step bar above the file list shows the steps and ticks each off as it's done.

## Non-goals / anti-goals

- No online lookup when a folder opens (user decision).
- No coach-mark popovers on toolbar buttons, no explainer window (user picked the step bar).
- Nothing in the guide performs an action by itself; it points and ticks. Clicking a step opens it, the same as its toolbar button (Get Tags window, Save, Rename window) — added after the user's first hands-on check.

## Approaches (user picked 1)

1. Step bar above the file list, ticking off as steps complete, hideable. Chosen.
2. Pop-up tips anchored to toolbar buttons. Rejected: covers the window, fiddly on the macOS toolbar.
3. One-time explainer window. Rejected: gone once you start working.

## Design

**Steps (3, ticked by real events in `LibraryModel`, reset when a folder is opened or files are dropped in):**

| Step | Audiobooks label | Music label | Ticks when |
|---|---|---|---|
| ① Get Tags | "Get Tags — look up the book and check the chapter matches" | "Get Tags — look up the album and check the track matches" | a release match is applied (`applyReleaseMatch`) |
| ② Save | "Save (⌘S)" | same | a save completes with no unsaved changes left, after ① |
| ③ Rename | "Rename — Audiobook preset" | "Rename — Track. Title preset" | a rename completes |

The sketch shown to the user had 5 steps; "check matches" and "Apply" happen inside the Get Tags window, so they're folded into step ①'s label (fewer steps, each one a real event).

**Bar:** one row above the file list, shown when files are loaded and the guide is on. Steps left to right, done ones with a checkmark, the next one emphasised. Right side: "Don't show again" (turns the guide off, Settings can turn it back on) and ✕ (hides it until the next folder opens). After step ③ the bar shows "Done" briefly, then hides until the next folder.

**Wizard:** a sheet on the main window when no tagging mode is stored. Title "What do you tag?", two large buttons (Audiobooks, Music), a toggle "Show step guide after opening a folder" (on), a line "You can change this in Settings (⌘,)". No Cancel: choosing is one click. The sheet doesn't block an existing open folder.

**Settings:** a "Tagging" section with a picker (Audiobooks / Music) and the guide toggle.

**Storage:** `UserDefaults` via `LibraryModel` (same injectable `sourceDefaults` as the remembered source), keys `onboarding.taggingMode` (`audiobooks` / `music`) and `onboarding.showGuide` (Bool, default true).

## Left to the builder

- Exact visuals of the bar (SF Symbols, spacing), and how long "Done" stays.
- Where the mode → defaults mapping lives (a small enum in the app is enough; it's app policy, not portable logic).
- Tests: app tests for mode → starting source and rename pattern, guide step ticking and reset, "Don't show again" persistence. Views checked by hand.

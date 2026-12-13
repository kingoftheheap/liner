# Audiobook-friendly rename — short design

Issue: #33 follow-up (found in manual testing). Status: draft for approval.

## Intent

After Get Tags fills chapter titles and track numbers, the user wants the files renamed from
`sample-title-…-subtitle-08.mp3` to `<track>. <chapter title>.mp3`, readable and in play order in any player.

## What changes

1. **Zero-padded track numbers (all renames).** `%track%` renders padded to the width of the largest track number among the files in the same source folder (width comes from the number's value, so `001` counts as 1 digit), minimum 2 digits: `01` … `27`; 100+ files → `001`. Leading dots and whitespace are stripped from each rendered path component, and empty components are dropped, so a file with no Track never becomes a hidden `. Title` name. A Track value like `8/27` uses the part before `/`. Non-numeric Track values render unchanged.
2. **Colon → " - " (all renames).** In a substituted tag value, `": "` becomes `" - "` before sanitizing (macOS forbids `:`). A bare `:` still becomes `_` as today.
3. **New token `%chaptertitle%`.** Same as `%title%`, except a title starting with a number and a period (`1. The First Day`) renders as `Chapter 1 - The First Day`. `%title%` is unchanged, so music renames using `%title%` are not affected by this rule.
4. **Rename sheet preset.** A small presets menu next to the pattern field with `Audiobook: %track%. %chaptertitle%` and the existing default `%artist% - %title%`.
5. **Save-first guard.** When there are unsaved changes, the Rename button is disabled and the sheet says "Save your changes (⌘S) before renaming." (Rename reloads files from disk, which today silently discards unsaved edits.)

## Result for the sample book (pattern `%track%. %chaptertitle%`)

| File | Title tag | New filename |
|---|---|---|
| -01 | Opening Credits | `01. Opening Credits.mp3` |
| -06 | Introduction: Getting Started | `06. Introduction - Getting Started.mp3` |
| -07 | Part One: Early Years | `07. Part One - Early Years.mp3` |
| -08 | 1. The First Day | `08. Chapter 1 - The First Day.mp3` |
| -27 | Credits | `27. Credits.mp3` |

The Title tag itself is never changed by renaming.

## Approaches

- **Extend the existing rename engine + Rename sheet (chosen by user, option 1a).** Reuses backup, symlink guard and preview.
- Plain Rename sheet as-is — rejected: underscores and unpadded numbers.
- Rename inside Get Tags — deferred: needs save-then-rename ordering; fits the later one-click command.

## Decisions

| Decision | Made by |
|---|---|
| Padding + colon change apply to all renames, music included | User (accepted with option 1) |
| `Chapter N - Title` conversion | User (1a) |
| Conversion only via the new `%chaptertitle%` token, `%title%` unchanged | My call — keeps music titles like "1. Intro" untouched |
| Minimum padding width 2 | My call — common convention; a 9-file book still gets `01`–`09` |
| Preset menu; existing default pattern kept | My call |
| Save-first guard | My call — prevents a real data-loss path found while designing this |

## Tests

- `RenamePattern`/`RenamePlanner` (MetaCore): padding width from the set (9 files → `01`, 27 → `27`, 100 → `001`), `8/27` → `08`, non-numeric track unchanged; `": "` → `" - "`, bare `:` → `_`; `%chaptertitle%` on `1. The First Day`, `12. Free from the Inside`, `Prologue`, `Part One: Early Years`; `%title%` on `1. The First Day` unchanged.
- App integration: rename with unsaved changes is refused (no file moved); after save, the sample-style names are produced on disk.

Size: about 45–60 minutes including tests.

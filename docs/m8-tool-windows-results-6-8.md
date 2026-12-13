# M8 tool windows: hand-check results, sections 6–8

Run on 2026-12-07 with computer use against the Liner Debug build (PR #49),
following `docs/m8-tool-windows-remaining-checks.md`.
Test folder: `an-arcane-inheritance` (58 MP3s). No Keychain prompt appeared (#48 not hit).

| Check | Result | Notes |
|---|---|---|
| 6.1 | Pass | Custom Sources opened centred horizontally (frame x 260–1180 on a 1440-pt-wide screen) and fully on screen (y 165–797). |
| 6.2 | Pass | With Settings in front, clicking **Manage Custom Sources…** again brought back the same window; no second copy. |
| 6.3 | Pass | `Custom Sources` listed in the Window menu. Esc closed Custom Sources, then Settings. |
| 7.1 | Pass | After clearing the saved frames, all three panels opened right-aligned 20 pt inside the main window's right edge and 60 pt below its top, on screen, overlapping. |
| 7.2 | Pass | Quick Actions dragged to (90, 326), closed with **Close**, reopened at the same spot. |
| 7.3 | Pass | Quick Actions (90, 326), Number Tracks (423, 334), Saved Edits (561, 326) all reopened at exactly those positions after quit and relaunch. |
| 8.1 | Not run | Computer use can't capture VoiceOver's windows (VoiceOver can't be granted), so the caption panel wasn't readable. Needs a manual run. |
| 8.2 | Not run | Same as 8.1. |

Notes:
- The toolbar showed `Save (813)` before testing began; nothing was saved, and Liner quit without an unsaved-changes prompt.
- Turning VoiceOver on opened VoiceOver Quickstart in front.

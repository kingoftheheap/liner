# M8 tool windows: remaining hand checks (sections 6–8)

Detailed steps for the checks still left in `docs/m8-tool-windows-manual-verification.md`.

Status as of 2026-12-07:
- Sections 1–5 pass. 3.10 (closing blocked during a saved-edit run) was skipped.
- Changed during the hand check, and already rechecked: panels are normal windows (the main window can come in front of them), Esc closes Settings, and the toolbar has a Settings gear.
- Opening Settings should no longer show a Keychain password prompt (fixed in #48). If one appears, note it as a #48 failure, not a failure here.

Write pass or fail next to each check. For a fail, note the step number and what you saw.

---

## 6. Custom Sources window

### 6.1: it opens in the middle of the screen
1. Press **⌘,** to open Settings.
2. Click **Manage Custom Sources…**.
   - Expected: a window titled `Custom Sources` opens in the middle of the screen, entirely on screen.

### 6.2: only one copy opens
1. Click the **Settings** window to bring it to the front.
2. Click **Manage Custom Sources…** again.
   - Expected: the same Custom Sources window comes to the front. No second one appears.

### 6.3: it's listed in the Window menu
1. With Custom Sources open, click **Window** in the menu bar.
   - Expected: `Custom Sources` is listed.
2. Close Custom Sources and Settings with **Esc**.

---

## 7. Panels remember where you put them

### 7.1: where a panel opens the first time
Each panel's position is saved, so first clear the saved positions.

1. Quit Liner (**⌘Q**).
2. In Terminal, run:
   ```
   defaults delete app.local.liner.Liner "NSWindow Frame ToolPanel.quickActions"
   defaults delete app.local.liner.Liner "NSWindow Frame ToolPanel.numbering"
   defaults delete app.local.liner.Liner "NSWindow Frame ToolPanel.savedEdits"
   ```
3. Open Liner. Press **⌘O** and open your folder.
4. Press **⇧⌘A**.
   - Expected: Quick Actions opens near the top-right corner of the main window, entirely on screen.
5. Do the same with **⇧⌘N** (Number Tracks) and **⇧⌘E** (Saved Edits).
   - Expected: each opens near the top-right of the main window, on screen. They may sit on top of each other.
   - A panel taller than the screen opens with its title bar above the top of the screen. That's a known limit, not a failure.

### 7.2: it reopens where you left it
1. Drag **Quick Actions** by its title bar to a different spot, for example the lower-left of the screen.
2. Click **Close**.
3. Press **⇧⌘A**.
   - Expected: it opens at the spot you left it.

### 7.3: it remembers after quitting
1. Move **Number Tracks** and **Saved Edits** to new spots too, then close all three panels.
2. Quit Liner (**⌘Q**) and open it again. Press **⌘O** and open your folder.
3. Press **⇧⌘A**, **⇧⌘N** and **⇧⌘E**.
   - Expected: each panel opens where you last left it.

---

## 8. VoiceOver

Press **⌘F5** to turn VoiceOver on. Press **⌘F5** again to turn it off when done.
"VO" means **Control + Option** held together.

### 8.1: panel titles are read aloud
1. Press **⇧⌘A**.
   - Expected: VoiceOver says `Quick Actions`.
2. Press **⇧⌘N**.
   - Expected: VoiceOver says `Number Tracks`.
3. Press **⇧⌘E**.
   - Expected: VoiceOver says `Saved Edits`.

### 8.2: buttons and boxes are read by name
1. Click into **Quick Actions**. Click **Find & Replace** at the top.
2. Press **VO + Right Arrow** repeatedly to move through the panel.
   - Expected: you hear `Whole field only`, `Close` and `Apply`, each by name.
3. Click into **Number Tracks** and move through it the same way.
   - Expected: you hear `Close` and `Apply`.
4. Click into **Saved Edits** and move through it the same way.
   - Expected: you hear `Done` and `Run`.
5. Press **⌘F5** to turn VoiceOver off.

---

## When you're done

Reply with the results, for example: `6 pass, 7 pass, 8 pass`. After that the PR is ready to open when you say "push".

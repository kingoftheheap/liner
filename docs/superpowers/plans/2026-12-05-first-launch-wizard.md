# First-launch Wizard and Step Guide Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ask once whether the user tags audiobooks or music, set the starting Get Tags source and Rename pattern from it, and show a 3-step guide bar after a folder opens.

**Architecture:** `LibraryModel` gains a persisted `taggingMode` / `showsGuide` (stored, observable properties mirrored to the injectable `sourceDefaults`), guide-step tracking ticked by its own apply/save/rename paths, and two derived defaults. The app adds a first-launch sheet, a guide bar above the file list, a Tagging section in Settings, and reads the rename starting pattern from the model.

**Tech Stack:** Swift 6 (strict concurrency), SwiftUI (macOS 15), `@Observable` `LibraryModel`, Swift Testing app tests via `xcodebuild` (`make test-app`).

**Spec:** `docs/superpowers/specs/2026-12-05-first-launch-wizard-design.md`

## Global Constraints

- Modes: exactly two, `audiobooks` and `music`; no "both".
- `UserDefaults` keys: `onboarding.taggingMode` (string `audiobooks` / `music`; absent = not chosen), `onboarding.showGuide` (Bool; absent = true).
- Starting source when none remembered: audiobooks → `"audible"`, music → `"musicbrainz"`; the remembered last source (`tagSources.lastSourceID`) still wins when offered.
- Rename starting pattern: audiobooks → `%track%. %chaptertitle%`, music → `%track%. %title%`, no mode → `%artist% - %title%` (today's).
- Guide labels — audiobooks: `Get Tags — look up the book and check the chapter matches`, `Save (⌘S)`, `Rename — Audiobook preset`; music: `Get Tags — look up the album and check the track matches`, `Save (⌘S)`, `Rename — Track. Title preset`. Buttons: `Don't show again`, ✕ (help text `Hide until the next folder`).
- Wizard copy: title `What do you tag?`, buttons `Audiobooks` / `Music`, toggle `Show step guide after opening a folder` (on), footnote `You can change this in Settings (⌘,).`
- No online lookup when a folder opens. Nothing in the guide performs an action.
- Before the PR: `make test-all-clean`. Never commit `docs/filename_to_track_number.png`, `.superpowers/`, `audiobook-test/`.

## Review Focus

1. Settings/wizard changes must update open views immediately (`taggingMode`/`showsGuide` are stored observable properties, not computed reads of `UserDefaults`) — Task 1 test asserts persistence; Task 2 manual check covers live update.
2. Reload and rename must not reset guide progress; only opening a folder or dropping files does — Task 1 test.
3. Save ticks only after Get Tags has ticked; a save with failures (still unsaved) doesn't tick — Task 1 test.
4. A remembered source the user picked must still win over the mode default — Task 1 test.
5. The wizard must appear only when no mode is stored, and never again after choosing — Task 1 test (model flag) + Task 2 manual check.

---

### Task 1: Model — tagging mode, defaults, guide progress

**Files:**
- Modify: `App/Features/FileList/LibraryModel.swift` (preferences block near `sourceDefaults` ~line 811; `loadFiles` ~97; `applyReleaseMatch` ~573; `saveChanges` ~250; `performRename` ~509)
- Create: `App/Features/Onboarding/TaggingMode.swift`
- Test: `AppTests/LibraryModelIntegrationTests.swift`

**Interfaces (produced, used by Task 2):**
- `enum TaggingMode: String, CaseIterable, Sendable { case audiobooks, music }` with `var displayName: String` ("Audiobooks"/"Music"), `var defaultSourceID: String`, `var renamePattern: String`, `func guideLabel(_ step: GuideStep) -> String`.
- `enum GuideStep: Int, CaseIterable, Sendable { case getTags, save, rename }`.
- On `LibraryModel`: `var taggingMode: TaggingMode?` and `var showsGuide: Bool` (stored; `didSet` writes `sourceDefaults`; loaded from `sourceDefaults` in `init` and whenever `sourceDefaults` is reassigned — give `sourceDefaults` a `didSet` that reloads them); `var needsOnboarding: Bool { taggingMode == nil }`; `var renameStartPattern: String`; `private(set) var completedGuideSteps: Set<GuideStep>`; `var guideHiddenForFolder: Bool`; `var isGuideVisible: Bool { showsGuide && taggingMode != nil && !tracks.isEmpty && !guideHiddenForFolder }`.
- `initialSourceID(in:)` order: remembered last source (if offered) → `taggingMode?.defaultSourceID` (if offered) → first source → `"musicbrainz"`.

- [ ] **Step 1: Write the failing tests** (each with a fresh `UserDefaults(suiteName:)` suite removed in `defer`, `InMemoryCredentialStore`, as in `getTagsRemembersLastSource`)

- `taggingModePersistsAndDrivesDefaults`: new model → `needsOnboarding == true`, `showsGuide == true`, `renameStartPattern == "%artist% - %title%"`, `initialSourceID == "musicbrainz"`. Set `taggingMode = .audiobooks`; a second model on the same suite → `taggingMode == .audiobooks`, `needsOnboarding == false`, `renameStartPattern == "%track%. %chaptertitle%"`, `initialSourceID == "audible"`. Set `.music` → `"%track%. %title%"`, `"musicbrainz"`.
- `rememberedSourceBeatsModeDefault`: `taggingMode = .music`, `lastSourceID = "audible"` → `initialSourceID == "audible"`.
- `dontShowAgainPersists`: `showsGuide = false`; second model on the suite → `showsGuide == false`, `isGuideVisible == false` even with files loaded.
- `guideStepsTickAndResetOnOpen` (temp dir, two `sample.mp3` copies, `taggingMode = .audiobooks`): `await loadFiles(urls, selectingAll: true)` → `completedGuideSteps.isEmpty`, `isGuideVisible`. `await saveChanges()` with nothing dirty → still empty. Apply a hand-built audiobook `MatchPlan` (`.byDuration` or book-level, as in existing audiobook apply tests) → contains `.getTags`. `await saveChanges()` → contains `.save`. `await performRename(pattern: "%track% x")` → contains `.rename`; `await loadFiles(model.tracks.map(\.url))` (reload) → steps unchanged. `guideHiddenForFolder = true` → `!isGuideVisible`; `await loadFiles(urls, selectingAll: true)` → steps empty and `guideHiddenForFolder == false`.
- `saveBeforeGetTagsDoesNotTick`: edit a field via `setField`, `saveChanges()` → `.save` not in steps.

- [ ] **Step 2: Run** `make test-app` — expect compile failure (`TaggingMode` undefined).

- [ ] **Step 3: Implement** per Interfaces. Ticks: end of `applyReleaseMatch` (both music and audiobook paths) inserts `.getTags`; end of `saveChanges` inserts `.save` when `!hasUnsavedChanges && completedGuideSteps.contains(.getTags)`; end of `performRename` inserts `.rename` when at least one file moved; `loadFiles(_:selectingAll:)` with `selectingAll == true` clears `completedGuideSteps` and sets `guideHiddenForFolder = false`.

- [ ] **Step 4: Run** `make test-app` → `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit** `git commit -m "ONB: tagging mode, mode defaults and guide progress in LibraryModel"` (stage the three files by path).

---

### Task 2: Views — wizard, guide bar, Settings, rename default

**Files:**
- Create: `App/Features/Onboarding/FirstLaunchSheet.swift`, `App/Features/Onboarding/GuideBar.swift`
- Modify: `App/LinerApp.swift` (`ContentView`: guide bar above `FileListTable`; wizard `.sheet`), `App/Features/Preferences/SettingsView.swift` (new first section "Tagging"), `App/Features/FileList/RenameSheet.swift` (start on `model.renameStartPattern`)
- Modify: `project.yml` only if new source folders aren't picked up automatically (check how `App/Features/*` is included; run `make gen`)

**Interfaces:** consumes everything Task 1 produced.

- [ ] **Step 1: FirstLaunchSheet** — copy from Global Constraints; choosing a button sets `model.showsGuide` from the toggle, then `model.taggingMode`, which dismisses (presented with `.sheet(isPresented:)` bound to `model.needsOnboarding`; the binding's setter ignores `false` without a choice — no Cancel, `.interactiveDismissDisabled()`).
- [ ] **Step 2: GuideBar** — one row: the three `model.taggingMode.guideLabel` steps with `checkmark.circle.fill` (done) / `circle` (not done), the first not-done step in primary weight, others secondary; trailing `Don't show again` (sets `showsGuide = false`) and an ✕ button (`guideHiddenForFolder = true`, help `Hide until the next folder`). When all three are done show `Done` with a checkmark, then after ~3 s set `guideHiddenForFolder = true`. Shown in `ContentView` above `FileListTable` only when `model.isGuideVisible`, with a `Divider` under it.
- [ ] **Step 3: Settings** — section "Tagging" first: `Picker("I tag", …)` over `TaggingMode.allCases` bound to `taggingMode` (non-optional binding; show nothing selected only if nil), `Toggle("Show step guide after opening a folder", isOn: $model.showsGuide)`.
- [ ] **Step 4: RenameSheet** — `.onAppear { pattern = model.renameStartPattern }` (keep the `@State` default as the initial value).
- [ ] **Step 5: Run** `make build` then `make test-app` → `** TEST SUCCEEDED **`.
- [ ] **Step 6: Commit** `git commit -m "ONB: first-launch wizard, step guide bar, Tagging settings"`.

---

### Task 3: Docs and gate

- [ ] **Step 1:** `CLAUDE.md`: after the Audiobook paragraph add one paragraph: "**First-launch wizard and step guide.** On first launch a sheet asks Audiobooks or Music (`TaggingMode`, stored in `UserDefaults` `onboarding.taggingMode`); it sets the starting Get Tags source when none is remembered and the Rename sheet's starting pattern. After a folder opens, `GuideBar` shows three steps (Get Tags, Save, Rename) ticked by `LibraryModel`'s apply/save/rename paths and reset on open/drop; `onboarding.showGuide` turns it off. Both are in Settings → Tagging." Add `docs/onboarding-manual-verification.md` with a numbered check: delete the two keys (`defaults delete <bundle id> onboarding.taggingMode` — find the bundle id in `project.yml`), launch, wizard appears; choose Audiobooks; open a folder → bar with 3 steps; Get Tags + Apply → ① ticks; ⌘S → ② ticks; Rename starts on `%track%. %chaptertitle%`, rename → ③ ticks, "Done", bar hides; open another folder → bar back with no ticks; ✕ hides it; "Don't show again" → gone, Settings toggle brings it back; switch to Music in Settings → bar labels change at once.
- [ ] **Step 2:** `make test-all-clean` → package and app suites pass, `** TEST SUCCEEDED **`.
- [ ] **Step 3:** Commit `CLAUDE.md`, the new manual doc, the spec and this plan: `git commit -m "ONB: document wizard and step guide"`.

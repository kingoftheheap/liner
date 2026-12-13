# M8 Movable Tool Windows Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Quick Actions, Number Tracks and Saved Edits open in floating panels instead of sheets. Find & Replace gets "Whole field only". Manage Custom Sources becomes its own centered window. Esc closes all of these.

**Architecture:** A `@MainActor` `ToolPanelController` owns one `NSPanel` per tool, each hosting the existing SwiftUI view through `NSHostingController`. `LibraryModel` gains panel state and gating seams (`ToolPanel`, `openPanel`, `toolApplyBlockReason`), so the rules are testable without UI. Esc is handled by one shared SwiftUI modifier: a local key monitor scoped to its own window, used by the panels and the Custom Sources window. "Whole field only" lives in `MetaCore` (`TextTransform.Replacer`), so Quick Actions and saved edits share one implementation.

**Tech Stack:** Swift 6 (strict concurrency), SwiftUI + AppKit (macOS 15), Swift Testing, XcodeGen.

**Spec:** `docs/superpowers/specs/2026-12-06-m8-tool-windows-design.md`. Read it. It is the authority, and its "Calls made after the builder check" section settles several details below.

## Global Constraints

- macOS 15 minimum, arm64 only, ad-hoc signing only. No `@available` checks below 15.
- Swift 6, `SWIFT_STRICT_CONCURRENCY: complete`. No force-unwraps in `MetaCore`.
- One `LibraryModel`, shared by the library window and all panels. Never copy model state into a panel.
- Tag edits only through `applyFieldEdits`, `applyTrackNumbers` and `runActionGroup`. They stay undoable and dirty until Save.
- Copy, verbatim:
  - checkbox `Whole field only`
  - captions `Wait for the folder to finish loading.`, `Close Rename first.`, `Close Get Tags first.`, `Open a folder first.`
  - button `Close` (replaces Cancel in Quick Actions and Number). Saved Edits keeps `Done` and `Run`. Apply keeps `Apply`.
- Panel titles: `Quick Actions`, `Number Tracks`, `Saved Edits`. Custom Sources window title: `Custom Sources`.
- Run `swiftformat` on changed files only, and stage files by path. Never stage `docs/filename_to_track_number.png`, `.superpowers/`, `audiobook-test/`.
- Commit messages start `M8:` and end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Package tests: `make test`. App tests: `make test-app`. No agent can click the macOS UI. UI behavior is verified by the manual script in Task 5.

## Review Focus

1. **Esc with the cursor in a text field** (Find, Pattern, a saved edit's name) closes the panel. Esc while a confirmation dialog is showing closes only the dialog. Esc during IME composition (marked text) cancels the composition, not the panel. Pinned by `EscapeKeyPolicy` tests in Task 4.
2. **⌘Z while typing in a panel's Find field** undoes typing, not tags. ⌘Z in a panel with no field active undoes the last Apply. Pinned by `UndoRouting` tests in Task 4.
3. **Apply from a panel while Get Tags or Rename is open, or while a folder loads,** is blocked, with the matching caption. Pinned by `toolApplyBlockReason` tests in Task 2.
4. **Saved edits written before this change** still load, and their Find & replace steps behave as before. Pinned by the old-JSON decode test in Task 1.
5. **Opening a tool that is already open** brings it forward. No second panel, and no state reset. Pinned by the `openPanel` test in Task 2. The front-ordering itself is a manual check.

---

### Task 1: Whole field only (MetaCore + both UIs)

**Files:**
- Modify: `Packages/Core/Sources/MetaCore/TextTransform.swift` (`findReplace`, `Replacer`)
- Modify: `Packages/Core/Sources/MetaCore/ActionGroup.swift` (`Action.findReplace`)
- Modify: `Packages/Core/Sources/MetaCore/ActionGroupRunner.swift` (findReplace case)
- Modify: every other `.findReplace(` construction and pattern match. Run `grep -rn "findReplace(" App Packages AppTests` to find them all; it currently shows 14 in sources, including `App/Features/ActionGroups/ActionRow.swift`, `ActionGroupsSheet.swift` and `QuickActionsSheet.swift`.
- Test: `Packages/Core/Tests/MetaCoreTests/TransformTests.swift`, `Packages/Core/Tests/MetaCoreTests/ActionGroupTests.swift`

**Interfaces:**
- Produces:
  - `TextTransform.findReplace(_:find:replace:regex:caseInsensitive:groupReferences:wholeField: Bool = false) -> String`
  - `TextTransform.Replacer.init(find:replace:regex:caseInsensitive:groupReferences:wholeField: Bool = false)`
  - `Action.findReplace(key:find:replace:regex:caseInsensitive:groupReferences:wholeField: Bool? = nil)`, where `nil` means off.

- [ ] **Step 1: Write the old-format decode test, and run it on today's code. It must PASS before any change.** It pins the JSON shape users already have on disk.

```swift
@Test func findReplaceDecodesSavedEditsWrittenBeforeWholeField() throws {
    let json = #"[{"id":"7C3A1B9E-0000-4000-8000-000000000001","name":"Old","actions":[{"id":"7C3A1B9E-0000-4000-8000-000000000002","action":{"findReplace":{"key":"TITLE","find":"a","replace":"b","regex":false,"caseInsensitive":true,"groupReferences":false}}}]}]"#
    let groups = try JSONDecoder().decode([ActionGroup].self, from: Data(json.utf8))
    guard case let .findReplace(key, find, replace, regex, ci, gr, whole) = groups[0].actions[0].action
    else { Issue.record("not findReplace"); return }
    #expect([key, find, replace] == ["TITLE", "a", "b"])
    #expect(!regex && ci && !gr)
    #expect(whole == nil)
}
```

  On today's code the `guard case` has six bindings. Write it with six now and add `whole` in Step 3. If the literal JSON does not decode today, fix the literal to match today's encoder output (print `JSONEncoder().encode` of a one-action group). Do not change the decoder.

- [ ] **Step 2: Write the failing Whole field tests** in `TransformTests.swift`:

```swift
@Test func wholeFieldLiteralMatchesOnlyTheEntireValue() {
    #expect(TextTransform.findReplace("aaaaaa", find: "aaaaaa", replace: "X", regex: false, wholeField: true) == "X")
    #expect(TextTransform.findReplace("aaaaaaaa", find: "aaaaaa", replace: "X", regex: false, wholeField: true) == "aaaaaaaa")
    #expect(TextTransform.findReplace("aaaaaaaa", find: "aaaaaa", replace: "X", regex: false) == "Xaa") // unchanged default
}
@Test func wholeFieldRespectsIgnoreCase() {
    #expect(TextTransform.findReplace("AAAAAA", find: "aaaaaa", replace: "X", regex: false, caseInsensitive: true, wholeField: true) == "X")
    #expect(TextTransform.findReplace("AAAAAA", find: "aaaaaa", replace: "X", regex: false, wholeField: true) == "AAAAAA")
}
@Test func wholeFieldRegexMustMatchTheWholeValue() {
    #expect(TextTransform.findReplace("ab", find: "a|ab", replace: "X", regex: true, wholeField: true) == "X")
    #expect(TextTransform.findReplace("abc", find: "a|ab", replace: "X", regex: true, wholeField: true) == "abc")
    #expect(TextTransform.findReplace("Smith, John", find: #"(\w+), (\w+)"#, replace: "$2 $1", regex: true, groupReferences: true, wholeField: true) == "John Smith")
    #expect(TextTransform.findReplace("Mr Smith, John", find: #"(\w+), (\w+)"#, replace: "$2 $1", regex: true, groupReferences: true, wholeField: true) == "Mr Smith, John")
}
@Test func wholeFieldRegexDoesNotMatchBeforeATrailingNewline() {
    #expect(TextTransform.findReplace("ab\n", find: "ab", replace: "X", regex: true, wholeField: true) == "ab\n")
}
@Test func wholeFieldWithEmptyFindIsANoOp() {
    #expect(TextTransform.findReplace("abc", find: "", replace: "X", regex: false, wholeField: true) == "abc")
}
```

  And in `ActionGroupTests.swift`:

```swift
@Test func runnerWholeFieldChecksEachValueOfAMultiValueField() {
    let group = ActionGroup(name: "g", actions: [
        .findReplace(key: "ARTIST", find: "aaaaaa", replace: "X", regex: false,
                     caseInsensitive: false, groupReferences: false, wholeField: true),
    ])
    let tags = TrackTags(fields: ["ARTIST": ["aaaaaa", "aaaaaaaa"]])
    #expect(ActionGroupRunner.edits(for: group, on: tags, url: url("x.mp3"))
        .first { $0.key == "ARTIST" }?.values == ["X", "aaaaaaaa"])
}
```

  Also add `wholeField: true` to the `findReplace` in `actionGroupCodableRoundTrips`, so a true value round-trips.

- [ ] **Step 3: Implement.**
  - **Literal + whole:** the result is `replace` when `value.compare(find, options:) == .orderedSame` (options `.caseInsensitive` when ignoring case, else `[]`). Otherwise the value is unchanged.
  - **Regex + whole:** compile `\A(?:` + find + `)\z`, with the same options as the non-whole path. Use `\A…\z` and not `^…$`, because ICU's `$` also matches before a final newline (the Step 2 trailing-newline test).
  - **Empty find:** still `.identity`.
  - **`Action.findReplace`:** gains `wholeField: Bool? = nil`. An Optional associated value is decoded absent by synthesized `Codable`, which is what makes Step 1 pass. The runner passes `wholeField ?? false`.
  - **Call sites:** update every construction and pattern match found by the grep.
  - **UI, Quick Actions:** add `Toggle("Whole field only", isOn: $wholeField)` right after the Ignore case toggle. Pass it into `Replacer`.
  - **UI, Saved Edits `ActionRow`:** add the same toggle right after the Regex toggle. That row has no Ignore case toggle. It writes `wholeField: $0 ? true : nil`, so files only change for steps that use the option.

- [ ] **Step 4: Run** `make test` → all pass, including Step 1 still passing with the 7th binding. Run `make build` → succeeds.

- [ ] **Step 5: Commit** `M8: Find & Replace "Whole field only" (Quick Actions and saved edits)`.

---

### Task 2: Panel state and gating in LibraryModel (additive)

**Files:**
- Modify: `App/Features/FileList/LibraryModel.swift`
- Test: `AppTests/LibraryModelIntegrationTests.swift` (new `// MARK: - Tool panels` section; reuse `Harness` and `onboardingModel`)

**Interfaces:**
- Produces, all on `LibraryModel` unless noted:
  - `enum ToolPanel: String, CaseIterable, Identifiable { case quickActions, numbering, savedEdits }`, a top-level type in `LibraryModel.swift`
  - `private(set) var openPanels: Set<ToolPanel>`
  - `var panelPresenter: ((ToolPanel) -> Void)?`, set by the app and called to show or bring forward a panel
  - `func openPanel(_ panel: ToolPanel)`
  - `func panelDidClose(_ panel: ToolPanel)`
  - `func toolApplyBlockReason(requiresFiles: Bool = true) -> String?`
  - `private(set) var isRunningSavedEdit: Bool`
  - `func runSavedEditFromPanel(_ group: ActionGroup) async`

  Do **not** remove `ActiveSheet` cases or change `present` in this task. Task 3 switches the UI over.

- [ ] **Step 1: Write failing tests**

```swift
@MainActor @Test func openPanelUsesTodaysOpenRules() async throws {
    // no files: quickActions/numbering refused, savedEdits allowed (music mode set)
    // loading: all refused; activeSheet = .rename: all refused; onboarding model: savedEdits refused
    // each refusal: openPanels unchanged and panelPresenter not called
}
@MainActor @Test func openPanelTwiceBringsForwardWithoutDuplicating() async throws {
    // load one file; count presenter calls; openPanel(.quickActions) twice
    #expect(calls == [.quickActions, .quickActions])
    #expect(model.openPanels == [.quickActions])
    model.panelDidClose(.quickActions)
    #expect(model.openPanels.isEmpty)
}
@MainActor @Test func toolApplyBlockReasonOrder() async throws {
    // empty model: requiresFiles → "Open a folder first."; requiresFiles: false → nil
    // load one file → nil
    // activeSheet = .tagSource → "Close Get Tags first."; .rename → "Close Rename first."
    // setLoadingForTesting(true) with .rename still set → "Wait for the folder to finish loading."
}
@MainActor @Test func runSavedEditFromPanelClearsRunningFlag() async throws {
    // load one file, select it, run a one-step setValue group via runSavedEditFromPanel
    #expect(!model.isRunningSavedEdit)
    // and the edit landed (field value changed, file dirty)
}
```

  Precedence for `toolApplyBlockReason`, first match wins:
  1. loading → `Wait for the folder to finish loading.`
  2. `activeSheet == .rename` → `Close Rename first.`
  3. `activeSheet == .tagSource` → `Close Get Tags first.`
  4. `requiresFiles && tracks.isEmpty` → `Open a folder first.`
  5. otherwise `nil`

- [ ] **Step 2: Run** `make test-app` → the new tests fail to compile or fail.

- [ ] **Step 3: Implement.**
  - **`openPanel`:** applies the same rules as today's `present`. `.savedEdits` needs `activeSheet == nil && !needsOnboarding && !isLoading`; the other two need `canRunCommands`. If allowed, it inserts into `openPanels` and calls `panelPresenter?(panel)`, even when the panel is already open (that brings it forward).
  - **`runSavedEditFromPanel`:** sets `isRunningSavedEdit = true`, awaits `runActionGroup`, then sets it false (use `defer`).

- [ ] **Step 4: Run** `make test-app` → all pass.

- [ ] **Step 5: Commit** `M8: tool panel state and Apply gating in LibraryModel`.

---

### Task 3: Floating panels replace the three sheets

**Files:**
- Create: `App/Features/ToolPanels/ToolPanelController.swift` (`ToolPanelController`, `ToolPanelWindow: NSPanel`)
- Rename (`git mv`) and convert:
  - `App/Features/FileList/QuickActionsSheet.swift` → `App/Features/ToolPanels/QuickActionsPanel.swift` (`QuickActionsPanel`)
  - `App/Features/FileList/TrackNumberSheet.swift` → `App/Features/ToolPanels/TrackNumberPanel.swift` (`TrackNumberPanel`)
  - `App/Features/ActionGroups/ActionGroupsSheet.swift` → `App/Features/ActionGroups/ActionGroupsPanel.swift` (`ActionGroupsPanel`)
- Modify: `App/LinerApp.swift` (entry points, `.sheet(item:)` switch, `libraryWindowIsKey`, controller wiring), `App/Features/FileList/LibraryModel.swift` (`ActiveSheet` shrinks to `rename, tagSource`; `present` loses the `.savedEdits` branch)
- Modify: `AppTests/LibraryModelIntegrationTests.swift`. `savedEditsSheetOpensWithoutFiles` and `commandsDisabledWhileSheetOpen` use removed cases. Rewrite them against `openPanel` / `.rename` with the same intent.
- `make gen` after moving files, if `project.yml` globs need regenerating.

**Interfaces:**
- Consumes: everything Task 2 produces.
- Produces:
  - `@MainActor final class ToolPanelController: NSObject, NSWindowDelegate`, with `init(model: LibraryModel)`, `func show(_ panel: ToolPanel)` and `func closeAll()`
  - `final class ToolPanelWindow: NSPanel`. Task 4 identifies panels with `window is ToolPanelWindow`.
  - Each panel view takes `(model: LibraryModel, close: @escaping () -> Void)` and calls `close()` where it called `dismiss()`.

- [ ] **Step 1: Build the controller.**
  - Each panel is created lazily, once:
    - styleMask `[.titled, .closable, .resizable, .utilityWindow]`
    - `isFloatingPanel = true`, `hidesOnDeactivate = true`, `becomesKeyOnlyIfNeeded = false`, `isReleasedWhenClosed = false`
    - title per Global Constraints
    - content `NSHostingController(rootView:)`
  - `contentMinSize` is today's sheet size: Quick Actions 700×540, Number 640×500, Saved Edits 780×540. In each view, change the fixed `.frame(width:height:)` to `.frame(minWidth:minHeight:)` with the same numbers, plus `maxWidth/maxHeight: .infinity`.
  - **Position:** `setFrameAutosaveName("ToolPanel.<rawValue>")`. If `setFrameUsingName` finds nothing, place the panel inside the library window's top-right: 20 pt from its right edge and 60 pt below its top. `LibraryWindowMarker.window` is the library window; make it reachable (for example `fileprivate` → internal) without changing what it stores.
  - **`show`:** `makeKeyAndOrderFront`.
  - **`windowShouldClose`:** returns `false` for Saved Edits while `model.isRunningSavedEdit`. This covers the red button, ⌘W and `performClose`.
  - **`windowWillClose`:** calls `model.panelDidClose(panel)`.

- [ ] **Step 2: Wire it in `LinerApp`.**
  - Create one controller for the app's model. Set `model.panelPresenter = { controller.show($0) }`.
  - Call `closeAll()` when the library window closes (`NSWindow.willCloseNotification` for the library window).
  - Every `present(.numbering)`, `present(.quickActions)` and `present(.savedEdits)` becomes `openPanel(...)`: menu, toolbar, and `SavedEditsMenuItems`.
  - The Tags-menu and toolbar `.disabled` conditions stay as they are.
  - Remove the three cases from the `.sheet(item:)` switch.
  - The `didBecomeKeyNotification` handler sets `libraryWindowIsKey` true for the library window **or** any `ToolPanelWindow`.

- [ ] **Step 3: Convert the views.**
  - Apply/Run no longer close the panel.
  - Quick Actions and Number: `Cancel` → `Close`, keeping `.keyboardShortcut(.cancelAction)`.
  - Apply is disabled when `model.toolApplyBlockReason() != nil` or there is no change, with `.help(reason ?? "")`. The caption slot shows the reason when present, else `No changes to apply.` when nothing changes.
  - Saved Edits:
    - Run is disabled when `selectedGroupIsEmpty || model.isRunningSavedEdit || model.toolApplyBlockReason() != nil`, with the reason as help and caption.
    - `runSelected` calls `model.runSavedEditFromPanel`.
    - `Done` is disabled while running.
    - Remove `@State isRunning` and `interactiveDismissDisabled`. The spinner reads `model.isRunningSavedEdit`.
  - Keep `defaultFocus`, Delete and move menus, and accessibility labels unchanged.

- [ ] **Step 4: Run** `make build` and `make test-app` → both pass.

- [ ] **Step 5: Commit** `M8: Quick Actions, Number Tracks and Saved Edits open in floating panels`.

---

### Task 4: Esc closes, Undo routing, Custom Sources window

**Files:**
- Create: `App/Features/ToolPanels/EscapeCloses.swift` (`EscapeKeyPolicy` + `.closesOnEscape(isEnabled:)` modifier)
- Create: `App/UndoRouting.swift` (`UndoRouting`)
- Modify: `App/LinerApp.swift` (Undo/Redo use `UndoRouting`; new `Window` scene), the three panel views and `App/Features/Preferences/CustomSourceList.swift` (add `.closesOnEscape`), `App/Features/Preferences/SettingsView.swift` (open the window instead of the sheet)
- Test: create `AppTests/ToolPanelKeyboardTests.swift`

**Interfaces:**
- Produces:
  - `enum EscapeKeyPolicy { static func shouldClose(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, eventIsInWindow: Bool, windowHasAttachedSheet: Bool, hasMarkedText: Bool, isEnabled: Bool) -> Bool }`
  - `extension View { func closesOnEscape(isEnabled: Bool = true) -> some View }`
  - `enum UndoRouting { enum KeyWindow { case library, toolPanel, other, none }; enum Route { case fieldEditor, model, none }; static func route(keyWindow: KeyWindow, fieldEditorActive: Bool, pendingFieldEdit: Bool) -> Route }`

- [ ] **Step 1: Confirm and record the Esc cause.** Read how Esc reaches `.keyboardShortcut(.cancelAction)` when a text field is first responder. The suspected cause is that the field editor (`NSTextView`) maps Esc to `cancelOperation:` → `complete:` and consumes it. Write the conclusion, with its evidence, in the task report. The fix below does not depend on the exact cause, because it sees the key event before any responder does.

- [ ] **Step 2: Write failing tests**

```swift
@Test func escapeClosesFromAnyPlainFocus() {
    #expect(EscapeKeyPolicy.shouldClose(keyCode: 53, modifiers: [], eventIsInWindow: true,
        windowHasAttachedSheet: false, hasMarkedText: false, isEnabled: true))
}
@Test func escapeDoesNotClose() {
    // each alone flips the result to false:
    // keyCode 36; modifiers [.command] / [.option] / [.control] / [.shift];
    // eventIsInWindow false; windowHasAttachedSheet true (a confirmation dialog);
    // hasMarkedText true (IME composition); isEnabled false (saved edit running)
}
@Test func undoRoutes() {
    #expect(UndoRouting.route(keyWindow: .library, fieldEditorActive: true, pendingFieldEdit: true) == .fieldEditor)
    #expect(UndoRouting.route(keyWindow: .library, fieldEditorActive: true, pendingFieldEdit: false) == .model)
    #expect(UndoRouting.route(keyWindow: .library, fieldEditorActive: false, pendingFieldEdit: false) == .model)
    #expect(UndoRouting.route(keyWindow: .toolPanel, fieldEditorActive: true, pendingFieldEdit: false) == .fieldEditor)
    #expect(UndoRouting.route(keyWindow: .toolPanel, fieldEditorActive: false, pendingFieldEdit: false) == .model)
    #expect(UndoRouting.route(keyWindow: .other, fieldEditorActive: true, pendingFieldEdit: false) == .fieldEditor)
    #expect(UndoRouting.route(keyWindow: .other, fieldEditorActive: false, pendingFieldEdit: false) == .none)
    #expect(UndoRouting.route(keyWindow: .none, fieldEditorActive: false, pendingFieldEdit: false) == .none)
}
```

  The `.library` rows are today's behavior. Keep them identical.

- [ ] **Step 3: Implement.**
  - **`closesOnEscape`:**
    - Installs an `NSEvent.addLocalMonitorForEvents(matching: .keyDown)` through a small `NSViewRepresentable` that knows its window. Remove the monitor when the view leaves its window.
    - When `EscapeKeyPolicy.shouldClose(...)` is true, it calls `window.performClose(nil)` and returns `nil`. Otherwise it returns the event.
    - `hasMarkedText` reads the window's first responder as `NSTextInputClient`.
    - Apply it to the three panel roots. Saved Edits passes `isEnabled: !model.isRunningSavedEdit`.
  - **Undo:** `LinerApp`'s Undo/Redo map the key window to a `KeyWindow`: library marker → `.library`; `is ToolPanelWindow` → `.toolPanel`; any other window → `.other`; no key window → `.none`. Then they switch on `UndoRouting.route`. Delete the old private `undoRoute`.
  - **Custom Sources:**
    - Add `Window("Custom Sources", id: "customSources") { CustomSourceList(model: model).closesOnEscape() }` with `.defaultPosition(.center)`, `.defaultSize(width: 920, height: 600)` and `.restorationBehavior(.disabled)`.
    - `SettingsView`'s button calls `openWindow(id: "customSources")`. Remove the `.sheet` and `showingCustomSources`.
    - Check that `CustomSourceList`'s Done still closes the window, using `dismissWindow(id:)` if `dismiss` does not. Its fixed frame may become a minimum.

- [ ] **Step 4: Run** `make build` and `make test-app` → both pass.

- [ ] **Step 5: Commit** `M8: Esc closes tool windows; Undo in panels; Custom Sources in its own window`.

**Esc cause (recorded during Task 4):** Confidence in the exact original failure is medium-low. With the field editor as first responder in a SwiftUI `.sheet`, Esc does not run the `.cancelAction` button's action, so that mechanism is real. But the sheet still closed in the probe, through SwiftUI's own sheet Esc handling, so "the sheet stays open" was not reproduced. In the new hosts (`NSPanel` tool panels and the `Window` scene), Esc already closed from a text field before the monitor existed. Evidence is in-process synthetic Esc events posted through `NSApp.postEvent` in a scratch `.app` and in the real panels (detail: `.superpowers/sdd/2026-12-06-m8-tool-windows/task-4-report.md`). Not confirmed: a real hardware Esc, Esc with a Picker menu open, Esc over a live confirmation dialog, Esc during a real Saved Edits run, and the Done button by mouse.

---

### Task 5: Manual verification script and docs

**Files:**
- Create: `docs/m8-tool-windows-manual-verification.md`
- Modify: `CLAUDE.md`. In the M6 paragraph, "manager sheet" → "manager panel". Add one line near the M8 text saying the three tools are floating `NSPanel`s owned by `ToolPanelController`, with gating in `LibraryModel.toolApplyBlockReason`.

- [ ] **Step 1: Write the script.** Use the style of `docs/m8-states-manual-verification.md`: numbered sections, each check with steps and an **Expected** line. Sections:
  1. **Panels float.** Each of the three opens from the toolbar, the Tags menu and its shortcut. Clicking the file list keeps the panel above. Switching to another app hides it; returning shows it. Reopening a panel that is already open brings it forward and keeps typed text.
  2. **Live preview.** Selecting other files updates the preview. Apply keeps the panel open, shows the flash, and ⌘Z (no field focused) undoes it. ⌘Z while typing in Find undoes typing only.
  3. **Esc.** Covers every panel and the Custom Sources window, with focus in a text field, a list, a checkbox, a closed picker, and nothing. Esc with a confirmation dialog showing closes only the dialog. Esc during a Saved Edits run does nothing, and the red button and ⌘W don't close it either.
  4. **Gating.** Open Get Tags: Apply/Run grey out with `Close Get Tags first.`. The same for Rename and for loading a large folder. With no folder, Saved Edits Run shows `Open a folder first.`.
  5. **Whole field only.**
     - Names `aaaaaa` and `aaaaaaaa`: with the box on, only `aaaaaa` changes.
     - The same in a saved edit step.
     - An existing saved edit made before this build still runs as before.
  6. **Custom Sources window.** Opens centered on screen from Settings, fully on screen, and brings itself forward if already open.
  7. **Position memory.** Move a panel, close it, reopen it: it opens where you left it, including after relaunch.
  8. **VoiceOver.** Each panel's title is read, and Close / Apply / Whole field only are read by name.

- [ ] **Step 2: Commit** `M8: tool windows manual verification; CLAUDE.md`. Also stage the spec `docs/superpowers/specs/2026-12-06-m8-tool-windows-design.md` and this plan `docs/superpowers/plans/2026-12-06-m8-tool-windows.md` in this commit.

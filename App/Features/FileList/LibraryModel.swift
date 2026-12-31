import AppKit
import Foundation
import ImageIO
import MetaCore
import Observation
import TagKit
import TagSources
import UniformTypeIdentifiers

/// The one modal sheet the library window can show at a time (M8: menu commands open these).
enum ActiveSheet: String, Identifiable {
    case rename, tagSource, restoreBackup
    var id: String {
        rawValue
    }
}

/// The tool panels (M8). Each can be open at most once.
enum ToolPanel: String, CaseIterable, Identifiable {
    case quickActions, numbering, savedEdits
    var id: String {
        rawValue
    }
}

/// The file-list window's state: the editable track set (`EditingState`), selection,
/// and column layout. All tag I/O goes through `TagStore` off the main thread
/// (NFR-01); this object only ever holds `Sendable` snapshots. Edits are in-memory
/// until `save()`, which writes the diff through the backup + atomic path.
@MainActor
@Observable
final class LibraryModel {
    var activeSheet: ActiveSheet?
    var showsTagPanel: Bool = true
    /// A saved edit waiting for confirmation to run on the whole list (nothing selected).
    var pendingWholeListRun: ActionGroup?
    /// Set by the app from window key notifications; when false, Undo/Redo menu items stay
    /// enabled so they can reach a focused text field's own undo.
    var libraryWindowIsKey: Bool = true
    /// Set by the app from window key notifications: a tool panel (not the library window
    /// itself) is key. Undo/Redo stay enabled then, so ⌘Z reaches a panel text field's own
    /// undo; `UndoRouting` sends it to the model when no field is active.
    var toolPanelIsKey: Bool = false

    /// A sheet is open, a folder is loading or a Saved Edit is running, so commands that
    /// change the list wait.
    var isBusy: Bool {
        activeSheet != nil || isLoading || isRunningSavedEdit
    }

    var canRunCommands: Bool {
        !tracks.isEmpty && !isBusy
    }

    /// `canRunCommands` for menu items that act on the library window.
    var canRunLibraryCommands: Bool {
        canRunCommands && libraryWindowIsKey
    }

    static let noFolderReason = String(localized: "Open a folder first.")

    /// A user-given name, or "Untitled" when it is empty.
    static func displayName(_ name: String) -> String {
        name.isEmpty ? String(localized: "Untitled") : name
    }

    // MARK: Tool panels

    private(set) var openPanels: Set<ToolPanel> = []
    /// Set by the app; called to show or bring forward a panel.
    var panelPresenter: ((ToolPanel) -> Void)?
    /// True while a saved edit started from the Saved Edits panel is running.
    private(set) var isRunningSavedEdit = false
    /// A running split by chapters (#61); Quit cancels it and waits for its cleanup.
    var runningSplit: Task<Void, Never>?
    /// A running rename or restore, which moves files on disk; Quit waits for it (#94).
    private(set) var runningFileMove: Task<Void, Never>?
    /// What Quit says while it waits for `runningFileMove`.
    private var fileMoveQuitNotice = ""

    /// Opens (or brings forward) a panel, under the same rules as `present`.
    func openPanel(_ panel: ToolPanel) {
        switch panel {
        case .savedEdits:
            guard activeSheet == nil, !needsOnboarding, !isLoading else { return }
        case .quickActions, .numbering:
            guard canRunCommands else { return }
        }
        openPanels.insert(panel)
        panelPresenter?(panel)
    }

    func panelDidClose(_ panel: ToolPanel) {
        openPanels.remove(panel)
    }

    /// Why a panel's Apply button is disabled right now, or nil when it can run.
    func toolApplyBlockReason(requiresFiles: Bool = true) -> String? {
        if isLoading {
            return String(localized: "Wait for the folder to finish loading.")
        }
        if activeSheet == .rename {
            return String(localized: "Close Rename first.")
        }
        if activeSheet == .tagSource {
            return String(localized: "Close Get Tags first.")
        }
        if activeSheet == .restoreBackup {
            return String(localized: "Close Restore from Backup first.")
        }
        if requiresFiles, tracks.isEmpty {
            return Self.noFolderReason
        }
        return nil
    }

    /// Runs a Saved Edit from any place (panel, menus, toolbar, the run-on-all question),
    /// tracked so Quit, Save and the unsaved-changes prompt wait for its cover step (#99).
    func runSavedEdit(_ group: ActionGroup) async {
        // A second Run while one is in progress is ignored, so the edit isn't applied twice.
        guard !isRunningSavedEdit else { return }
        isRunningSavedEdit = true
        defer { isRunningSavedEdit = false }
        // Kept as a task so the unsaved-changes prompt's Save can wait for the run to finish.
        let run = Task { await runActionGroup(group) }
        savedEditRun = run
        await run.value
        savedEditRun = nil
    }

    /// The Saved Edit run in progress, if any (see `runSavedEdit`).
    private var savedEditRun: Task<Void, Never>?

    // MARK: Flash messages

    /// A short message shown over the bottom of the list: a success, or why something
    /// was refused (#94).
    private(set) var flash: String?
    /// Whether `flash` reports a success (green check) or a refusal (red cross).
    private(set) var flashKind: FlashKind = .success

    enum FlashKind {
        case success, refused
    }

    var flashDuration: Duration = .seconds(4)
    private var flashTask: Task<Void, Never>?

    /// Test seam: sets the loading flag without running a load.
    func setLoadingForTesting(_ value: Bool) {
        isLoading = value
    }

    /// Shows `text` in the status bar; a newer flash replaces it and restarts the timer.
    func showFlash(_ text: String, kind: FlashKind = .success) {
        flash = text
        flashKind = kind
        flashTask?.cancel()
        let duration = flashDuration
        flashTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.flash = nil
        }
    }

    func present(_ sheet: ActiveSheet) {
        guard canRunCommands else { return }
        activeSheet = sheet
    }

    func requestRun(_ group: ActionGroup) async {
        if selection.isEmpty {
            pendingWholeListRun = group
            return
        }
        await runSavedEdit(group)
    }

    /// The run-on-all question's Run.
    func confirmWholeListRun() async {
        guard let group = pendingWholeListRun else { return }
        pendingWholeListRun = nil
        await runSavedEdit(group)
    }

    var undoMenuEnabled: Bool {
        libraryWindowIsKey && !toolPanelIsKey ? (canUndo || pendingFieldEdit != nil) : true
    }

    var redoMenuEnabled: Bool {
        libraryWindowIsKey && !toolPanelIsKey ? (canRedo || pendingFieldEdit != nil) : true
    }

    private(set) var editing = EditingState()
    var selection: Set<URL> = [] {
        didSet {
            if selection != oldValue {
                Task { await refreshCoverPreview() }
            }
        }
    }

    /// Cover art to show in the inspector for the focused selection (ART-01); reflects
    /// any staged change immediately. nil means "no artwork".
    private(set) var displayedCover: Data?

    /// How the selected files' covers differ (#74). The cover well shows only the first
    /// file's cover, so it says when the others differ. nil: one file, or all the same.
    enum CoverMix: Equatable {
        /// Two or more different covers.
        case differ
        /// One cover, and some files have none.
        case someMissing
    }

    private(set) var coverMix: CoverMix?

    private(set) var columns: [ColumnSpec]
    private(set) var isLoading = false

    /// A failure to show as an alert (#12), or nil. Failed files stay dirty so a later
    /// save retries them.
    var alert: AppAlert?

    /// A Tag Panel edit typed but not yet committed to the editing state. Lets Save (⌘S)
    /// work while a field is still being edited.
    private(set) var pendingFieldEdit: PendingFieldEdit?

    /// Goes up whenever the values change underneath the Tag Panel: a load, Don't Save,
    /// or Undo/Redo on the model. The Tag Panel's boxes watch it to drop focus and show
    /// the new values, because a focused box otherwise keeps its old text.
    private(set) var tagPanelResetCount = 0

    private(set) var sortColumnID: String?
    private(set) var sortAscending = true

    /// Arbitrary fields the user added to the Tag Panel beyond the common set (CST-02/04).
    /// Persisted in `sourceDefaults` (CST-03, #91).
    private(set) var customFieldKeys: [String] = [] {
        didSet {
            if customFieldKeys != oldValue {
                sourceDefaults.set(customFieldKeys, forKey: Self.customFieldsKey)
            }
        }
    }

    /// Standard fields the user hid from the Tag Panel (CST-02). Persisted.
    private(set) var hiddenTagPanelFields: [String] = [] {
        didSet {
            if hiddenTagPanelFields != oldValue {
                sourceDefaults.set(hiddenTagPanelFields, forKey: Self.hiddenFieldsKey)
            }
        }
    }

    /// The Tag Panel's field order once the user moves a field (#105); empty means the usual
    /// order. Persisted.
    private(set) var tagPanelFieldOrder: [String] = [] {
        didSet {
            if tagPanelFieldOrder != oldValue {
                sourceDefaults.set(tagPanelFieldOrder, forKey: Self.fieldOrderKey)
            }
        }
    }

    private let store = TagStore()
    /// Where originals are backed up before writes (injectable for tests).
    var backupStore = BackupStore()

    /// Where backups are listed, restored and counted: `backupStore`'s folder (the chosen
    /// one, see `backupFolder`) with the "Backups to keep" setting (#5, #85).
    var activeBackupStore: BackupStore {
        BackupStore(root: backupStore.root, keepPerFile: backupsToKeep)
    }

    /// The store save and rename back up into; nil while backups are off (#85).
    private var writeBackupStore: BackupStore? {
        backupsEnabled ? activeBackupStore : nil
    }

    private static let columnsDefaultsKey = "fileList.columns.v1"
    private static let customFieldsKey = "tagPanel.customFields"
    private static let hiddenFieldsKey = "tagPanel.hiddenFields"
    private static let fieldOrderKey = "tagPanel.fieldOrder"

    init() {
        columns = ColumnSpec.defaults
        loadOnboardingPreferences()
    }

    var tracks: [LoadedTrack] {
        editing.tracks
    }

    /// Shown in the status bar while Quit waits for a running save or Saved Edits run.
    private(set) var quitWaitNotice: String?

    var statusText: String {
        // First, so it shows even while a save has the status bar on "Loading…".
        if let quitWaitNotice {
            return quitWaitNotice
        }
        if isLoading {
            return String(localized: "Loading…")
        }
        if let flash {
            return flash
        }
        var parts = [CountText.files(tracks.count)]
        if !filterText.isEmpty {
            parts.append(String(localized: "\(visibleTracks.count) shown"))
        }
        if !selection.isEmpty {
            parts.append(String(localized: "\(selection.count) selected"))
        }
        if editing.dirtyCount > 0 {
            parts.append(String(localized: "\(editing.dirtyCount) unsaved"))
        }
        return parts.joined(separator: " — ")
    }

    // MARK: Loading (LIB-01/02/06)

    /// Loads all supported files under a folder (LIB-01) and selects them all, so the
    /// Tag Panel can edit them straight away. Discards unsaved edits: the UI goes through
    /// `requestOpenFolder`, which asks first.
    func openFolder(_ url: URL) async {
        await loadFiles(
            AudioLibraryScanner.scan(directory: url, recursive: includesSubfolders),
            selectingAll: true
        )
    }

    /// Merges a Finder drop (files and/or folders) into the current list (LIB-02) and
    /// selects every listed file. Re-reads every file, so unsaved edits are lost: the UI
    /// goes through `requestDrop`, which asks first.
    func addDropped(_ urls: [URL]) async {
        let incoming = AudioLibraryScanner.expand(urls, recursive: includesSubfolders)
        var merged = tracks.map(\.url)
        let known = Set(merged.map(\.path))
        for url in incoming where !known.contains(url.path) {
            merged.append(url)
        }
        await loadFiles(merged, selectingAll: true)
    }

    // MARK: Unsaved-changes guard (#50)

    /// The action waiting on the "Do you want to save the changes you made?" prompt. Set
    /// from the moment the prompt is shown until its answer has saved or discarded the
    /// edits; while set, other requests are ignored and a new Quit is cancelled.
    private(set) var pendingUnsavedAction: UnsavedChangesAction?
    /// True while an answer is being carried out, so a second answer is ignored.
    private var isResolvingUnsavedPrompt = false
    /// True while Quit waits, without a prompt, for a running save or Saved Edits run.
    private var quitIsWaitingForWork = false

    /// Set by the app: shows the prompt for `pendingUnsavedAction`. The prompt must call
    /// `answerUnsavedPrompt` exactly once.
    var unsavedPromptPresenter: (() -> Void)?

    /// Set by the app: finishes a quit or window close once the prompt is answered.
    /// `proceed` is false after Cancel or a failed save.
    var unsavedActionFinished: ((UnsavedChangesAction, _ proceed: Bool) -> Void)?

    /// Open Folder entry point: opens now when nothing is unsaved, otherwise asks first.
    /// Ignored while another prompt is pending.
    func requestOpenFolder(_ url: URL) async {
        guard pendingUnsavedAction == nil, !quitIsWaitingForWork else { return }
        guard canSave else {
            await openFolder(url)
            return
        }
        ask(.openFolder(url))
    }

    /// True when a Finder drop holds at least one supported audio file. The drop handler
    /// refuses other drops, so nothing reloads and no prompt appears.
    func acceptsDrop(_ urls: [URL]) -> Bool {
        AudioLibraryScanner.containsSupportedAudio(urls, recursive: includesSubfolders)
    }

    /// True when `requestDrop` would act on this drop: no prompt is up, Quit is not
    /// waiting, Liner isn't busy, and the drop holds audio. `handleDrop` refuses the
    /// rest. Checks the cheap state first, then the files once.
    func canAcceptDrop(_ urls: [URL]) -> Bool {
        pendingUnsavedAction == nil && !quitIsWaitingForWork && !isBusy && acceptsDrop(urls)
    }

    /// The drop handler: false when the drop is refused (Finder then slides the icon
    /// back), with a status-bar note saying why (#94).
    func handleDrop(_ urls: [URL]) -> Bool {
        // The open prompt, or the Quit in progress, already says what is happening.
        guard pendingUnsavedAction == nil, !quitIsWaitingForWork else { return false }
        if activeSheet != nil {
            showFlash(
                String(localized: "Finish or cancel the open window first, then drop again."),
                kind: .refused
            )
            return false
        }
        if isBusy {
            showFlash(
                String(localized: "Liner was busy, so the drop wasn't added. Drop again."),
                kind: .refused
            )
            return false
        }
        // What's left to refuse is a drop with no audio.
        guard canAcceptDrop(urls) else {
            showFlash(
                String(localized: "That drop has no audio files Liner can open."),
                kind: .refused
            )
            return false
        }
        Task { await requestDrop(urls, audioChecked: true) }
        return true
    }

    /// Drop entry point: merges now when nothing is unsaved, otherwise asks first.
    /// Ignored while another prompt is pending, and when the drop has no audio files.
    /// `audioChecked` is true when the caller already ran `canAcceptDrop`, so the dropped
    /// folders are not walked a second time.
    func requestDrop(_ urls: [URL], audioChecked: Bool = false) async {
        // While busy (a sheet, a load, a rename or a restore) a drop would start a second
        // load racing the first, so it is ignored, as Open Folder is disabled (#94).
        guard pendingUnsavedAction == nil, !quitIsWaitingForWork, !isBusy,
              audioChecked || acceptsDrop(urls) else { return }
        guard canSave else {
            await addDropped(urls)
            return
        }
        ask(.drop(urls))
    }

    /// Window close entry point: true when the library window may close now; otherwise
    /// shows the prompt (unless one is already pending) and returns false.
    func requestCloseWindow() -> Bool {
        // While Quit waits for running work, the Quit in progress decides; closing now
        // would start a second prompt it could not answer.
        guard pendingUnsavedAction == nil, !quitIsWaitingForWork else { return false }
        guard canSave else { return true }
        ask(.closeWindow)
        return false
    }

    /// Quit entry point (`applicationShouldTerminate`).
    /// - A prompt is already pending, or Quit is already waiting: `.cancel`.
    /// - A save or Saved Edits run is in progress: `.later`, with no prompt yet. Once the
    ///   work finishes, Quit asks only if something is still unsaved, else replies true.
    /// - Unsaved edits: `.later`, and the prompt is shown.
    /// - Otherwise: `.now`.
    func terminationDecision() -> TerminationDecision {
        if pendingUnsavedAction != nil || quitIsWaitingForWork {
            return .cancel
        }
        if saveInFlight != nil || isRunningSavedEdit || runningSplit != nil
            || runningFileMove != nil
        {
            quitIsWaitingForWork = true
            quitWaitNotice = if runningSplit != nil {
                String(localized: "Stopping the split, then quitting.")
            } else if runningFileMove != nil {
                fileMoveQuitNotice
            } else if isRunningSavedEdit {
                String(localized: "Quitting after the saved edit finishes.")
            } else {
                String(localized: "Quitting after the save finishes.")
            }
            Task { await quitAfterRunningWork() }
            return .later
        }
        guard canSave else { return .now }
        ask(.quit)
        return .later
    }

    private func quitAfterRunningWork() async {
        await waitForRunningWork()
        quitIsWaitingForWork = false
        quitWaitNotice = nil
        if pendingUnsavedAction != nil || isResolvingUnsavedPrompt {
            // Another prompt got in first; don't stack a second one this Quit can't
            // answer. Cancel the Quit instead.
            unsavedActionFinished?(.quit, false)
        } else if canSave {
            ask(.quit)
        } else {
            unsavedActionFinished?(.quit, true)
        }
    }

    /// Waits for a running split (cancelled first), rename or restore, Saved Edits panel
    /// run, then for any running save.
    private func waitForRunningWork() async {
        runningSplit?.cancel()
        await runningSplit?.value
        await runningFileMove?.value
        await savedEditRun?.value
        while let running = saveInFlight {
            _ = await running.value
        }
    }

    private func ask(_ action: UnsavedChangesAction) {
        pendingUnsavedAction = action
        unsavedPromptPresenter?()
    }

    /// The prompt's answer (called from its completion handler). Finishes in a task.
    func answerUnsavedPrompt(_ choice: UnsavedChoice) {
        Task { await resolveUnsavedPrompt(choice) }
    }

    /// Carries out the answer to the pending prompt.
    /// - Save: waits for running work, saves, and goes on only if every file saved. A
    ///   failure keeps the edits and shows the save-error alert.
    /// - Don't Save: waits for running work (so a write already started can finish), drops
    ///   the remaining edits at once, then goes on.
    /// - Cancel: does nothing.
    func resolveUnsavedPrompt(_ choice: UnsavedChoice) async {
        guard let action = pendingUnsavedAction, !isResolvingUnsavedPrompt else { return }
        isResolvingUnsavedPrompt = true
        let proceed: Bool
        switch choice {
        case .cancel:
            proceed = false
        case .save:
            await waitForRunningWork()
            proceed = await saveChanges()
        case .discard:
            await waitForRunningWork()
            discardUnsavedChanges()
            proceed = true
        }
        // From here nothing is unsaved (or the user cancelled), so new requests may run.
        pendingUnsavedAction = nil
        isResolvingUnsavedPrompt = false
        guard proceed else {
            unsavedActionFinished?(action, false)
            return
        }
        switch action {
        case let .openFolder(url):
            await openFolder(url)
        case let .drop(urls):
            await addDropped(urls)
        case .quit, .closeWindow:
            unsavedActionFinished?(action, true)
        }
    }

    /// Drops every unsaved edit at once: tags back to what was read from disk, staged
    /// covers and the pending Tag Panel edit cleared. Synchronous, so a Quit right after
    /// Don't Save sees nothing unsaved.
    private func discardUnsavedChanges() {
        pendingFieldEdit = nil
        editing.discardChanges()
        tagPanelResetCount += 1
        Task { await refreshCoverPreview() }
    }

    /// True while the "discard unsaved changes?" dialog for Reload is showing.
    var confirmingReload = false

    /// Reload entry point for the menu and toolbar: asks first when edits would be lost.
    func requestReload() {
        if canSave {
            confirmingReload = true
        } else {
            reload()
        }
    }

    /// Re-reads every currently listed file from disk (LIB-06), discarding unsaved edits.
    func reload() {
        load(tracks.map(\.url))
    }

    private func load(_ urls: [URL], selectingAll: Bool = false) {
        Task { await loadFiles(urls, selectingAll: selectingAll) }
    }

    /// Awaitable load (used by the UI via `load`, and directly by tests).
    /// `selectingAll` selects every loaded file (opening a folder, a drop); reload and
    /// rename leave the selection alone. `keepingEdits` is for the reload after a rename
    /// (old path → new) or restore (empty): those start only with nothing unsaved, so any
    /// edit unsaved now was typed while they ran, and it is put back on the reloaded file
    /// instead of being dropped (#31).
    func loadFiles(
        _ urls: [URL],
        selectingAll: Bool = false,
        keepingEdits moved: [URL: URL]? = nil
    ) async {
        isLoading = true
        flash = nil
        flashTask?.cancel()
        if moved == nil { pendingFieldEdit = nil }
        let loaded = await store.loadAll(urls: urls)
        var typed: [PendingSave] = []
        if moved != nil {
            commitPendingFieldEdit()
            typed = editing.pendingSaves()
        }
        pendingFieldEdit = nil
        editing = EditingState(loaded)
        if let moved, !typed.isEmpty {
            let loadedURLs = Set(loaded.map(\.url))
            var changes: [FieldChange] = []
            for item in typed {
                let target = moved[item.track.url.standardizedFileURL] ?? item.track.url
                guard loadedURLs.contains(target) else { continue }
                changes += item.fieldChanges(to: target)
                if let cover = item.coverChange { editing.setCover(cover, targets: [target]) }
            }
            editing.setFields(changes)
        }
        tagPanelResetCount += 1
        applySort()
        if selectingAll {
            filterText = ""
            selection = Set(tracks.map(\.url))
            // A newly opened folder starts the guide over.
            completedGuideSteps = []
            guideHiddenForFolder = false
        }
        isLoading = false
        await refreshCoverPreview()
    }

    // MARK: Editing (EDIT-01/02/04/06, NFR-03)

    /// Files an edit applies to: the current selection.
    private var editTargets: Set<URL> {
        selection
    }

    /// How `key` reads across the selection (drives the Tag Panel's mixed-value UI).
    func fieldState(_ key: String) -> FieldState {
        editing.fieldState(key, targets: editTargets)
    }

    /// Sets `key` to `value` (empty clears it) across `targets`, defaulting to the
    /// selection. Bulk edit when several files are selected (EDIT-01).
    func setField(_ key: String, value: String, targets: Set<URL>? = nil) {
        // `\\` in the text separates values (TAG-07, #34), and the symbols `display` shows
        // for line breaks and other invisible characters turn back into them (#52).
        editing.setField(
            key, values: MultiValue.split(VisibleText.stored(value)),
            targets: targets ?? editTargets
        )
    }

    /// Records an in-progress edit so Save can commit it. Edits that would change nothing
    /// are not kept, so they never enable Save.
    func notePendingFieldEdit(_ key: String, value: String, targets: Set<URL>? = nil) {
        let resolved = targets ?? editTargets
        guard !resolved.isEmpty else {
            pendingFieldEdit = nil
            return
        }
        let state = editing.fieldState(key, targets: resolved)
        let unchanged: Bool = if case .mixed = state {
            value.isEmpty
        } else {
            value == (state.uniformValue ?? "")
        }
        pendingFieldEdit = unchanged ? nil : PendingFieldEdit(
            key: key,
            value: value,
            targets: resolved
        )
    }

    /// Applies the pending edit (if any) to the files it was typed against.
    func commitPendingFieldEdit() {
        guard let edit = pendingFieldEdit else { return }
        pendingFieldEdit = nil
        setField(edit.key, value: edit.value, targets: edit.targets)
    }

    /// Drops the pending edit when it is for `key`.
    func discardPendingFieldEdit(for key: String) {
        if pendingFieldEdit?.key == key {
            pendingFieldEdit = nil
        }
    }

    /// True when Save has something to write: committed changes or a pending edit.
    var canSave: Bool {
        hasUnsavedChanges || pendingFieldEdit != nil
    }

    func clearField(_ key: String, targets: Set<URL>? = nil) {
        editing.setField(key, values: [], targets: targets ?? editTargets)
    }

    /// What `addCustomField` did, so the Tag Panel can say so (#47).
    enum AddFieldOutcome: Equatable {
        case added(String)
        /// A hidden standard field, shown again.
        case shownAgain(String)
        /// Already in the panel (names are capitalized, so "My=Key" is "MY=KEY").
        case alreadyShown(String)
        case empty
    }

    /// Adds an arbitrary field to the Tag Panel for editing (CST-04), named in capitals.
    /// Adding a hidden standard field shows it again; adding one already shown changes
    /// nothing, and the outcome says so (#47).
    @discardableResult
    func addCustomField(_ key: String) -> AddFieldOutcome {
        let normalized = TagKey.normalized(key.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !normalized.isEmpty else { return .empty }
        if tagPanelFieldKeys.contains(normalized) {
            return .alreadyShown(normalized)
        }
        if ColumnSpec.candidates.contains(where: { $0.key == normalized }) {
            hiddenTagPanelFields.removeAll { $0 == normalized }
            return .shownAgain(normalized)
        }
        customFieldKeys.append(normalized)
        return .added(normalized)
    }

    /// The Tag Panel field to focus next (#47): set after adding a field, cleared by the
    /// row that takes focus.
    var tagPanelFocusRequest: String?

    /// Takes a custom field off the Tag Panel (CST-02). The tag itself stays in the files,
    /// and a column showing it stays until the user hides it.
    func removeCustomField(_ key: String) {
        customFieldKeys.removeAll { $0 == key }
        // Added again later, it goes to the end like any new field.
        tagPanelFieldOrder.removeAll { $0 == key }
    }

    /// The fields the Tag Panel shows (CST-02): the standard ones not hidden, then the
    /// custom ones, in the order added, unless the user moved them (#105).
    var tagPanelFieldKeys: [String] {
        orderedTagPanelFields.filter { !hiddenTagPanelFields.contains($0) }
    }

    enum TagPanelMove { case up, down }

    /// Every field the panel can show, standard and custom, in the user's order (#105):
    /// those the saved order names, in that order, then the rest in their usual order.
    /// Hidden fields keep their place, so a field shown again comes back where it was.
    var orderedTagPanelFields: [String] {
        let all = ColumnSpec.candidates.map(\.key) + customFieldKeys
        return tagPanelFieldOrder.filter(all.contains)
            + all.filter { !tagPanelFieldOrder.contains($0) }
    }

    /// The shown field that `key` would trade places with, if there is one.
    private func tagPanelNeighbour(of key: String, _ direction: TagPanelMove) -> String? {
        let shown = tagPanelFieldKeys
        guard let index = shown.firstIndex(of: key) else { return nil }
        let other = direction == .up ? index - 1 : index + 1
        return shown.indices.contains(other) ? shown[other] : nil
    }

    /// The Tag Panel field being dragged, set when the drag starts (#105). Known before the
    /// drag's data is read, so the rows can move while the pointer moves.
    private(set) var draggedTagPanelField: String?

    func tagPanelDragStarted(_ key: String) {
        draggedTagPanelField = key
    }

    /// The pointer reached `key`'s row during a drag: the dragged field takes its place now.
    /// A drag dropped outside the panel keeps the last order shown.
    func tagPanelDragEntered(_ key: String) {
        guard let dragged = draggedTagPanelField else { return }
        moveTagPanelField(dragged, onto: key)
    }

    func tagPanelDragEnded() {
        draggedTagPanelField = nil
    }

    func canMoveTagPanelField(_ key: String, _ direction: TagPanelMove) -> Bool {
        tagPanelNeighbour(of: key, direction) != nil
    }

    /// Moves a Tag Panel field one place up or down among the shown fields, past any
    /// hidden ones, and saves the order (#105).
    func moveTagPanelField(_ key: String, _ direction: TagPanelMove) {
        guard let neighbour = tagPanelNeighbour(of: key, direction) else { return }
        moveTagPanelField(key, onto: neighbour)
    }

    /// Puts a shown field in another shown field's place, as dropping it there does: above
    /// that field when moving up, below it when moving down. Saves the order (#105).
    func moveTagPanelField(_ key: String, onto target: String) {
        let shown = tagPanelFieldKeys
        guard key != target, let from = shown.firstIndex(of: key),
              let to = shown.firstIndex(of: target) else { return }
        var order = orderedTagPanelFields
        order.removeAll { $0 == key }
        guard let at = order.firstIndex(of: target) else { return }
        order.insert(key, at: to < from ? at : at + 1)
        tagPanelFieldOrder = order
    }

    func isTagPanelFieldShown(_ key: String) -> Bool {
        tagPanelFieldKeys.contains(key)
    }

    /// Shows or hides a standard field in the Tag Panel; for a custom field, hiding removes
    /// it (CST-02).
    func setTagPanelField(_ key: String, shown: Bool) {
        if customFieldKeys.contains(key) {
            if !shown {
                removeCustomField(key)
            }
        } else if shown {
            hiddenTagPanelFields.removeAll { $0 == key }
        } else if !hiddenTagPanelFields.contains(key) {
            hiddenTagPanelFields.append(key)
        }
    }

    // MARK: Cover art (ART-01/02/03/05)

    /// The selected file whose cover is shown (first selected, in display order).
    var coverFocusURL: URL? {
        tracks.first { selection.contains($0.url) }?.url
    }

    /// Stages cover art for all selected files and shows it immediately (ART-02). Bytes
    /// that don't decode as a real image (Ruling 13) are rejected rather than staged — the
    /// single choke point behind drag/drop, the file picker, and paste in `TagPanel`, as
    /// well as `applyReleaseMatch`'s own gate for online sources.
    func setCover(_ data: Data) {
        guard !selection.isEmpty, let mime = Self.decodedImageMimeType(data) else { return }
        editing.setCover(.set(data: data, mimeType: mime), targets: selection)
        displayedCover = data
        coverMix = nil
    }

    /// Stages cover removal for all selected files (ART-03).
    func removeCoverArt() {
        guard !selection.isEmpty else { return }
        editing.setCover(.remove, targets: selection)
        displayedCover = nil
        coverMix = nil
    }

    /// Stages the clipboard's image as the selection's cover (ART-02, Edit ▸ Paste Cover
    /// and the Tag Panel's Paste). Returns false, changing nothing, when it holds no image.
    @discardableResult
    func pasteCover(from pasteboard: NSPasteboard = .general) -> Bool {
        guard let image = NSImage(pasteboard: pasteboard),
              let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        else { return false }
        setCover(png)
        return true
    }

    // MARK: Remove tags (EDIT-06)

    /// Set by Edit ▸ Remove Tags… and the file list's menu; the window asks first, because
    /// the cover part can't be undone with ⌘Z.
    var confirmingRemoveTags = false

    /// Menu items that act on the selected files.
    var canEditSelection: Bool {
        canRunLibraryCommands && !selection.isEmpty
    }

    /// Removes every field and the cover from the selected files (EDIT-06): one undoable
    /// field change plus a staged cover removal, written by Save through the backup path.
    /// shortcut: clears what TagLib's property map exposes; frames it doesn't map (e.g. ID3
    /// PRIV) stay. Add a TagKit strip call if a full wipe is needed.
    func removeTags() {
        let selected = tracks.filter { selection.contains($0.url) }
        guard !selected.isEmpty else { return }
        editing.setFields(selected.flatMap { track in
            track.tags.fields.keys.map { FieldChange(key: $0, values: [], targets: [track.url]) }
        })
        removeCoverArt()
        showFlash(String(
            localized: "Removed tags from \(CountText.files(selected.count)) — review, then Save."
        ))
    }

    /// Selects every file the filter shows.
    func selectAllFiles() {
        selection = Set(visibleTracks.map(\.url))
    }

    // MARK: Filter (#70)

    /// Text typed in the status bar's filter field. Changing it deselects files it hides,
    /// so an edit never reaches a file the user can't see.
    var filterText = "" {
        didSet {
            guard filterText != oldValue else { return }
            selection = selection.filter { url in
                tracks.first { $0.url == url }.map(matchesFilter) ?? false
            }
        }
    }

    /// Goes up when Edit ▸ Filter Files… asks the filter field to take focus.
    private(set) var filterFocusRequest = 0

    func focusFilter() {
        filterFocusRequest += 1
    }

    /// Rows the file list shows: files whose name or any tag value contains the filter
    /// text, plus selected files, so a row being edited doesn't vanish mid-edit.
    var visibleTracks: [LoadedTrack] {
        filterText.isEmpty ? tracks : tracks
            .filter { matchesFilter($0) || selection.contains($0.url) }
    }

    /// The filter has text that hides files (spaces alone hide none).
    var filterIsActive: Bool {
        !filterText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func matchesFilter(_ track: LoadedTrack) -> Bool {
        let query = filterText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return true }
        return track.fileName.localizedStandardContains(query)
            || track.tags.fields.values
            .contains { $0.contains { $0.localizedStandardContains(query) } }
    }

    // MARK: Copy / Paste Tags (#70)

    /// Fields copied by Edit ▸ Copy Tags. Kept in the app, not on the system clipboard,
    /// so ⌘C/⌘V in text fields are unaffected.
    private(set) var copiedTags: TrackTags?

    /// Copies the fields of the first selected file (in list order).
    func copyTags() {
        guard let url = coverFocusURL,
              let track = tracks.first(where: { $0.url == url }) else { return }
        copiedTags = track.tags
        showFlash(String(localized: "Copied tags from \(track.fileName)."))
    }

    /// Sets every copied field on the selected files as one undo step. Fields the copied
    /// file doesn't have are left as they are. Cover art and `fileOnlyKeys` aren't copied.
    func pasteTags() {
        guard let copied = copiedTags else { return }
        let targets = tracks.filter { selection.contains($0.url) }.map(\.url)
        let fields = copied.fields.filter { !Self.fileOnlyKeys.contains($0.key) }
        applyFieldEdits(targets.flatMap { url in
            fields.map { (url: url, key: $0.key, values: $0.value) }
        })
    }

    /// Fields that describe how one file was encoded (TagLib's names, plus the raw Vorbis
    /// `ENCODER`); pasting them would write wrong facts onto another file.
    static let fileOnlyKeys: Set<String> = ["ENCODER", "ENCODING", "ENCODEDBY", "ENCODINGTIME"]

    // MARK: Clear Field (#70)

    /// The Tag Panel field that has keyboard focus, set by its row; Edit ▸ Clear Field acts on it.
    var focusedTagKey: String?

    /// Clears the focused Tag Panel field across the selection and drops the typed text.
    func clearFocusedField() {
        guard let key = focusedTagKey, !selection.isEmpty else { return }
        discardPendingFieldEdit(for: key)
        clearField(key)
        tagPanelResetCount += 1
    }

    /// Set by Edit ▸ Remove Cover… and the Tag Panel's Remove; the window asks first,
    /// because cover changes can't be undone with ⌘Z.
    var confirmingRemoveCover = false

    /// Refreshes the displayed cover from the staged change, or from disk if none.
    func refreshCoverPreview() async {
        guard let url = coverFocusURL else {
            displayedCover = nil
            coverMix = nil
            return
        }
        if let change = editing.pendingCover(for: url) {
            if case let .set(data, _) = change {
                displayedCover = data
            } else {
                displayedCover = nil
            }
        } else {
            let result = await Task.detached(priority: .userInitiated) {
                TagStore.readCover(url: url)
            }.value
            guard coverFocusURL == url else { return }
            displayedCover = result?.data
        }
        await refreshCoverMix()
    }

    /// Compares every selected file's cover, staged change first, else the one on disk.
    /// shortcut: reads each selected file once per selection change; cap it if large
    /// selections get slow.
    private func refreshCoverMix() async {
        let selected = selection
        guard selected.count > 1 else {
            coverMix = nil
            return
        }
        let sources = selected.map { (url: $0, staged: editing.pendingCover(for: $0)) }
        let mix = await Task.detached(priority: .userInitiated) { () -> CoverMix? in
            var first: Data?
            var missing = false
            for source in sources {
                let cover: Data? = switch source.staged {
                case let .set(data, _): data
                case .remove: nil
                case nil: TagStore.readCover(url: source.url)?.data
                }
                guard let cover else {
                    missing = true
                    continue
                }
                if let first, first != cover {
                    return CoverMix.differ
                }
                first = first ?? cover
            }
            return missing && first != nil ? CoverMix.someMissing : nil
        }.value
        if selection == selected {
            coverMix = mix
        }
    }

    /// A genuine image decode (not just magic-byte sniffing) — the gate every cover-art
    /// entry point (online sources via `applyReleaseMatch`, and `setCover` for drag/drop,
    /// the file picker, and paste) must pass before bytes are staged (Ruling 13).
    /// `NSImage(data:)` is too lenient for this: it can return a non-nil image backed by a
    /// representation that fails to actually decode, so this goes through `CGImageSource`
    /// and forces the decode of the first frame. Returns the decoded image's type, or nil
    /// when it doesn't decode. Not private: `TagPanel`'s drop handler reuses it so a
    /// rejected drop reports failure instead of silently no-oping, and export names the
    /// file by it. Nonisolated for off-main reads.
    nonisolated static func decodedImageType(_ data: Data) -> UTType? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceCreateImageAtIndex(source, 0, nil) != nil,
              let type = CGImageSourceGetType(source) else { return nil }
        return UTType(type as String) ?? .image
    }

    /// The MIME type of `data` (from the decoded image's type, so HEIC or GIF isn't
    /// labelled JPEG), or nil when it doesn't decode.
    nonisolated static func decodedImageMimeType(_ data: Data) -> String? {
        decodedImageType(data).map { $0.preferredMIMEType ?? "application/octet-stream" }
    }

    /// The Export button's file type and default name, from the decoded type, so a GIF or
    /// HEIC cover isn't saved as .jpg. JPEG, and anything that doesn't decode, is cover.jpg.
    nonisolated static func coverExport(_ data: Data) -> (type: UTType, fileName: String) {
        let type = decodedImageType(data) ?? .jpeg
        return (type, "cover." + (type == .jpeg ? "jpg" : type.preferredFilenameExtension ?? "jpg"))
    }

    var canUndo: Bool {
        editing.canUndo
    }

    var canRedo: Bool {
        editing.canRedo
    }

    func undo() {
        editing.undo()
        tagPanelResetCount += 1
        tickSaveIfClean()
    }

    func redo() {
        editing.redo()
        tagPanelResetCount += 1
        tickSaveIfClean()
    }

    /// The guide's Save step is done once Get Tags has run and nothing is left to save.
    private func tickSaveIfClean() {
        if !hasUnsavedChanges, completedGuideSteps.contains(.getTags) {
            completedGuideSteps.insert(.save)
        }
    }

    var hasUnsavedChanges: Bool {
        editing.hasUnsavedChanges
    }

    /// Writes all pending edits to disk (diff-based, backed up, atomic), then clears
    /// dirty state for the files that saved.
    func save() {
        Task { await saveChanges() }
    }

    /// Awaitable save: writes pending tag AND cover edits (diff-based, backed up,
    /// atomic), then clears dirty state for the files that saved. Returns false when any
    /// file failed. Saves run one at a time: a save started while another runs waits for
    /// it, so no file is written twice.
    @discardableResult
    func saveChanges() async -> Bool {
        // A Saved Edit's cover step lands after its tag edits; wait so both are saved (#99).
        await savedEditRun?.value
        while let running = saveInFlight {
            _ = await running.value
        }
        let task = Task { () -> Bool in
            let ok = await performSave()
            // Cleared here, not by the caller, so a waiting save never sees a finished task.
            saveInFlight = nil
            return ok
        }
        saveInFlight = task
        return await task.value
    }

    /// The save in progress, if any (see `saveChanges`). Readable so tests can wait for it.
    private(set) var saveInFlight: Task<Bool, Never>?

    private func performSave() async -> Bool {
        commitPendingFieldEdit()
        let pending = editing.pendingSaves()
        guard !pending.isEmpty else { return true }
        isLoading = true
        let backup = writeBackupStore
        let id3 = id3SaveOptions
        let outcome = await Task.detached(priority: .userInitiated) { () -> SaveOutcome in
            var ok: Set<URL> = []
            var failures: [SaveFailure] = []
            for item in pending {
                do {
                    try TagStore.write(
                        track: item.track,
                        baseline: item.baseline,
                        coverChange: item.coverChange,
                        backup: backup,
                        id3: id3
                    )
                    ok.insert(item.track.url)
                } catch {
                    // Leave this file dirty (not in `ok`) so a later save retries it.
                    failures.append(
                        SaveFailure(url: item.track.url, reason: Self.describe(error))
                    )
                }
            }
            return SaveOutcome(saved: ok, failures: failures)
        }.value
        editing.markSaved(pending.filter { outcome.saved.contains($0.track.url) })
        tickSaveIfClean()
        isLoading = false
        alert = outcome.failures.isEmpty ? nil : AppAlert(
            title: String(localized: "Couldn't Save"),
            message: Self.failureMessage(
                outcome.failures,
                header: CountText.couldNotSave(outcome.failures.count)
            )
        )
        if outcome.failures.isEmpty, !outcome.saved.isEmpty {
            showFlash(String(localized: "Saved \(CountText.files(outcome.saved.count))."))
        }
        await refreshCoverPreview()
        return outcome.failures.isEmpty
    }

    private struct SaveOutcome {
        let saved: Set<URL>
        let failures: [SaveFailure]
    }

    private struct SaveFailure {
        let url: URL
        let reason: String
    }

    nonisolated static func describe(_ error: Error) -> String {
        switch error {
        case TagWriter.WriteError.openFailed:
            String(localized: "the file could not be opened")
        case TagWriter.WriteError.saveFailed:
            String(
                localized: "the file could not be saved (it may be read-only, out of space, or an unsupported/corrupt format)"
            )
        case let TagWriter.WriteError.fieldsNotSupported(_, keys):
            String(
                localized: "this file type can't store the field \(keys.joined(separator: ", ")), so nothing was saved. Remove or rename that field, then save again."
            )
        case FileSafety.Violation.symbolicLink:
            String(localized: "it is a symbolic link (Liner won't write through links)")
        default:
            error.localizedDescription
        }
    }

    private static func failureMessage(_ failures: [SaveFailure], header: String) -> String {
        let lines = failures.map { "• \($0.url.lastPathComponent): \($0.reason)" }
        return ([header] + lines).joined(separator: "\n")
    }

    /// Phrase for how many files an action targets, making the whole-library fallback
    /// explicit when nothing is selected (#17): "all N files" vs "N selected files".
    func targetScopeLabel(_ count: Int) -> String {
        if !selection.isEmpty {
            return CountText.selectedFiles(count)
        }
        return filterIsActive ? CountText.allShownFiles(count) : CountText.allFiles(count)
    }

    // MARK: Quick actions (IMP / CPY / QA)

    /// Files quick actions, numbering, rename and Get Tags apply to: the selection, or
    /// every file the filter shows if none is selected, since an edit never reaches a
    /// file the filter hides (#99).
    var actionTargets: [LoadedTrack] {
        selection.isEmpty ? visibleTracks : tracks.filter { selection.contains($0.url) }
    }

    /// Applies a batch of field edits as a single undoable action (#14). Multi-valued
    /// fields are preserved (#10); empty strings are dropped so a value transformed down
    /// to "" clears the field (removes the frame) rather than writing a present-but-empty
    /// frame. Dirty until saved.
    func applyFieldEdits(_ edits: [(url: URL, key: String, values: [String])]) {
        // Surface arbitrary keys (e.g. from filename import) in the Tag Panel so the user
        // can see/verify/edit what was written (#16) — but only for edits that actually
        // set a new non-empty value, so clears and no-ops don't add spurious empty rows.
        // Sorted for a stable panel order (addCustomField skips standard columns). [review]
        let keysToShow = edits.filter { edit in
            let values = edit.values.filter { !$0.isEmpty }
            guard !values.isEmpty,
                  let track = tracks.first(where: { $0.url == edit.url }) else { return false }
            return track.tags.all(edit.key) != values
        }.map(\.key)
        for key in Set(keysToShow).sorted() {
            addCustomField(key)
        }
        // Count files whose tags actually change (before applying).
        let changedURLs = Set(edits.compactMap { edit -> URL? in
            guard let track = tracks.first(where: { $0.url == edit.url }) else { return nil }
            return track.tags.all(edit.key) != edit.values.filter { !$0.isEmpty } ? edit.url : nil
        })
        editing.setFields(edits.map {
            FieldChange(key: $0.key, values: $0.values.filter { !$0.isEmpty }, targets: [$0.url])
        })
        if !changedURLs.isEmpty {
            showFlash(String(
                localized: "Applied to \(CountText.files(changedURLs.count)) — review, then Save."
            ))
        }
    }

    // MARK: Action groups (AG-01..05)

    /// Persisted action groups; loaded on launch via `loadActionGroups()`. Settable so
    /// the manager UI can bind and reorder; call `saveActionGroups()` to persist edits.
    var actionGroups: [ActionGroup] = []
    /// Where action groups persist (injectable for tests).
    var actionGroupStore = ActionGroupStore()

    func loadActionGroups() {
        actionGroups = actionGroupStore.load().filter { !isExampleSavedEdit($0.id) }
    }

    /// Runs `group` against the action targets in one pass (AG-03): each file's tag edits
    /// are computed by `ActionGroupRunner` and applied as a single undoable action (dirty →
    /// Save), reusing the same multi-value / custom-key handling as Quick Actions. An
    /// `importCover` action stages the image found next to each file — read off the main
    /// thread and only if it decodes as an image (files that are missing or not an
    /// image are reported, not silently skipped). [review 1/2/3]
    func runActionGroup(_ group: ActionGroup) async {
        var edits: [(url: URL, key: String, values: [String])] = []
        var coverRequests: [CoverRequest] = []
        let prepared = ActionGroupRunner.prepare(group)
        // Said after this run's cover message, if any, so neither hides the other (#96).
        let alertBefore = alert
        defer {
            if prepared.timedOut {
                let stopped = String(
                    localized: "A Find & Replace pattern in “\(Self.displayName(group.name))” took too long and was stopped, so some values weren't changed. Try a simpler pattern."
                )
                if let shown = alert, shown != alertBefore {
                    alert = AppAlert(title: shown.title, message: shown.message + "\n\n" + stopped)
                } else {
                    alert = AppAlert(title: String(localized: "Pattern Stopped"), message: stopped)
                }
            }
        }
        for track in actionTargets {
            let result = prepared.result(on: track.tags, url: track.url)
            edits += result.edits.map { (url: track.url, key: $0.key, values: $0.values) }
            if let filename = result.coverImportFilename {
                // A name that isn't a plain file in the same folder is counted as missed (#39).
                coverRequests.append(CoverRequest(
                    target: track.url,
                    path: CoverImport.location(of: filename, nextTo: track.url)
                ))
            }
        }
        applyFieldEdits(edits)

        guard !coverRequests.isEmpty else { return }
        let loaded = await Task.detached(priority: .userInitiated) {
            coverRequests.compactMap { request -> LoadedCover? in
                guard let path = request.path, let data = CoverImport.read(path),
                      let mime = Self.decodedImageMimeType(data) else { return nil }
                return LoadedCover(target: request.target, data: data, mime: mime)
            }
        }.value
        for cover in loaded {
            editing.setCover(.set(data: cover.data, mimeType: cover.mime), targets: [cover.target])
        }
        if !loaded.isEmpty {
            await refreshCoverPreview()
        }
        let missed = coverRequests.count - loaded.count
        if missed > 0 {
            alert = AppAlert(
                title: String(localized: "Couldn't Import Cover"),
                message: CountText.couldNotImportCover(missed)
            )
        }
    }

    private struct CoverRequest {
        let target: URL
        /// Nil when the action's file name isn't allowed (#39).
        let path: URL?
    }

    private struct LoadedCover {
        let target: URL
        let data: Data
        let mime: String
    }

    /// The built-in example for the current tagging mode; nil until a mode is chosen.
    var exampleSavedEdit: ActionGroup? {
        taggingMode?.exampleSavedEdit
    }

    /// True for either mode's example id, so a stale selection after a mode switch is
    /// still recognised.
    func isExampleSavedEdit(_ id: UUID) -> Bool {
        TaggingMode.allCases.contains { $0.exampleSavedEdit.id == id }
    }

    /// Adds a new group or replaces an existing one with the same id (AG-04). Persists.
    /// Examples are read-only and never stored.
    func upsertActionGroup(_ group: ActionGroup) {
        guard !isExampleSavedEdit(group.id) else { return }
        if let index = actionGroups.firstIndex(where: { $0.id == group.id }) {
            actionGroups[index] = group
        } else {
            actionGroups.append(group)
        }
        saveActionGroups()
    }

    func deleteActionGroup(_ id: UUID) {
        guard !isExampleSavedEdit(id) else { return }
        actionGroups.removeAll { $0.id == id }
        saveActionGroups()
    }

    /// Copies a saved edit. An example becomes a normal saved edit (fresh ids, name
    /// without " (Example)", made unique with " 2", " 3"…) at the top of the list; a user
    /// saved edit becomes "<name> 2", "<name> 3"… right after its source (and earlier copies).
    /// Returns the new id.
    @discardableResult
    func duplicateActionGroup(_ id: UUID) -> UUID? {
        if let mode = TaggingMode.allCases.first(where: { $0.exampleSavedEdit.id == id }) {
            let example = mode.exampleSavedEdit
            let base = mode.exampleBaseName
            let taken = Set(actionGroups.map(\.name))
            var name = base
            var n = 2
            while taken.contains(name) {
                name = "\(base) \(n)"
                n += 1
            }
            let copy = ActionGroup(name: name, actions: example.actions.map(\.action))
            actionGroups.insert(copy, at: 0)
            saveActionGroups()
            return copy.id
        }
        guard let source = actionGroups.first(where: { $0.id == id }) else { return nil }
        let taken = Set(actionGroups.map(\.name))
        var n = 2
        while taken.contains("\(source.name) \(n)") {
            n += 1
        }
        let copy = ActionGroup(name: "\(source.name) \(n)", actions: source.actions)
        if let index = actionGroups.firstIndex(where: { $0.id == id }) {
            // After the source and any numbered copies of it already following it.
            var at = index + 1
            while at < actionGroups.count,
                  Self.isNumberedCopy(actionGroups[at].name, of: source.name)
            {
                at += 1
            }
            actionGroups.insert(copy, at: at)
        } else {
            actionGroups.append(copy)
        }
        saveActionGroups()
        return copy.id
    }

    func moveActionGroups(fromOffsets: IndexSet, toOffset: Int) {
        actionGroups.move(fromOffsets: fromOffsets, toOffset: toOffset)
        saveActionGroups()
    }

    // MARK: Import / export (AG-05, #28)

    /// Writes `group` to `url` as a file others can import.
    func exportActionGroup(_ group: ActionGroup, to url: URL) {
        do {
            try ActionGroupStore.exportData([group]).write(to: url, options: .atomic)
        } catch {
            alert = AppAlert(
                title: String(localized: "Couldn't Export Saved Edit"),
                message: Self.describe(error)
            )
        }
    }

    /// Adds the saved edits in `url` at the end of the list; a taken name gets " 2",
    /// " 3"…. Returns the new ids; on a bad file, shows why and adds nothing.
    @discardableResult
    func importActionGroups(from url: URL) -> [UUID] {
        let fail = { (message: String) -> [UUID] in
            self.alert = AppAlert(
                title: String(localized: "Couldn't Import Saved Edits"), message: message
            )
            return []
        }
        // Shared files come from other people; a real one is a few kilobytes.
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= 1_000_000 else {
            return fail(String(localized: "The file is too large to be saved edits."))
        }
        let groups: [ActionGroup]
        do {
            groups = try ActionGroupStore.importGroups(from: Data(contentsOf: url))
        } catch {
            return fail(
                String(localized: "\(url.lastPathComponent) doesn't contain Liner saved edits.")
            )
        }
        var taken = Set(actionGroups.map(\.name))
        let added = groups.map { group in
            var copy = group
            var n = 2
            while taken.contains(copy.name) {
                copy.name = "\(group.name) \(n)"
                n += 1
            }
            taken.insert(copy.name)
            return copy
        }
        actionGroups += added
        saveActionGroups()
        showFlash(String(localized: "Imported \(CountText.savedEdits(added.count))."))
        return added.map(\.id)
    }

    /// Persists the current groups (AG-04). Cheap; the file is small.
    func saveActionGroups() {
        do {
            try actionGroupStore.save(actionGroups)
        } catch {
            alert = AppAlert(
                title: String(localized: "Couldn't Store Saved Edits"),
                message: String(localized: "Couldn't store saved edits: \(Self.describe(error))")
                // [review 5]
            )
        }
    }

    // MARK: Track numbering (NUM)

    /// Live preview of proposed track numbers (NUM-01), with detected chapter labels.
    func previewTrackNumbers(_ options: TrackNumberOptions) -> [TrackNumberProposal] {
        TrackNumberPlanner.plan(actionTargets, options: options)
    }

    private static func isNumberedCopy(_ name: String, of base: String) -> Bool {
        guard name.hasPrefix(base + " ") else { return false }
        let rest = name.dropFirst(base.count + 1)
        return !rest.isEmpty && rest.allSatisfy(\.isNumber)
    }

    /// Writes the proposed numbers into the Track field, and the Disc field when a disc mode
    /// is on (NUM-02), as a single undoable action (#14; dirty until saved).
    func applyTrackNumbers(_ proposals: [TrackNumberProposal], options: TrackNumberOptions) {
        let changed = trackNumberChanges(proposals, options: options)
        editing.setFields(changed.changes)
        if !changed.urls.isEmpty {
            showFlash(String(
                localized: "Applied to \(CountText.files(changed.urls.count)) — review, then Save."
            ))
        }
    }

    /// How many files Apply would change (Track or Disc).
    func trackNumberChangeCount(_ proposals: [TrackNumberProposal],
                                options: TrackNumberOptions) -> Int
    {
        trackNumberChanges(proposals, options: options).urls.count
    }

    private func trackNumberChanges(
        _ proposals: [TrackNumberProposal],
        options: TrackNumberOptions
    ) -> (changes: [FieldChange], urls: Set<URL>) {
        let changes = proposals.flatMap { proposal in
            var fields = [FieldChange(
                key: TagKey.track,
                values: [TrackNumberPlanner.trackText(proposal, options: options)],
                targets: [proposal.url]
            )]
            if let disc = TrackNumberPlanner.discText(proposal) {
                fields.append(FieldChange(
                    key: TagKey.disc,
                    values: [disc],
                    targets: [proposal.url]
                ))
            }
            return fields
        }
        let changed = Set(changes.compactMap { change -> URL? in
            guard let url = change.targets.first,
                  let track = tracks.first(where: { $0.url == url }) else { return nil }
            return track.tags.all(change.key) != change.values ? url : nil
        })
        return (changes, changed)
    }

    // MARK: Rename from tags (REN)

    /// Live preview of what a pattern would produce (REN-03). Pure, no side effects.
    /// `shortenLongNames` cuts names longer than macOS allows instead of flagging them (#65).
    func previewRename(pattern: String, shortenLongNames: Bool = false) -> [RenameProposal] {
        RenamePlanner.plan(
            actionTargets,
            pattern: RenamePattern(pattern),
            shortenLongNames: shortenLongNames
        )
    }

    /// Patterns under which every target's name fits, offered when `pattern`'s don't (#65).
    func renameSuggestions(pattern: String) -> [String] {
        RenamePlanner.patternsThatFit(actionTargets, instead: RenamePattern(pattern))
    }

    /// Backs up and renames the target files off the main thread, then reloads the
    /// list from the new locations. Originals are always backed up first.
    func applyRename(pattern: String, shortenLongNames: Bool = false) {
        Task { await performRename(pattern: pattern, shortenLongNames: shortenLongNames) }
    }

    /// Awaitable rename: backs up and renames the target files off the main thread,
    /// then reloads from the new locations.
    func performRename(pattern: String, shortenLongNames: Bool = false) async {
        if !canSave {
            lastRenamePattern = pattern
        }
        await performRenames { previewRename(pattern: pattern, shortenLongNames: shortenLongNames) }
    }

    /// Preview of a Quick Action on filenames (QA-01): each target's name without extension
    /// goes through `transform`; extension and folder stay.
    func previewFilenameEdit(_ transform: (String) -> String) -> [RenameProposal] {
        RenamePlanner.plan(actionTargets, renamingStems: transform)
    }

    /// Renames the target files by `transform` (QA-01), with backups, like Rename.
    func performFilenameEdit(_ transform: (String) -> String) async {
        await performRenames { previewFilenameEdit(transform) }
    }

    /// Backs up and carries out the planned renames off the main thread, then reloads from
    /// the new locations. Refused while there are unsaved edits.
    private func performRenames(_ plan: () -> [RenameProposal]) async {
        // Renaming reloads from disk, which would discard unsaved edits.
        guard !canSave else {
            alert = AppAlert(
                title: String(localized: "Save First"),
                message: String(localized: "Save your changes (⌘S) before renaming.")
            )
            return
        }
        let planned = plan()
        // Files the planner refused (e.g. a folder name taken by a file) are reported too.
        let blocked = planned.filter { $0.problem != nil }
        let proposals = planned.filter(\.changes)
        guard !proposals.isEmpty || !blocked.isEmpty else { return }
        isLoading = true
        let backup = writeBackupStore
        let work = Task.detached(priority: .userInitiated) { () -> RenameOutcome in
            // One batch, so swaps and chains run in two phases.
            let result = RenameExecutor.execute(proposals, backup: backup)
            // Surface failures instead of silently skipping the file (#5 review).
            let failures = blocked.map { SaveFailure(url: $0.source, reason: $0.problem ?? "") }
                + result.failures
                .map { SaveFailure(url: $0.source, reason: Self.describe($0.error)) }
            return RenameOutcome(moved: result.moved, failures: failures)
        }
        let outcome = await whileMovingFiles(
            String(localized: "Quitting after the rename finishes."), work
        )

        let moved = outcome.moved
        let newURLs = tracks.map { moved[$0.url.standardizedFileURL] ?? $0.url }
        selection = Set(selection.compactMap { moved[$0.standardizedFileURL] ?? $0 })
        alert = outcome.failures.isEmpty ? nil : AppAlert(
            title: String(localized: "Couldn't Rename"),
            message: Self.failureMessage(
                outcome.failures,
                header: CountText.couldNotRename(outcome.failures.count)
            )
        )
        if !moved.isEmpty {
            completedGuideSteps.insert(.rename)
        }
        await loadFiles(newURLs, keepingEdits: moved)
        if outcome.failures.isEmpty, !moved.isEmpty {
            showFlash(String(localized: "Renamed \(CountText.files(moved.count))."))
        }
    }

    // MARK: Restore from backup (#5)

    /// The one selected file a restore acts on; nil unless exactly one file is selected.
    var restoreTarget: URL? {
        selection.count == 1 ? selection.first : nil
    }

    /// `url`'s backups, newest first.
    func backups(for url: URL) -> [URL] {
        activeBackupStore.backups(for: url)
    }

    /// What restoring `backup` would change in `url`: each tag field whose values differ,
    /// then the cover. Reads both from disk. Nil when the backup can't be read.
    func restoreChanges(restoring backup: URL, to url: URL) async -> [RestoreChange]? {
        await Task.detached(priority: .userInitiated) { () -> [RestoreChange]? in
            guard let current = TagStore.read(url: url),
                  let restored = Self.readBackup(backup, named: url.lastPathComponent)
            else { return nil }
            return Self.changes(
                from: current.tags, TagStore.readCover(url: url)?.data,
                to: restored.tags, restored.cover
            )
        }.value
    }

    /// Reads a backup's tags and cover. TagLib picks the format from the extension, so the
    /// backup is first copied (an APFS clone, so instant) to a temp folder under `name`.
    private nonisolated static func readBackup(_ backup: URL, named name: String)
        -> (tags: TrackTags, cover: Data?)?
    {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("liner-restore-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }
        let copy = dir.appendingPathComponent(name)
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil,
              (try? fm.copyItem(at: backup, to: copy)) != nil,
              let track = TagStore.read(url: copy)
        else { return nil }
        return (track.tags, TagStore.readCover(url: copy)?.data)
    }

    nonisolated static func changes(
        from now: TrackTags, _ nowCover: Data?, to restored: TrackTags, _ restoredCover: Data?
    ) -> [RestoreChange] {
        let keys = Set(now.fields.keys).union(restored.fields.keys).sorted()
        var result = keys.compactMap { key -> RestoreChange? in
            let before = now.fields[key] ?? [], after = restored.fields[key] ?? []
            guard before != after else { return nil }
            return RestoreChange(
                field: ColumnSpec.label(forKey: key) ?? key,
                now: VisibleText.shown(MultiValue.join(before)),
                restored: VisibleText.shown(MultiValue.join(after))
            )
        }
        if nowCover != restoredCover {
            func describe(_ data: Data?) -> String {
                data == nil ? String(localized: "None") : String(localized: "Image")
            }
            result.append(RestoreChange(
                field: String(localized: "Cover"),
                now: describe(nowCover),
                restored: nowCover != nil && restoredCover != nil
                    ? String(localized: "Different image") : describe(restoredCover)
            ))
        }
        return result
    }

    /// Puts a backup's contents back at `url`, backing up the current file first, then
    /// reloads the list. Refused with unsaved edits, because the reload would drop them.
    func restoreBackup(_ backup: URL, to url: URL) async {
        guard !canSave else {
            alert = AppAlert(
                title: String(localized: "Save First"),
                message: String(localized: "Save your changes (⌘S) before restoring a backup.")
            )
            return
        }
        isLoading = true
        let store = activeBackupStore
        let work = Task.detached(priority: .userInitiated) { () -> String? in
            do {
                try store.restore(backup, to: url)
                return nil
            } catch {
                return error.localizedDescription
            }
        }
        let failure = await whileMovingFiles(
            String(localized: "Quitting after the restore finishes."), work
        )
        if let failure {
            alert = AppAlert(title: String(localized: "Couldn't Restore"), message: failure)
        }
        await loadFiles(tracks.map(\.url), keepingEdits: [:])
        if failure == nil {
            showFlash(String(localized: "Restored “\(url.lastPathComponent)”."))
        }
    }

    /// Runs a rename's or restore's file moves as `runningFileMove`, so Quit waits for
    /// them (#94); a move stopped halfway can leave files under temporary names.
    private func whileMovingFiles<Result: Sendable>(
        _ quitNotice: String, _ work: Task<Result, Never>
    ) async -> Result {
        fileMoveQuitNotice = quitNotice
        runningFileMove = Task { _ = await work.value }
        let result = await work.value
        runningFileMove = nil
        return result
    }

    private struct RenameOutcome {
        let moved: [URL: URL]
        let failures: [SaveFailure]
    }

    // MARK: Online sources (SRC-04/05)

    /// Which release fields a match applies (SRC-04); the UI lets the user toggle these.
    struct ReleaseFieldOptions {
        var title = true
        var artist = true
        var album = true
        var albumArtist = true
        var date = true
        var track = true
        var disc = true
        var narrator = true
    }

    /// Writes a matched release's tags (and optionally cover art) into the matched files
    /// as a single undoable action (SRC-04). For music releases unmatched files are
    /// untouched and `includedFiles` has no effect. Audiobook releases take a separate
    /// path: book details and cover go to every file in `plan.orderedFiles` (paired,
    /// unticked and unpaired), and `includedFiles` limits which chapter pairs get
    /// Title/Track. In duration mode an unpaired file also gets its filename track
    /// number, but no Title.
    /// `date` is stored as a year only (matching the common tag convention).
    func applyReleaseMatch(
        _ plan: MatchPlan,
        release: SourceRelease,
        fields: ReleaseFieldOptions,
        cover: Data?,
        includedFiles: Set<URL>? = nil
    ) {
        if release.isAudiobook {
            applyAudiobookMatch(plan, release: release, fields: fields, cover: cover,
                                includedFiles: includedFiles)
            completedGuideSteps.insert(.getTags)
            tickSaveIfClean()
            return
        }
        var edits: [(url: URL, key: String, values: [String])] = []
        let year = release.date.flatMap { String($0.prefix(4)) }
        for pair in plan.pairs {
            // A blank source value (e.g. a partial/compilation release with no
            // artist) must never emit an edit — `applyFieldEdits` treats an
            // empty `values` array as a clear, which would erase the file's
            // existing tag. Leave the field untouched instead (matches DATE).
            if fields.title, !pair.track.title.isEmpty {
                edits.append((url: pair.fileURL, key: TagKey.title, values: [pair.track.title]))
            }
            if fields.track {
                edits.append((
                    url: pair.fileURL, key: TagKey.track,
                    values: [String(pair.track.position)]
                ))
            }
            if fields.disc {
                edits.append((
                    url: pair.fileURL, key: TagKey.disc,
                    values: [String(pair.track.discNumber)]
                ))
            }
            edits += bookEdits(release: release, fields: fields, year: year, url: pair.fileURL,
                               trackArtist: pair.track.artist)
        }
        applyFieldEdits(edits)
        stageCover(cover, on: Set(plan.pairs.map(\.fileURL)))
        completedGuideSteps.insert(.getTags)
        tickSaveIfClean()
    }

    /// Audiobook variant of `applyReleaseMatch`: book-level fields and cover on every file,
    /// chapter Title/Track only on included pairs (or sequential Track in book-level-only
    /// mode). Same blank-value guard and cover decode gate as the music path; Disc is
    /// never written.
    private func applyAudiobookMatch(
        _ plan: MatchPlan,
        release: SourceRelease,
        fields: ReleaseFieldOptions,
        cover: Data?,
        includedFiles: Set<URL>?
    ) {
        var edits: [(url: URL, key: String, values: [String])] = []
        // Book details and cover go to every file the matcher considered: paired,
        // unticked and unpaired alike (design decision 2026-12-05).
        let bookFiles = plan.orderedFiles
        let pairedFiles = Set(plan.pairs.map(\.fileURL))
        for url in bookFiles {
            edits += audiobookEdits(release: release, fields: fields, url: url)
        }
        // Filename numbers are used for Track only when every file has one and they
        // are all distinct; otherwise the chapter / list position is used.
        // Files matched by length have names that give no order, so any numbers mean nothing.
        let filenameNumbers = plan.mode == .byLength ? nil
            : FilenameHints.uniqueTrailingNumbers(plan.orderedFiles)
        if case .bookLevelOnly = plan.mode {
            // Positions in an order nothing gives would be made-up numbers that later look
            // like a real order (#66).
            if fields.track, fileOrderIsKnown(plan.orderedFiles) {
                for (index, url) in plan.orderedFiles.enumerated() {
                    let number = filenameNumbers?[url] ?? (index + 1)
                    edits.append((url: url, key: TagKey.track, values: [String(number)]))
                }
            }
        } else {
            for pair in plan.pairs where includedFiles?.contains(pair.fileURL) ?? true {
                if fields.title, !pair.track.title.isEmpty {
                    edits.append((url: pair.fileURL, key: TagKey.title, values: [pair.track.title]))
                }
                if fields.track {
                    let number = filenameNumbers?[pair.fileURL] ?? pair.track.position
                    edits.append((url: pair.fileURL, key: TagKey.track, values: [String(number)]))
                }
            }
            // Duration mode: an unpaired file has no chapter, so no Title; it still
            // takes its filename track number when the filenames give one.
            if plan.mode == .byDuration, fields.track, let filenameNumbers {
                for url in bookFiles where !pairedFiles.contains(url) {
                    if let number = filenameNumbers[url] {
                        edits.append((url: url, key: TagKey.track, values: [String(number)]))
                    }
                }
            }
        }
        applyFieldEdits(edits)
        stageCover(cover, on: Set(bookFiles))
    }

    /// An audiobook's book-level fields for one file: `bookEdits` plus the narrator as
    /// Composer. Shared by Get Tags and Split by chapters.
    func audiobookEdits(
        release: SourceRelease,
        fields: ReleaseFieldOptions,
        url: URL
    ) -> [(url: URL, key: String, values: [String])] {
        let year = release.date.flatMap { String($0.prefix(4)) }
        var edits = bookEdits(release: release, fields: fields, year: year, url: url)
        let narrator = release.narrators.joined(separator: ", ")
        if fields.narrator, !narrator.isEmpty {
            edits.append((url: url, key: TagKey.composer, values: [narrator]))
        }
        return edits
    }

    /// Artist, Album, Album Artist and Date from the release, for one file. Artist is
    /// the track's own artist when it has one (a compilation's songs, "feat." credits),
    /// else the release artist, which also goes in Album Artist (#91). A blank source
    /// value emits no edit (an empty `values` array would clear the tag).
    private func bookEdits(
        release: SourceRelease,
        fields: ReleaseFieldOptions,
        year: String?,
        url: URL,
        trackArtist: String? = nil
    ) -> [(url: URL, key: String, values: [String])] {
        var edits: [(url: URL, key: String, values: [String])] = []
        let ownArtist = trackArtist?.trimmingCharacters(in: .whitespaces) ?? ""
        let artist = ownArtist.isEmpty ? release.artist : ownArtist
        if fields.artist, !artist.isEmpty {
            edits.append((url: url, key: TagKey.artist, values: [artist]))
        }
        if fields.album, !release.title.isEmpty {
            edits.append((url: url, key: TagKey.album, values: [release.title]))
        }
        if fields.albumArtist, !release.artist.isEmpty {
            edits.append((url: url, key: TagKey.albumArtist, values: [release.artist]))
        }
        if fields.date, let year, !year.isEmpty {
            edits.append((url: url, key: TagKey.date, values: [year]))
        }
        return edits
    }

    /// Stages a source's cover on `targets` after a real decode. A source can only sniff
    /// a cover's magic bytes (`TagSources` is Foundation-only — Ruling 13), so a crafted
    /// file with a valid signature but a garbage body would otherwise reach the tag
    /// write; an undecodable cover is treated as absent rather than embedded.
    private func stageCover(_ cover: Data?, on targets: Set<URL>) {
        if let cover, let mime = Self.decodedImageMimeType(cover) {
            editing.setCover(.set(data: cover, mimeType: mime), targets: targets)
        }
        Task { await refreshCoverPreview() }
    }

    // MARK: Sorting (LIB-03)

    func sort(byColumnID id: String, ascending: Bool) {
        sortColumnID = id
        sortAscending = ascending
        applySort()
    }

    private func applySort() {
        guard let id = sortColumnID,
              let spec = columns.first(where: { $0.id == id }) else { return }
        editing.sort { lhs, rhs in
            let result = spec.value(for: lhs).localizedStandardCompare(spec.value(for: rhs))
            return sortAscending ? result == .orderedAscending : result == .orderedDescending
        }
    }

    // MARK: Columns (CST-01/03)

    func hasColumn(_ id: String) -> Bool {
        columns.contains { $0.id == id }
    }

    /// Fields offered in the Columns menu (CST-01): the standard ones, then the Tag
    /// Panel's custom fields, then any other field that is a column now (a custom field
    /// removed from the Tag Panel), so every column can still be hidden.
    var columnFieldKeys: [String] {
        var keys = ColumnSpec.candidates.map(\.key)
        let tagColumns = columns.filter { $0.kind == .tag }.map(\.id)
        for key in customFieldKeys + tagColumns where !keys.contains(key) {
            keys.append(key)
        }
        return keys
    }

    func toggleColumn(key: String, title: String) {
        if let index = columns.firstIndex(where: { $0.id == key }) {
            guard columns.count > 1 else { return } // keep at least one column
            columns.remove(at: index)
        } else {
            columns.append(.tag(key, title))
        }
        persistColumns()
    }

    /// Applies a new column order coming from a native header drag.
    func reorderColumns(to orderedIDs: [String]) {
        let byID = Dictionary(uniqueKeysWithValues: columns.map { ($0.id, $0) })
        let reordered = orderedIDs.compactMap { byID[$0] }
        guard reordered.count == columns.count, reordered != columns else { return }
        columns = reordered
        persistColumns()
    }

    /// Keeps column widths after the user drags a column edge (CST-03, #91).
    func setColumnWidths(_ widths: [String: Double]) {
        var resized = columns
        for index in resized.indices {
            if let width = widths[resized[index].id] {
                resized[index].width = width
            }
        }
        guard resized != columns else { return }
        columns = resized
        persistColumns()
    }

    private func persistColumns() {
        guard let data = try? JSONEncoder().encode(columns) else { return }
        sourceDefaults.set(data, forKey: Self.columnsDefaultsKey)
    }

    private func loadColumns() -> [ColumnSpec]? {
        guard let data = sourceDefaults.data(forKey: Self.columnsDefaultsKey),
              let columns = try? JSONDecoder().decode([ColumnSpec].self, from: data),
              !columns.isEmpty else { return nil }
        return columns
    }

    // MARK: Online source credentials (SRC-06)

    /// Secrets are read (`token(for:)`) only inside a source's token closure, when a request
    /// runs: on the Keychain a read can show a password prompt, and Liner's ad-hoc signature
    /// makes macOS forget "Always Allow" on every rebuild (#48). UI and availability use
    /// `hasToken(for:)`, which reads attributes only. The Keychain is read through
    /// `CachingCredentialStore`, so each secret is read once per launch and every later
    /// request reuses it (#103).
    var credentialStore: CredentialStore =
        CachingCredentialStore(wrapping: KeychainCredentialStore())
    {
        didSet { refreshCredentialStatus() }
    }

    private static let discogsAccount = "discogs"

    /// Whether a Discogs token is stored. Cached for the Settings view. Refreshed from
    /// `credentialStore` by `refreshCredentialStatus()`: at app start (via
    /// `loadCustomDefinitions()`), when the store is replaced, and when the Settings window
    /// appears or becomes key. Set/clear update it directly.
    private(set) var discogsTokenIsSet = false

    /// Re-checks which secrets are stored, without reading any of them.
    func refreshCredentialStatus() {
        discogsTokenIsSet = credentialStore.hasToken(for: Self.discogsAccount)
    }

    func setDiscogsToken(_ token: String) throws {
        try credentialStore.setToken(
            token,
            for: Self.discogsAccount
        )
        discogsTokenIsSet = true
    }

    func clearDiscogsToken() throws {
        try credentialStore.deleteToken(for: Self.discogsAccount)
        discogsTokenIsSet = false
    }

    /// The sources offered in the Tag Sources sheet. MusicBrainz and Audible always; Discogs only
    /// when a token is stored (checked with `hasToken`, so no secret is read; the token itself
    /// is read when a request runs, from the Keychain only the first time, and a token set
    /// in Settings takes effect at once);
    /// custom sources (SRC-03) after those two.
    var availableSources: [any TagSource] {
        var sources: [any TagSource] = [MusicBrainzSource(client: URLSessionHTTPClient())]
        sources.append(AudibleSource(client: URLSessionHTTPClient()))
        if credentialStore.hasToken(for: Self.discogsAccount) {
            let store = credentialStore
            let account = Self.discogsAccount
            sources.append(DiscogsSource(client: URLSessionHTTPClient(),
                                         token: { store.token(for: account) }))
        }
        sources += availableCustomSources
        return sources
    }

    /// Where settings and layout are remembered: the last Get Tags source, onboarding,
    /// backups, columns and custom fields (injectable for tests).
    var sourceDefaults: UserDefaults = .standard {
        didSet { loadOnboardingPreferences() }
    }

    private static let lastSourceDefaultsKey = "tagSources.lastSourceID"

    /// The source last picked in the Get Tags sheet, kept across launches.
    var lastSourceID: String? {
        get { sourceDefaults.string(forKey: Self.lastSourceDefaultsKey) }
        set { sourceDefaults.set(newValue, forKey: Self.lastSourceDefaultsKey) }
    }

    /// The source the Get Tags sheet opens on: the last one picked if it's still offered
    /// in `sources`, else the first (MusicBrainz).
    func initialSourceID(in sources: [any TagSource]) -> String {
        if let saved = lastSourceID, sources.contains(where: { $0.id == saved }) {
            return saved
        }
        if let preferred = taggingMode?.defaultSourceID,
           sources.contains(where: { $0.id == preferred })
        {
            return preferred
        }
        return sources.first?.id ?? "musicbrainz"
    }

    // MARK: First-launch wizard and step guide

    private static let taggingModeKey = "onboarding.taggingMode"
    private static let lastRenamePatternKey = "rename.lastPattern"
    private static let savedRenamePatternsKey = "rename.savedPatterns"
    private static let showGuideKey = "onboarding.showGuide"
    private static let includeSubfoldersKey = "library.includeSubfolders"

    /// What the user tags; nil until the wizard is answered. Persisted in `sourceDefaults`.
    var taggingMode: TaggingMode? {
        didSet {
            if taggingMode != oldValue {
                persistTaggingMode()
            }
        }
    }

    /// Whether the step guide appears after opening a folder. Persisted in `sourceDefaults`.
    /// Opening or dropping a folder also takes the files in its subfolders (LIB-01, #6).
    /// Set from the Open panel's checkbox and Settings; persisted.
    var includesSubfolders = true {
        didSet {
            if includesSubfolders != oldValue {
                sourceDefaults.set(includesSubfolders, forKey: Self.includeSubfoldersKey)
            }
        }
    }

    var showsGuide = true {
        didSet {
            if showsGuide != oldValue {
                sourceDefaults.set(showsGuide, forKey: Self.showGuideKey)
            }
        }
    }

    /// Backups kept per file; older ones are deleted after each new backup. 0 keeps all
    /// (#5). Persisted in `sourceDefaults`.
    var backupsToKeep = LibraryModel.defaultBackupsToKeep {
        didSet {
            if backupsToKeep != oldValue {
                sourceDefaults.set(backupsToKeep, forKey: Self.backupsToKeepKey)
            }
        }
    }

    /// How saves write ID3 tags: the ID3v2 version and whether to drop ID3v1 (TAG-06,
    /// #103). Persisted in `sourceDefaults`.
    var id3SaveOptions = ID3SaveOptions() {
        didSet {
            if id3SaveOptions != oldValue {
                sourceDefaults.set(id3SaveOptions.version.rawValue, forKey: Self.id3VersionKey)
                sourceDefaults.set(id3SaveOptions.removeID3v1, forKey: Self.removeID3v1Setting)
            }
        }
    }

    /// Whether save and rename back up files first (#85). Persisted in `sourceDefaults`.
    var backupsEnabled = true {
        didSet {
            if backupsEnabled != oldValue {
                sourceDefaults.set(backupsEnabled, forKey: Self.backupsEnabledKey)
            }
        }
    }

    /// A folder the user chose for backups, or nil for the default (#85). Persisted in
    /// `sourceDefaults` as a path, and applied by replacing `backupStore`, so a test's own
    /// `backupStore` set afterwards still wins over the user's setting.
    var backupFolder: URL? {
        didSet {
            if backupFolder != oldValue {
                sourceDefaults.set(backupFolder?.path, forKey: Self.backupFolderKey)
                backupStore = BackupStore(root: backupFolder ?? BackupStore.defaultRoot())
            }
        }
    }

    private static let backupsEnabledKey = "backups.enabled"
    private static let backupFolderKey = "backups.folder"
    private static let id3VersionKey = "id3.version"
    private static let removeID3v1Setting = "id3.removeID3v1"

    static let defaultBackupsToKeep = 5
    static let backupsToKeepChoices = [1, 3, 5, 10, 25, 0]
    private static let backupsToKeepKey = "backups.keepPerFile"

    var needsOnboarding: Bool {
        taggingMode == nil
    }

    /// Rename sheet's starting pattern: the last one used to rename (REN-05, #10), else the
    /// current mode's.
    var renameStartPattern: String {
        lastRenamePattern ?? taggingMode?.renamePattern ?? "%artist% - %title%"
    }

    /// The pattern of the last rename, kept across launches (REN-05).
    private(set) var lastRenamePattern: String? {
        didSet {
            if lastRenamePattern != oldValue {
                sourceDefaults.set(lastRenamePattern, forKey: Self.lastRenamePatternKey)
            }
        }
    }

    /// Rename patterns the user saved under a name, in the order saved (REN-05). Persisted.
    private(set) var savedRenamePatterns: [SavedRenamePattern] = [] {
        didSet {
            if savedRenamePatterns != oldValue,
               let data = try? JSONEncoder().encode(savedRenamePatterns)
            {
                sourceDefaults.set(data, forKey: Self.savedRenamePatternsKey)
            }
        }
    }

    /// Saves `pattern` under `name`. A saved pattern with the same name (ignoring case) is
    /// replaced in place. Blank names or patterns are ignored.
    func saveRenamePattern(name: String, pattern: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !pattern.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let saved = SavedRenamePattern(name: name, pattern: pattern)
        if let index = savedRenamePatterns.firstIndex(where: {
            $0.name.caseInsensitiveCompare(name) == .orderedSame
        }) {
            savedRenamePatterns[index] = saved
        } else {
            savedRenamePatterns.append(saved)
        }
    }

    /// True when a saved pattern already has `name` (ignoring case).
    func hasSavedRenamePattern(named name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return savedRenamePatterns.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Renames the saved pattern at `index`. Refused (false) for a blank name or one another
    /// saved pattern already has.
    @discardableResult
    func renameSavedRenamePattern(at index: Int, to newName: String) -> Bool {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard savedRenamePatterns.indices.contains(index), !name.isEmpty,
              !savedRenamePatterns.enumerated().contains(where: {
                  $0.offset != index && $0.element.name.caseInsensitiveCompare(name) == .orderedSame
              })
        else { return false }
        savedRenamePatterns[index].name = name
        return true
    }

    func deleteSavedRenamePattern(at index: Int) {
        guard savedRenamePatterns.indices.contains(index) else { return }
        savedRenamePatterns.remove(at: index)
    }

    /// Guide steps done for the current folder.
    var completedGuideSteps: Set<GuideStep> = []

    /// The user closed the guide with its close button; it returns when the next folder opens.
    var guideHiddenForFolder = false

    var isGuideVisible: Bool {
        showsGuide && taggingMode != nil && !tracks.isEmpty && !guideHiddenForFolder
    }

    private func persistTaggingMode() {
        if let taggingMode {
            sourceDefaults.set(taggingMode.rawValue, forKey: Self.taggingModeKey)
        } else {
            sourceDefaults.removeObject(forKey: Self.taggingModeKey)
        }
    }

    private func loadOnboardingPreferences() {
        taggingMode = sourceDefaults.string(forKey: Self.taggingModeKey)
            .flatMap(TaggingMode.init(rawValue:))
        showsGuide = sourceDefaults.object(forKey: Self.showGuideKey) as? Bool ?? true
        includesSubfolders = sourceDefaults.object(forKey: Self.includeSubfoldersKey) as? Bool
            ?? true
        backupsToKeep = sourceDefaults.object(forKey: Self.backupsToKeepKey) as? Int
            ?? Self.defaultBackupsToKeep
        backupsEnabled = sourceDefaults.object(forKey: Self.backupsEnabledKey) as? Bool ?? true
        backupFolder = sourceDefaults.string(forKey: Self.backupFolderKey)
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
        backupStore = BackupStore(root: backupFolder ?? BackupStore.defaultRoot())
        columns = loadColumns() ?? ColumnSpec.defaults
        id3SaveOptions = ID3SaveOptions(
            version: ID3SaveOptions
                .Version(rawValue: sourceDefaults.integer(forKey: Self.id3VersionKey))
                ?? .keep,
            removeID3v1: sourceDefaults.bool(forKey: Self.removeID3v1Setting)
        )
        customFieldKeys = sourceDefaults.stringArray(forKey: Self.customFieldsKey) ?? []
        hiddenTagPanelFields = sourceDefaults.stringArray(forKey: Self.hiddenFieldsKey) ?? []
        tagPanelFieldOrder = sourceDefaults.stringArray(forKey: Self.fieldOrderKey) ?? []
        lastRenamePattern = sourceDefaults.string(forKey: Self.lastRenamePatternKey)
        savedRenamePatterns = sourceDefaults.data(forKey: Self.savedRenamePatternsKey)
            .flatMap { try? JSONDecoder().decode([SavedRenamePattern].self, from: $0) } ?? []
    }

    // MARK: Custom tag sources (SRC-03)

    /// Where custom source definitions persist (injectable for tests).
    var definitionStore = SourceDefinitionStore()

    /// User-authored custom source definitions, loaded via `loadCustomDefinitions()`.
    private(set) var customDefinitions: [SourceDefinition] = []

    func loadCustomDefinitions() {
        customDefinitions = definitionStore.load()
        // Which sources are offered also depends on stored secrets, so re-check those here
        // too. This runs at app start (LinerApp's launch task) and when Settings appears.
        refreshCredentialStatus()
    }

    /// Adds a new definition or updates an existing one with the same id (rejects a
    /// starter id) and reloads the in-memory list. An invalid definition still saves — so
    /// work in progress isn't lost — but stays out of `availableSources` until it's fixed.
    func saveDefinition(_ definition: SourceDefinition) throws {
        try definitionStore.save(definition)
        loadCustomDefinitions()
    }

    /// Deletes a custom definition (rejects a starter id) and reloads the in-memory list.
    func deleteDefinition(id: String) throws {
        try definitionStore.delete(id: id)
        loadCustomDefinitions()
    }

    /// Validation errors for `definition`, checked against the ids of the other loaded
    /// definitions — for the editor to surface inline (SRC-03).
    func validationErrors(for definition: SourceDefinition) -> [SourceDefinitionError] {
        let otherIDs = Set(customDefinitions.map(\.id)).subtracting([definition.id])
        return SourceDefinitionValidator.validate(definition, existingIDs: otherIDs)
    }

    /// The Keychain-stored secret for a custom source, if any. Reads the secret: call only
    /// when a request is about to run (the tester's Test button), never to render UI.
    func customToken(for id: String) -> String? {
        credentialStore.token(for: Self.customSecretAccount(id))
    }

    /// Whether a custom source has a stored secret, without reading it.
    func hasCustomToken(for id: String) -> Bool {
        credentialStore.hasToken(for: Self.customSecretAccount(id))
    }

    /// Stores a custom source's secret in the Keychain (mirrors `setDiscogsToken`).
    func setCustomToken(_ token: String, for id: String) throws {
        try credentialStore.setToken(token, for: Self.customSecretAccount(id))
    }

    /// Removes a custom source's secret from the Keychain (mirrors `clearDiscogsToken`).
    func clearCustomToken(for id: String) throws {
        try credentialStore.deleteToken(for: Self.customSecretAccount(id))
    }

    /// Custom sources built from the loaded definitions: one that fails
    /// `SourceDefinitionValidator`, or whose `auth.required` secret isn't in the Keychain
    /// (account `custom.<id>`), is withheld — running it would either be unsafe or fail
    /// outright with no request ever sent.
    private var availableCustomSources: [any TagSource] {
        customDefinitions.compactMap { definition -> (any TagSource)? in
            guard SourceDefinitionValidator.validate(definition, existingIDs: []).isEmpty
            else { return nil }
            let account = Self.customSecretAccount(definition.id)
            if definition.auth?.required == true, !credentialStore.hasToken(for: account) {
                return nil
            }
            let store = credentialStore
            return CustomTagSource(
                definition: definition,
                client: URLSessionHTTPClient(),
                secret: { store.token(for: account) }
            )
        }
    }

    private static func customSecretAccount(_ id: String) -> String {
        "custom.\(id)"
    }
}

/// What waits on the unsaved-changes prompt (#50).
enum UnsavedChangesAction: Equatable {
    case quit
    case closeWindow
    case openFolder(URL)
    case drop([URL])
}

/// The answer to the unsaved-changes prompt.
enum UnsavedChoice {
    case save, discard, cancel
}

/// What `applicationShouldTerminate` should do (see `LibraryModel.terminationDecision`).
enum TerminationDecision {
    /// Nothing unsaved: quit.
    case now
    /// The prompt is showing; quit or not once it is answered.
    case later
    /// A prompt for an earlier Quit is already showing.
    case cancel
}

/// A failure shown to the user as an alert.
/// One field a restore would change, for the restore preview (#5).
struct RestoreChange: Equatable, Sendable, Identifiable {
    let field: String
    let now: String
    let restored: String
    var id: String {
        field
    }
}

struct AppAlert: Equatable, Sendable {
    let title: String
    let message: String
}

/// A Tag Panel edit typed but not yet committed (see `LibraryModel.pendingFieldEdit`).
struct PendingFieldEdit: Equatable, Sendable {
    let key: String
    let value: String
    let targets: Set<URL>
}

/// A rename pattern saved under a name (REN-05).
struct SavedRenamePattern: Codable, Equatable {
    var name: String
    var pattern: String
}

import AppKit
import MetaCore
import SwiftUI

@main
struct LinerApp: App {
    @State private var model: LibraryModel
    @State private var panelController: ToolPanelController
    @NSApplicationDelegateAdaptor(LinerAppDelegate.self) private var appDelegate

    init() {
        // Liner is single-window; this also removes AppKit's tab menu items (Show Tab Bar).
        NSWindow.allowsAutomaticWindowTabbing = false
        ToolTipDelay.register()
        let model = LibraryModel()
        let controller = ToolPanelController(model: model)
        // Weak: the controller holds the model, so a strong capture would be a cycle.
        model.panelPresenter = { [weak controller] in controller?.show($0) }
        // The unsaved-changes guard (#50): how the prompt is shown, and how a Quit or
        // window close finishes once it is answered.
        model.unsavedPromptPresenter = { [weak model] in
            if let model {
                UnsavedChangesPrompt.show(for: model)
            }
        }
        model.unsavedActionFinished = { action, proceed in
            switch action {
            case .quit:
                NSApp.reply(toApplicationShouldTerminate: proceed)
            case .closeWindow:
                if proceed, let window = LibraryWindowMarker.window {
                    LibraryWindowCloseGuard.closeWithoutAsking(window)
                }
            case .openFolder, .drop:
                break
            }
        }
        LinerAppDelegate.model = model
        _model = State(initialValue: model)
        _panelController = State(initialValue: controller)
    }

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
                .onReceive(NotificationCenter.default
                    .publisher(for: NSWindow.willCloseNotification))
                { note in
                    // Closing the library window closes every tool panel.
                    if let window = note.object as? NSWindow,
                       window === LibraryWindowMarker.window
                    {
                        panelController.closeAll()
                    }
                }
        }
        .windowToolbarStyle(.unified)
        .commands {
            // The system's About item lacks the licence and source credits (GPL-3.0).
            CommandGroup(replacing: .appInfo) {
                Button("About Liner") { AboutPanel.show() }
            }
            CommandGroup(replacing: .newItem) {
                Button("Open Folder…") { presentOpenFolder(model) }
                    .keyboardShortcut("o", modifiers: .command)
                    .disabled(model.isBusy || !model.libraryWindowIsKey)
            }
            CommandGroup(replacing: .saveItem) {
                // Replacing .saveItem also removes the system's Close item, so add it
                // back. performClose goes through windowShouldClose, so the library
                // window still asks about unsaved edits (#50).
                Button("Close") { NSApp.keyWindow?.performClose(nil) }
                    .keyboardShortcut("w", modifiers: .command)
                Button("Save") { model.save() }
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(!model.canSave || model.isLoading)
            }
            CommandGroup(after: .saveItem) {
                Button("Rename Files…") { model.present(.rename) }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(!model.canRunLibraryCommands)
                Button("Restore from Backup…") { model.present(.restoreBackup) }
                    .disabled(!model.canRunLibraryCommands || model.restoreTarget == nil)
            }
            CommandMenu("Tags") {
                Button("Get Tags…") { model.present(.tagSource) }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                    .disabled(!model.canRunLibraryCommands)
                Button("Number Tracks…") { model.openPanel(.numbering) }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(!model.canRunLibraryCommands)
                Button("Quick Actions…") { model.openPanel(.quickActions) }
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                    .disabled(!model.canRunLibraryCommands)
                Menu("Saved Edits") {
                    SavedEditsMenuItems(model: model, includesManage: false)
                }
                .disabled(model.isBusy || !model.libraryWindowIsKey)
                Button("Manage Saved Edits…") { model.openPanel(.savedEdits) }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(model.isBusy || !model.libraryWindowIsKey)
            }
            CommandGroup(after: .toolbar) {
                Button("Reload") { model.requestReload() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(!model.canRunLibraryCommands)
                Button(model.showsTagPanel ? "Hide Tag Panel" : "Show Tag Panel") {
                    model.showsTagPanel.toggle()
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
                Menu("Columns") { ColumnsMenuItems(model: model) }
            }
            CommandGroup(after: .pasteboard) {
                Divider()
                // No ⌘A: the system Select All already selects every file when the list
                // has focus, and selects text when a field does.
                Button("Select All Files") { model.selectAllFiles() }
                    .disabled(!model.canRunLibraryCommands)
                // ⇧⌘A is Quick Actions.
                Button("Deselect All") { model.selection = [] }
                    .keyboardShortcut("a", modifiers: [.command, .option])
                    .disabled(!model.canEditSelection)
                Button("Filter Files…") { model.focusFilter() }
                    .keyboardShortcut("f", modifiers: .command)
                    .disabled(!model.canRunLibraryCommands)
                Divider()
                Button("Copy Tags") { model.copyTags() }
                    .disabled(!model.canEditSelection)
                Button("Paste Tags") { model.pasteTags() }
                    .disabled(!model.canEditSelection || model.copiedTags == nil)
                Button("Clear Field") { model.clearFocusedField() }
                    .disabled(!model.canEditSelection || model.focusedTagKey == nil)
                Divider()
                Button("Paste Cover") {
                    if !model.pasteCover() {
                        NSSound.beep()
                    }
                }
                .disabled(!model.canEditSelection)
                Button("Remove Cover…") { model.confirmingRemoveCover = true }
                    .disabled(!model.canEditSelection)
                Button("Remove Tags…") { model.confirmingRemoveTags = true }
                    .disabled(!model.canEditSelection)
            }
            HelpCommands()
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") {
                    switch undoRoute {
                    case .fieldEditor: NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
                    case .model: model.undo()
                    case .none: break
                    }
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!model.undoMenuEnabled)
                Button("Redo") {
                    switch undoRoute {
                    case .fieldEditor: NSApp.sendAction(Selector(("redo:")), to: nil, from: nil)
                    case .model: model.redo()
                    case .none: break
                    }
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!model.redoMenuEnabled)
            }
        }

        Settings {
            SettingsView(model: model)
                .closesOnEscape()
        }

        // An ordinary window, not a sheet on the small Settings window (which ran off the
        // bottom of the screen). Not part of the library window: Undo never changes tags here.
        Window("Custom Sources", id: "customSources") {
            CustomSourceList(model: model)
                .closesOnEscape()
        }
        .defaultPosition(.center)
        .defaultSize(width: 920, height: 600)
        .restorationBehavior(.disabled)

        Window("Liner Help", id: "help") {
            HelpView()
                .frame(minWidth: 420, minHeight: 320)
                .closesOnEscape()
        }
        .defaultSize(width: 560, height: 640)
        .restorationBehavior(.disabled)
    }

    /// True while a text field is being edited.
    private static var fieldEditorIsActive: Bool {
        (NSApp.keyWindow?.firstResponder as? NSTextView)?.isFieldEditor == true
    }

    /// The kind of window that is key, for Undo/Redo routing. The library window is the one
    /// `LibraryWindowMarker` tagged; tool panels are `ToolPanelWindow`s; sheets, Settings and
    /// Custom Sources are other windows.
    private static var keyWindowKind: UndoRouting.KeyWindow {
        guard let key = NSApp.keyWindow else { return .none }
        if key === LibraryWindowMarker.window {
            return .library
        }
        return key is ToolPanelWindow ? .toolPanel : .other
    }

    /// Where Undo/Redo go right now (see `UndoRouting`).
    private var undoRoute: UndoRouting.Route {
        UndoRouting.route(
            keyWindow: Self.keyWindowKind,
            fieldEditorActive: Self.fieldEditorIsActive,
            pendingFieldEdit: model.pendingFieldEdit != nil,
            toolActionsBlocked: model.isBusy
        )
    }
}

/// Prompts for a folder and loads its audio files (LIB-01).
@MainActor
func presentOpenFolder(_ model: LibraryModel) {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = false
    panel.prompt = String(localized: "Open")
    panel.message = String(localized: "Choose a folder of audio files")
    // LIB-01 (#6): the folder alone, or with its subfolders. Remembered, and also in
    // Settings, because drops follow the same choice.
    let subfolders = NSButton(
        checkboxWithTitle: String(localized: "Include subfolders"), target: nil, action: nil
    )
    subfolders.state = model.includesSubfolders ? .on : .off
    let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 36))
    subfolders.frame.origin = NSPoint(x: 16, y: 9)
    subfolders.sizeToFit()
    accessory.addSubview(subfolders)
    panel.accessoryView = accessory
    panel.isAccessoryViewDisclosed = true
    if panel.runModal() == .OK, let url = panel.url {
        model.includesSubfolders = subfolders.state == .on
        Task { await model.requestOpenFolder(url) }
    }
}

/// Records the window hosting `ContentView` so Undo/Redo can tell it from sheets and Settings,
/// and so tool panels can open over it. The reference is weak and the window's own
/// identifier is left alone, so macOS window restoration is unaffected.
struct LibraryWindowMarker: NSViewRepresentable {
    @MainActor weak static var window: NSWindow?

    let model: LibraryModel

    private final class MarkerView: NSView {
        var model: LibraryModel?

        /// Wraps SwiftUI's window delegate to ask before closing (#50).
        private var closeGuard: LibraryWindowCloseGuard?
        /// Re-checks the close guard after each window update (every event the window
        /// handles), so a delegate SwiftUI swaps in is wrapped again before ⌘W can reach it.
        private var updateObserver: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let updateObserver {
                NotificationCenter.default.removeObserver(updateObserver)
                self.updateObserver = nil
            }
            if let window {
                LibraryWindowMarker.window = window
                installCloseGuard()
                updateObserver = NotificationCenter.default.addObserver(
                    forName: NSWindow.didUpdateNotification, object: window, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.installCloseGuard() }
                }
                // Sync once in case the first didBecomeKey fired before this view had a window.
                model?.libraryWindowIsKey = NSApp.keyWindow === window
                applyToolbarMode()
                // SwiftUI may build the toolbar after this view attaches; try once more.
                DispatchQueue.main.async { [weak self] in self?.applyToolbarMode() }
            }
        }

        /// Installs the close guard, or installs it again if SwiftUI has since replaced
        /// the window's delegate. Never wraps the guard itself.
        func installCloseGuard() {
            guard let window, let model, !(window.delegate is LibraryWindowCloseGuard) else {
                return
            }
            let wrapper = LibraryWindowCloseGuard(wrapping: window.delegate, model: model)
            closeGuard = wrapper
            window.delegate = wrapper
        }

        func applyToolbarMode() {
            if let toolbar = window?.toolbar, toolbar.displayMode != .iconAndLabel {
                toolbar.displayMode = .iconAndLabel
            }
        }
    }

    func makeNSView(context _: Context) -> NSView {
        let view = MarkerView()
        view.model = model
        return view
    }

    func updateNSView(_ view: NSView, context _: Context) {
        (view as? MarkerView)?.applyToolbarMode()
        (view as? MarkerView)?.installCloseGuard()
    }
}

/// The Saved Edits entries shared by the toolbar menu and the Tags menu: the example first,
/// then the user's saved edits (empty ones disabled), optionally followed by "Manage".
private struct SavedEditsMenuItems: View {
    let model: LibraryModel
    let includesManage: Bool

    var body: some View {
        if let example = model.exampleSavedEdit {
            Button(example.name) { run(example) }
                .disabled(model.tracks.isEmpty || model.isRunningSavedEdit)
                .help(model.tracks.isEmpty ? LibraryModel.noFolderReason : "")
        }
        if model.exampleSavedEdit != nil, !model.actionGroups.isEmpty {
            Divider()
        }
        ForEach(model.actionGroups) { group in
            let name = LibraryModel.displayName(group.name)
            Button(name) { run(group) }
                .disabled(model.tracks.isEmpty || group.actions.isEmpty || model.isRunningSavedEdit)
                .help(
                    model.tracks.isEmpty
                        ? LibraryModel.noFolderReason
                        : (group.actions.isEmpty ? "\(name) has no steps" : "")
                )
        }
        if includesManage {
            if model.exampleSavedEdit != nil || !model.actionGroups.isEmpty {
                Divider()
            }
            Button("Manage Saved Edits…") { model.openPanel(.savedEdits) }
        }
    }

    /// Confirms first when nothing is selected (`requestRun`), so a group can't blindly
    /// apply (incl. non-undoable cover changes) to the whole library. [review 4]
    private func run(_ group: ActionGroup) {
        Task { await model.requestRun(group) }
    }
}

/// Transient success banner over the file list. Not interactive; hidden from
/// VoiceOver because the message is announced and also shown in the status bar.
private struct FlashBanner: View {
    let text: String
    let kind: LibraryModel.FlashKind

    var body: some View {
        HStack(spacing: 8) {
            // A refusal (a drop that wasn't added) gets a red cross, not the success check (#94).
            Image(systemName: kind == .refused ? "xmark.circle.fill" : "checkmark.circle.fill")
                .foregroundStyle(kind == .refused ? .red : .green)
                .accessibilityHidden(true)
            Text(text)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct ContentView: View {
    @Bindable var model: LibraryModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var filterFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if model.isGuideVisible {
                GuideBar(model: model) { step in
                    switch step {
                    case .getTags: model.present(.tagSource)
                    case .save: model.save()
                    case .rename: model.present(.rename)
                    }
                }
                Divider()
            }
            FileListTable(model: model)
                .overlay {
                    if model.tracks.isEmpty, !model.isLoading {
                        ContentUnavailableView {
                            Label(
                                "Open a folder (⌘O) or drop audio files here.",
                                systemImage: "folder"
                            )
                        } actions: {
                            Button("Open Folder…") { presentOpenFolder(model) }
                                .disabled(model.isBusy)
                        }
                    }
                }
                .overlay {
                    if !model.tracks.isEmpty, model.visibleTracks.isEmpty {
                        ContentUnavailableView.search(text: model.filterText)
                    }
                }
                .overlay(alignment: .bottom) {
                    if let text = model.flash, !model.isLoading {
                        FlashBanner(text: text, kind: model.flashKind)
                            .padding(.bottom, 16)
                            .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: model.flash)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: model.isLoading)
                .onChange(of: model.flash) { _, new in
                    if let new {
                        AccessibilityNotification.Announcement(new).post()
                    }
                }
            Divider()
            HStack {
                Text(model.statusText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                if model.isLoading {
                    ProgressView().controlSize(.small).accessibilityLabel("Loading")
                }
                // At the bottom, like Mp3tag's filter bar; Edit ▸ Filter Files… (⌘F) focuses it.
                TextField("Filter", text: $model.filterText, prompt: Text("Filter files"))
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .frame(width: 180)
                    .focused($filterFocused)
                    .onExitCommand { model.filterText = "" }
                    .help("Show only files whose name or tags contain this text (Esc clears)")
                    .disabled(model.tracks.isEmpty)
                    .onChange(of: model.filterFocusRequest) { filterFocused = true }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        // 770 for the file list, 860 for the window (below, outside the inspector): macOS 15
        // gives the Tag Panel's toolbar section only the room beyond the file list's minimum,
        // so the closed panel's button needs that 90 pt gap (#77). With the panel open the
        // file-list items fit in 770 (TagPanelToolbarTests); a build with Xcode 26.6, which CI
        // uses, needs 10 pt more than an Xcode 27 build, and 750 left Settings in the overflow.
        .frame(minWidth: 770, minHeight: 480)
        // The menu bar already says Liner; without the title the buttons start next to the
        // window controls and have room for longer labels (#72).
        .toolbar(removing: .title)
        .background(LibraryWindowMarker(model: model))
        // On the content, before the inspector: macOS 15 otherwise puts these items in
        // the Tag Panel's toolbar section (#64).
        .toolbar {
            ToolbarItemGroup {
                Button { presentOpenFolder(model) } label: {
                    Label("Open", systemImage: "folder")
                }
                .help("Open a folder of audio files")
                .disabled(model.isBusy)
                Button { model.requestReload() } label: {
                    Label("Reload", systemImage: "arrow.clockwise")
                }
                .help(reason("Reload tags from disk"))
                .disabled(!model.canRunCommands)
            }
            ToolbarItemGroup {
                Button { model.present(.tagSource) } label: {
                    Label("Get Tags", systemImage: "magnifyingglass")
                }
                .help(reason("Get tags online (MusicBrainz, Audible, Discogs, custom sources)"))
                .disabled(!model.canRunCommands)
                Button { model.openPanel(.numbering) } label: {
                    Label("Number", systemImage: "list.number")
                }
                .help(reason("Number tracks in order"))
                .disabled(!model.canRunCommands)
                Button { model.openPanel(.quickActions) } label: {
                    Label("Quick Actions", systemImage: "wand.and.stars")
                }
                .help(reason(
                    "Quick actions: import from filename, change case, find and replace, copy fields"
                ))
                .disabled(!model.canRunCommands)
                actionGroupsMenu
            }
            ToolbarItemGroup {
                Button { model.present(.rename) } label: {
                    Label("Rename Files", systemImage: "pencil")
                }
                .help(reason("Rename files from their tags"))
                .disabled(!model.canRunCommands)
                Button { model.save() } label: {
                    Label("Save", systemImage: "square.and.arrow.down")
                }
                .help(reason("Save changes (⌘S)"))
                .disabled(!model.canSave || model.isLoading)
            }
            ToolbarItemGroup {
                columnsMenu
                SettingsLink {
                    Label("Settings", systemImage: "gearshape")
                }
                .help("Settings (⌘,)")
            }
        }
        .inspector(isPresented: $model.showsTagPanel) {
            TagPanel(model: model)
                .inspectorColumnWidth(min: 260, ideal: 300, max: 420)
                // Declared inside the inspector so macOS gives the Tag Panel its own toolbar
                // section; the file list's items then stay left of the panel (#64).
                .toolbar {
                    Spacer()
                    tagPanelToggle
                }
        }
        // Every toolbar item fits at 860 with the Tag Panel closed (830 measured). Only while
        // closed: this frame would otherwise also cap the minimum with the panel open.
        .frame(minWidth: model.showsTagPanel ? nil : 860)
        .dropDestination(for: URL.self) { urls, _ in
            // A drop that would be ignored (no supported audio files, busy, a prompt is up,
            // or Quit is waiting) is refused, so Finder shows it was not accepted, and the
            // status bar says why (#94).
            model.handleDrop(urls)
        }
        .sheet(isPresented: Binding(get: { model.needsOnboarding }, set: { _ in })) {
            FirstLaunchSheet(model: model)
        }
        .sheet(item: $model.activeSheet) { sheet in
            switch sheet {
            case .rename: RenameSheet(model: model)
            case .tagSource: TagSourceSheet(model: model)
            case .restoreBackup: RestoreBackupSheet(model: model)
            }
        }
        .onReceive(NotificationCenter.default
            .publisher(for: NSWindow.didBecomeKeyNotification))
        { note in
            // A tool panel counts as part of the library window for menu enablement.
            let window = note.object as? NSWindow
            model.libraryWindowIsKey = window === LibraryWindowMarker.window
                || window is ToolPanelWindow
            model.toolPanelIsKey = window is ToolPanelWindow
        }
        .confirmationDialog(
            CountText.runOnAllQuestion(model.actionTargets.count),
            isPresented: Binding(
                get: { model.pendingWholeListRun != nil },
                set: {
                    if !$0 {
                        model.pendingWholeListRun = nil
                    }
                }
            ),
            titleVisibility: .visible, presenting: model.pendingWholeListRun
        ) { _ in
            Button(CountText.runOnAllButton(model.actionTargets.count), role: .destructive) {
                Task { await model.confirmWholeListRun() }
            }
            Button("Cancel", role: .cancel) {}
        } message: { group in
            Text("No files are selected, so \"\(group.name)\" runs on every file shown.")
        }
        .confirmationDialog(
            "Remove the cover from \(CountText.files(model.selection.count))?",
            isPresented: $model.confirmingRemoveCover,
            titleVisibility: .visible
        ) {
            Button("Remove Cover", role: .destructive) { model.removeCoverArt() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Nothing is written until you save. Cover changes can't be undone with ⌘Z.")
        }
        .confirmationDialog(
            "Remove all tags from \(CountText.files(model.selection.count))?",
            isPresented: $model.confirmingRemoveTags,
            titleVisibility: .visible
        ) {
            Button("Remove Tags", role: .destructive) { model.removeTags() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "Every field and the cover art are removed. Nothing is written until you save. ⌘Z brings back the fields but not the cover."
            )
        }
        .confirmationDialog(
            "Discard unsaved changes?",
            isPresented: $model.confirmingReload,
            titleVisibility: .visible
        ) {
            Button("Reload", role: .destructive) { model.reload() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Reload reads the tags from disk again. Changes you haven't saved are lost.")
        }
        .task {
            model.loadActionGroups()
            model.loadCustomDefinitions()
        }
        .alert(
            model.alert?.title ?? "",
            isPresented: Binding(
                get: { model.alert != nil },
                set: {
                    if !$0 {
                        model.alert = nil
                    }
                }
            ),
            presenting: model.alert
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { alert in
            Text(alert.message)
        }
    }

    private var actionGroupsMenu: some View {
        Menu {
            SavedEditsMenuItems(model: model, includesManage: true)
        } label: {
            Label("Saved Edits", systemImage: "square.stack.3d.up")
        }
        .help("Apply saved tag changes to the selected files")
        .disabled(model.isBusy)
    }

    /// The tooltip for a command: its normal help, or why it is unavailable with no folder open.
    private func reason(_ normal: String.LocalizationValue) -> String {
        model.tracks.isEmpty ? LibraryModel.noFolderReason : String(localized: normal)
    }

    private var tagPanelToggle: some View {
        Button { model.showsTagPanel.toggle() } label: {
            Label("Tag Panel", systemImage: "sidebar.trailing")
        }
        .help("Show or hide the Tag Panel")
    }

    private var columnsMenu: some View {
        Menu {
            ColumnsMenuItems(model: model)
        } label: {
            Label("Columns", systemImage: "tablecells")
        }
        .help("Choose which columns to show")
    }
}

/// One checkable item per column; shared by the toolbar's Columns menu and View ▸ Columns.
private struct ColumnsMenuItems: View {
    let model: LibraryModel

    var body: some View {
        ForEach(model.columnFieldKeys, id: \.self) { key in
            Toggle(ColumnSpec.displayName(forKey: key), isOn: Binding(
                get: { model.hasColumn(key) },
                set: { _ in
                    model.toggleColumn(
                        key: key,
                        title: ColumnSpec.candidates.first { $0.key == key }?.title
                            ?? key.capitalized
                    )
                }
            ))
        }
    }
}

/// Help ▸ Liner Help opens the Help window instead of the system's "Help isn't available".
private struct HelpCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .help) {
            // No ⌘? here: it did not show next to the item (manual check E1), and macOS already
            // uses ⌘? to open the Help menu search, which lists this item (manual check R4).
            Button("Liner Help") { openWindow(id: "help") }
        }
    }
}

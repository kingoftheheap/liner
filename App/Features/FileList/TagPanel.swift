import AppKit
import MetaCore
import SwiftUI
import UniformTypeIdentifiers

/// Inspector for editing the selected files' tags (EDIT-04). Common fields (EDIT-05)
/// plus any user-added custom fields (CST-02/04). Edits apply to the whole selection
/// (EDIT-01); a field that differs across the selection shows as "Multiple values"
/// (EDIT-02) and is left untouched unless the user types into it.
struct TagPanel: View {
    @Bindable var model: LibraryModel
    @State private var newFieldName = ""
    /// What the last Add did, when that needs saying (#47).
    @State private var addNote: String?

    var body: some View {
        if model.tracks.isEmpty {
            if model.isLoading {
                ContentUnavailableView("Loading…", systemImage: "hourglass")
            } else {
                ContentUnavailableView("No folder open", systemImage: "folder")
            }
        } else if model.selection.isEmpty {
            ContentUnavailableView(
                "No Selection",
                systemImage: "music.note.list",
                description: Text("Select files in the list to edit their tags.")
            )
        } else {
            ScrollViewReader { scroll in
                Form {
                    CoverArtSection(model: model)
                    Section("Tags — \(model.selection.count) selected") {
                        ForEach(model.tagPanelFieldKeys, id: \.self) { key in
                            TagPanelRow(
                                label: ColumnSpec.displayName(forKey: key), key: key, model: model
                            )
                            .id(key)
                            .contextMenu {
                                Button("Move Up") { model.moveTagPanelField(key, .up) }
                                    .disabled(!model.canMoveTagPanelField(key, .up))
                                Button("Move Down") { model.moveTagPanelField(key, .down) }
                                    .disabled(!model.canMoveTagPanelField(key, .down))
                                Divider()
                                Button(model.customFieldKeys.contains(key)
                                    ? "Remove Field" : "Hide Field")
                                {
                                    model.setTagPanelField(key, shown: false)
                                }
                            }
                        }
                    }
                    Section("Fields") {
                        HStack {
                            TextField("Field name", text: $newFieldName)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit { addField(scroll) }
                                .onChange(of: newFieldName) { _, new in
                                    if !new.isEmpty { addNote = nil }
                                }
                            Button("Add") { addField(scroll) }
                                .disabled(newFieldName.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        if let caption = addFieldCaption {
                            Text(caption)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Menu("Show or Hide Fields") {
                            ForEach(model.orderedTagPanelFields,
                                    id: \.self)
                            { key in
                                Toggle(ColumnSpec.displayName(forKey: key), isOn: Binding(
                                    get: { model.isTagPanelFieldShown(key) },
                                    set: { model.setTagPanelField(key, shown: $0) }
                                ))
                            }
                        }
                        .help(
                            "Choose the fields this panel shows. Unticking an added field removes it; its values stay in the files."
                        )
                    }
                }
                .formStyle(.grouped)
            }
        }
    }

    /// While typing, what Add will do; after Add, what it did. Names are shown as the panel
    /// labels them (stored in capitals, shown capitalized), and case is ignored, so typing
    /// "MY=KEY" finds the field labelled "My=Key" (#47).
    private var addFieldCaption: String? {
        let typed = newFieldName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return addNote }
        let key = TagKey.normalized(typed)
        let name = ColumnSpec.displayName(forKey: key)
        if model.tagPanelFieldKeys.contains(key) {
            return String(localized: "“\(name)” is already in this panel.")
        }
        if ColumnSpec.candidates.contains(where: { $0.key == key }) {
            return String(localized: "Shows “\(name)” again.")
        }
        return name == typed ? nil : String(localized: "Adds “\(name)”: field names ignore case.")
    }

    private func addField(_ scroll: ScrollViewProxy) {
        let outcome = model.addCustomField(newFieldName)
        newFieldName = ""
        let key: String
        switch outcome {
        case .empty:
            return
        case let .added(added):
            key = added
            addNote = nil
        case let .shownAgain(shown):
            key = shown
            addNote = String(localized: "Showed “\(ColumnSpec.displayName(forKey: shown))” again.")
        case let .alreadyShown(existing):
            key = existing
            addNote = String(
                localized: "“\(ColumnSpec.displayName(forKey: existing))” is already in this panel."
            )
        }
        // Take the user to the field, new or existing, ready for its value.
        model.tagPanelFocusRequest = key
        withAnimation { scroll.scrollTo(key, anchor: .center) }
    }
}

/// One editable field row. Commits on Return or when focus leaves; resyncs its text
/// when the selection or underlying value changes (e.g. via undo) while not focused.
private struct TagPanelRow: View {
    let label: String
    let key: String
    @Bindable var model: LibraryModel
    @State private var text = ""
    @FocusState private var focused: Bool
    /// A field being dragged is over this row (#105).
    @State private var isDropTarget = false

    var body: some View {
        let state = model.fieldState(key)
        let display = state.uniformValue ?? ""
        let isMixed = state == .mixed

        return HStack(spacing: 8) {
            // Drag the grip or the name onto another field to move it there (#105); the value
            // box keeps taking dropped text, since the drop below only accepts a Tag Panel
            // field. The grip and the open-hand pointer show that the row can be dragged.
            HStack(spacing: 4) {
                Image(systemName: "line.3.horizontal")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Text(label)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 110)
            .contentShape(Rectangle())
            .pointerStyle(.grabIdle)
            .draggable(TagPanelFieldDrag(key: key)) {
                Text(label).padding(4)
            }
            .help("Drag to move this field. Right-click for more.")
            .accessibilityHidden(true)
            TextField(label, text: $text, prompt: Text(isMixed ? "Multiple values" : ""))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(commit)
                .onChange(of: text) { _, new in
                    if focused {
                        model.notePendingFieldEdit(key, value: new)
                    }
                }
            IconButton(
                "Clear \(label)",
                systemImage: "xmark.circle.fill",
                tip: TagPanelText.clearHelp(label)
            ) {
                model.discardPendingFieldEdit(for: key)
                model.clearField(key)
                text = ""
            }
            .foregroundStyle(.tertiary)
        }
        .background(
            isDropTarget ? Color.accentColor.opacity(0.2) : .clear,
            in: RoundedRectangle(cornerRadius: 4)
        )
        .dropDestination(for: TagPanelFieldDrag.self) { items, _ in
            guard let dragged = items.first?.key, dragged != key else { return false }
            model.moveTagPanelField(dragged, onto: key)
            return true
        } isTargeted: { isDropTarget = $0 }
        .onAppear {
            text = display
            takeFocusIfRequested()
        }
        .onChange(of: model.tagPanelFocusRequest) { takeFocusIfRequested() }
        .onChange(of: display) { _, newValue in
            if !focused {
                text = newValue
            }
        }
        .onChange(of: model.tagPanelResetCount) {
            // The values changed underneath the box (load, Don't Save, Undo/Redo). Drop
            // any typed text first, so leaving the box commits nothing.
            model.discardPendingFieldEdit(for: key)
            focused = false
            text = model.fieldState(key).uniformValue ?? ""
        }
        .onChange(of: focused) { _, nowFocused in
            if nowFocused {
                model.focusedTagKey = key
                // A click into the box selects the whole value, so typing replaces it.
                // (Tab already selects all.)
                FieldEditorSelection.selectAllAfterClick { [model, key] in
                    model.focusedTagKey == key
                }
            } else if model.focusedTagKey == key {
                model.focusedTagKey = nil
            }
            if !nowFocused {
                commit()
                text = model.fieldState(key).uniformValue ?? ""
            }
        }
    }

    /// Focuses this row when the panel asked for it after Add (#47).
    private func takeFocusIfRequested() {
        guard model.tagPanelFocusRequest == key else { return }
        model.tagPanelFocusRequest = nil
        focused = true
    }

    private func commit() {
        // The mixed-field rule (don't wipe an untouched mixed field) lives in the model.
        model.commitPendingFieldEdit()
    }
}

/// Cover-art well: shows the focused file's artwork and edits it across the selection
/// — set via file picker / drag / paste (ART-02), remove (ART-03), export (ART-05).
private struct CoverArtSection: View {
    @Bindable var model: LibraryModel
    @State private var canPaste = NSPasteboard.general.canReadObject(
        forClasses: [NSImage.self], options: nil
    )
    @State private var lastPasteboardChange = NSPasteboard.general.changeCount
    /// Re-checks the clipboard while the panel is visible (stops when it disappears).
    private let pasteTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Section("Cover Art") {
            VStack(spacing: 10) {
                artwork
                if let note = coverMixNote {
                    Label(note, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                // One row when the panel is wide enough; two rows at the narrowest panel
                // width or larger text, so no button label is cut off.
                ViewThatFits(in: .horizontal) {
                    HStack {
                        addButtons
                        Spacer()
                        coverButtons
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack { addButtons }
                        HStack { coverButtons }
                    }
                }
                .controlSize(.small)
            }
            .onAppear(perform: refreshPaste)
            .onReceive(NotificationCenter.default.publisher(
                for: NSApplication.didBecomeActiveNotification
            )) { _ in refreshPaste() }
            .onReceive(pasteTimer) { _ in
                let count = NSPasteboard.general.changeCount
                if count != lastPasteboardChange {
                    refreshPaste()
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first,
                      let data = try? Data(contentsOf: url),
                      LibraryModel.decodedImageType(data) != nil
                else {
                    model.alert = AppAlert(
                        title: String(localized: "Couldn't Use That File"),
                        message: String(localized: "Drop a PNG or JPEG image.")
                    )
                    return false
                }
                model.setCover(data)
                return true
            }
        }
    }

    @ViewBuilder private var addButtons: some View {
        Button("Set…") { pickImage() }
        Button("Paste") { pasteImage() }
            .disabled(!canPaste)
    }

    @ViewBuilder private var coverButtons: some View {
        Button("Export…") { exportImage() }
            .disabled(model.displayedCover == nil)
        Button("Remove", role: .destructive) { model.confirmingRemoveCover = true }
            // A mix means some selected file has a cover, even when the first has none.
            .disabled(model.displayedCover == nil && model.coverMix == nil)
    }

    /// Says when the selected files' covers aren't all the one shown (#74).
    private var coverMixNote: String? {
        switch model.coverMix {
        case .differ: String(localized: "The selected files have different covers.")
        case .someMissing where model.displayedCover == nil:
            String(localized: "Some selected files have a cover.")
        case .someMissing: String(localized: "Some selected files have no cover.")
        case nil: nil
        }
    }

    @ViewBuilder private var artwork: some View {
        if let data = model.displayedCover, let image = NSImage(data: data) {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: 200)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .accessibilityLabel("Cover art")
        } else {
            RoundedRectangle(cornerRadius: 6)
                .fill(.quaternary)
                .frame(height: 160)
                .overlay {
                    VStack(spacing: 4) {
                        Image(systemName: "photo")
                        Text("No artwork").font(.caption)
                    }
                    .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("No cover art")
        }
    }

    private func pickImage() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image]
        panel.prompt = String(localized: "Set Cover")
        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) {
            model.setCover(data)
        }
    }

    private func refreshPaste() {
        lastPasteboardChange = NSPasteboard.general.changeCount
        canPaste = NSPasteboard.general.canReadObject(forClasses: [NSImage.self], options: nil)
    }

    private func pasteImage() {
        model.pasteCover()
        refreshPaste()
    }

    private func exportImage() {
        guard let data = model.displayedCover else { return }
        let export = LibraryModel.coverExport(data)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [export.type]
        panel.nameFieldStringValue = export.fileName
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try data.write(to: url)
            } catch {
                model.alert = AppAlert(
                    title: String(localized: "Couldn't Export Cover"),
                    message: String(
                        localized: "\(error.localizedDescription) Choose another location and try again."
                    )
                )
            }
        }
    }
}

import MetaCore
import SwiftUI
import UniformTypeIdentifiers

/// Manages action groups (AG-01..04): a list of groups on the left (reorderable), and an
/// editor for the selected group on the right — rename, add/reorder/delete actions, edit
/// each action's parameters. "Run" applies the selected group to the current targets.
struct ActionGroupsPanel: View {
    @Bindable var model: LibraryModel
    let close: () -> Void
    @State private var selection: UUID?
    @State private var confirmingWholeLibrary = false
    @State private var confirmingDelete = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                groupList
                Divider()
                editor
            }
            Divider()
            footer
        }
        .frame(minWidth: 780, maxWidth: .infinity, minHeight: 540, maxHeight: .infinity)
        .onAppear { normalizeSelection() }
        .onChange(of: model.exampleSavedEdit?.id) { normalizeSelection() }
        .onChange(of: model.actionGroups.map(\.id)) { normalizeSelection() }
        // Esc does nothing while a saved edit runs, like Done and the close button.
        .closesOnEscape(isEnabled: !model.isRunningSavedEdit)
    }

    // MARK: Groups list

    private var groupList: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                if let example = model.exampleSavedEdit {
                    Section("Examples") {
                        Label(example.name, systemImage: "lock")
                            .help(example.name)
                            .accessibilityValue("Read-only")
                            .tag(example.id)
                    }
                }
                Section("Your Saved Edits") {
                    if model.actionGroups.isEmpty {
                        // Not tagged, so it can't be selected.
                        Text("None yet. Duplicate the example, or click +.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(model.actionGroups) { group in
                        Text(LibraryModel.displayName(group.name))
                            .lineLimit(1)
                            .help(group.name)
                            .tag(group.id)
                    }
                    .onMove { from, to in model.moveActionGroups(fromOffsets: from, toOffset: to) }
                }
            }
            .listStyle(.sidebar)
            // On the list only, so Delete inside the name field still deletes text.
            .onDeleteCommand {
                if selection != nil, !selectionIsExample {
                    confirmingDelete = true
                }
            }

            Divider()
            HStack(spacing: 2) {
                IconButton("Add Saved Edit", systemImage: "plus") { addGroup() }
                IconButton("Duplicate", systemImage: "plus.square.on.square") { duplicateSelected()
                }
                .disabled(selection == nil)
                IconButton("Delete", systemImage: "minus") { confirmingDelete = true }
                    .disabled(selection == nil || selectionIsExample)
                Spacer()
                IconButton("Import Saved Edits…", systemImage: "square.and.arrow.down") {
                    importGroups()
                }
                IconButton("Export Saved Edit…", systemImage: "square.and.arrow.up") {
                    exportSelected()
                }
                .disabled(selectedGroup == nil)
            }
            .padding(6)
        }
        .frame(width: 220)
        .confirmationDialog(
            "Delete \"\(selectedGroupName)\"?",
            isPresented: $confirmingDelete, titleVisibility: .visible
        ) {
            Button("Delete Saved Edit", role: .destructive) { deleteSelected() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "This also deletes its ^[\(selectedGroupActionCount) action](inflect: true). This can't be undone."
            )
        }
    }

    // MARK: Editor

    @ViewBuilder private var editor: some View {
        if let id = selection, model.isExampleSavedEdit(id) {
            if let example = model.exampleSavedEdit, example.id == id {
                exampleEditor(example)
            } else {
                emptyEditor
            }
        } else if let id = selection,
                  let index = model.actionGroups.firstIndex(where: { $0.id == id })
        {
            let group = $model.actionGroups[index]
            VStack(alignment: .leading, spacing: 10) {
                TextField("Name", text: group.name)
                    .textFieldStyle(.roundedBorder)
                    .font(.headline)
                    .onSubmit { model.saveActionGroups() }

                Text("Actions run top to bottom; each sees the previous action's result.")
                    .font(.caption).foregroundStyle(.secondary)

                // No row selection: in a selectable list the first click on an action's text
                // box selected the row instead of the box, and Delete then removed the
                // action. Each row has its own remove button and a Delete Action menu item.
                List {
                    ForEach(group.actions) { $groupAction in
                        ActionRow(
                            action: $groupAction.action,
                            onCommit: { model.saveActionGroups() },
                            onRemove: { removeAction(group, id: groupAction.id) }
                        )
                        .contextMenu {
                            moveMenu(group, id: groupAction.id)
                            Divider()
                            Button("Delete Action", role: .destructive) {
                                removeAction(group, id: groupAction.id)
                            }
                        }
                    }
                    .onMove { from, to in
                        group.wrappedValue.actions.move(fromOffsets: from, toOffset: to)
                        model.saveActionGroups()
                    }
                }

                addActionMenu(group)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            emptyEditor
        }
    }

    private var emptyEditor: some View {
        ContentUnavailableView(
            "No Saved Edit Selected", systemImage: "wand.and.stars",
            description: Text("Select a saved edit, or add one with +.")
        )
        .frame(maxWidth: .infinity)
    }

    /// Read-only view of the built-in example. It is not in `model.actionGroups`, so nothing
    /// here binds into the model: rows get constant bindings, disabled, with a no-op save.
    private func exampleEditor(_ example: ActionGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(example.name).font(.headline)

            // Say why the steps are greyed out before showing them.
            HStack(alignment: .firstTextBaseline) {
                Label(
                    "This example can't be changed. Duplicate it to make your own copy.",
                    systemImage: "lock"
                )
                Spacer()
                Button("Duplicate") { duplicateSelected() }
            }

            Text("Actions run top to bottom; each sees the previous action's result.")
                .font(.caption).foregroundStyle(.secondary)

            List {
                ForEach(example.actions) { groupAction in
                    ActionRow(action: .constant(groupAction.action)) {}
                        .disabled(true)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func moveMenu(_ group: Binding<ActionGroup>, id: UUID) -> some View {
        let actions = group.wrappedValue.actions
        let index = actions.firstIndex { $0.id == id }
        Button("Move Up") { moveAction(group, id: id, by: -1) }
            .disabled(index == nil || index == 0)
        Button("Move Down") { moveAction(group, id: id, by: 1) }
            .disabled(index == nil || index == actions.count - 1)
    }

    private func removeAction(_ group: Binding<ActionGroup>, id: UUID) {
        group.wrappedValue.actions.removeAll { $0.id == id }
        model.saveActionGroups()
    }

    private func moveAction(_ group: Binding<ActionGroup>, id: UUID, by offset: Int) {
        guard let index = group.wrappedValue.actions.firstIndex(where: { $0.id == id }) else {
            return
        }
        let target = index + offset
        guard group.wrappedValue.actions.indices.contains(target) else { return }
        group.wrappedValue.actions.swapAt(index, target)
        model.saveActionGroups()
    }

    private func addActionMenu(_ group: Binding<ActionGroup>) -> some View {
        Menu("Add Action") {
            ForEach(Array(Action.newActionTemplates.enumerated()), id: \.offset) { _, template in
                Button(template.title) { append(group, template) }
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    // MARK: Footer

    private var footer: some View {
        let blockReason = model.toolApplyBlockReason()
        return HStack {
            Label(
                "Runs on \(model.targetScopeLabel(model.actionTargets.count)) — review, then Save.",
                systemImage: "info.circle"
            )
            .font(.caption).foregroundStyle(.secondary)
            Spacer()
            if model.isRunningSavedEdit {
                ProgressView().controlSize(.small).accessibilityLabel("Running")
            }
            if let blockReason {
                Text(blockReason).font(.caption).foregroundStyle(.secondary)
            }
            Button("Done") { close() }
                .keyboardShortcut(.cancelAction)
                .disabled(model.isRunningSavedEdit)
            Button("Run") {
                // Confirm before a blind whole-library run (nothing selected) — group
                // actions can stage non-undoable cover changes across every file. [review 4]
                if model.selection.isEmpty {
                    confirmingWholeLibrary = true
                } else {
                    runSelected()
                }
            }
            .keyboardShortcut(.return, modifiers: .command)
            .buttonStyle(.borderedProminent)
            .disabled(selectedGroupIsEmpty || model.isRunningSavedEdit || blockReason != nil)
            .help(blockReason ?? "")
        }
        .padding(12)
        .confirmationDialog(
            CountText.runOnAllQuestion(model.actionTargets.count),
            isPresented: $confirmingWholeLibrary, titleVisibility: .visible
        ) {
            Button(CountText.runOnAllButton(model.actionTargets.count), role: .destructive) {
                runSelected()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("No files are selected, so this runs on every file shown.")
        }
    }

    // MARK: Actions

    /// The selected group: a user group, or the current mode's example.
    private var selectedGroup: ActionGroup? {
        guard let id = selection else { return nil }
        if let g = model.actionGroups.first(where: { $0.id == id }) {
            return g
        }
        if let example = model.exampleSavedEdit, example.id == id {
            return example
        }
        return nil
    }

    private var selectionIsExample: Bool {
        guard let id = selection else { return false }
        return model.isExampleSavedEdit(id)
    }

    private var selectedGroupIsEmpty: Bool {
        selectedGroup?.actions.isEmpty ?? true
    }

    private var selectedGroupName: String {
        guard let g = selectedGroup else { return "" }
        return LibraryModel.displayName(g.name)
    }

    private var selectedGroupActionCount: Int {
        selectedGroup?.actions.count ?? 0
    }

    /// Keeps the selection valid: first user saved edit, else the example.
    private func normalizeSelection() {
        if selectedGroup == nil {
            selection = model.actionGroups.first?.id ?? model.exampleSavedEdit?.id
        }
    }

    private func addGroup() {
        let group = ActionGroup(name: "New Saved Edit")
        model.upsertActionGroup(group)
        selection = group.id
    }

    private func duplicateSelected() {
        guard let id = selection else { return }
        if let newID = model.duplicateActionGroup(id) {
            selection = newID
        }
    }

    private func deleteSelected() {
        guard let id = selection else { return }
        model.deleteActionGroup(id)
        selection = model.actionGroups.first?.id ?? model.exampleSavedEdit?.id
    }

    /// AG-05: share a saved edit as a file (#28).
    private func exportSelected() {
        guard let group = selectedGroup else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(selectedGroupName).json"
        if panel.runModal() == .OK, let url = panel.url {
            model.exportActionGroup(group, to: url)
        }
    }

    private func importGroups() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Import")
        if panel.runModal() == .OK, let url = panel.url,
           let first = model.importActionGroups(from: url).first
        {
            selection = first
        }
    }

    private func runSelected() {
        guard let group = selectedGroup else { return }
        Task { await model.runSavedEdit(group) }
    }

    private func append(_ group: Binding<ActionGroup>, _ action: Action) {
        group.wrappedValue.actions.append(GroupAction(action))
        model.saveActionGroups()
    }
}

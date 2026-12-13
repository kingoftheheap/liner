import SwiftUI
import TagSources

/// Manages custom online tag source definitions (M7c, SRC-03): the two read-only starters
/// alongside the user's own, list on the left / editor on the right — the same split
/// `ActionGroupsPanel` uses for action groups. Shown in its own "Custom Sources" window,
/// opened from `SettingsView`; Done closes that window (`dismiss` closes a `Window` scene).
struct CustomSourceList: View {
    @Bindable var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var selection: String?
    @State private var draft: SourceDefinition?
    @State private var confirmingDeleteID: String?
    @State private var alert: AppAlert?
    @State private var saveFailure: String?
    /// Selection the user asked for while the draft has unsaved changes.
    @State private var pendingSelection: String?
    /// The id we set the selection back to; the next change to exactly this id is ours.
    @State private var revertTarget: String?
    @State private var confirmingDiscard = false
    @FocusState private var listFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                list
                Divider()
                detail
            }
            Divider()
            footer
        }
        .frame(minWidth: 920, maxWidth: .infinity, minHeight: 600, maxHeight: .infinity)
        .defaultFocus($listFocused, true)
        .onAppear {
            if selection == nil {
                selection = model.customDefinitions.first?.id ?? StarterDefinitions.all.first?.id
            }
            loadDraft()
        }
        .onChange(of: selection) { old, new in
            if let target = revertTarget {
                revertTarget = nil
                if new == target {
                    return
                }
            }
            if saveFailure != nil, old != nil, old != new {
                pendingSelection = new
                revertTarget = old
                selection = old
                confirmingDiscard = true
                return
            }
            loadDraft()
        }
        .confirmationDialog(
            "Discard unsaved changes to \"\(draftName)\"?",
            isPresented: $confirmingDiscard,
            titleVisibility: .visible
        ) {
            Button("Discard", role: .destructive) {
                saveFailure = nil
                selection = pendingSelection
                pendingSelection = nil
            }
            Button("Keep Editing", role: .cancel) { pendingSelection = nil }
        }
    }

    // MARK: List

    private var list: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                Section("Built-in Sources") {
                    ForEach(StarterDefinitions.all) { starter in
                        HStack {
                            Text(starter.displayName)
                            Spacer()
                            Image(systemName: "lock").foregroundStyle(.secondary)
                                .accessibilityLabel("Read-only")
                        }
                        .tag(starter.id)
                    }
                }
                Section("Custom") {
                    ForEach(model.customDefinitions) { definition in
                        HStack {
                            validityIcon(for: definition)
Text(LibraryModel.displayName(definition.displayName))
                        }
                        .tag(definition.id)
                    }
                }
            }
            .listStyle(.sidebar)
            .focused($listFocused)
            // On the list only, so Delete inside an editor field still deletes text.
            .onDeleteCommand {
                if isSelectedCustom {
                    confirmingDeleteID = selection
                }
            }

            Divider()
            HStack(spacing: 2) {
                IconButton("Add Custom Source", systemImage: "plus") { addNew() }
                IconButton("Duplicate", systemImage: "plus.square.on.square") { duplicateSelected() }
                    .disabled(selection == nil)
                IconButton("Delete", systemImage: "minus") { confirmingDeleteID = selection }
                    .disabled(!isSelectedCustom)
                Spacer()
            }
            .padding(6)
        }
        .frame(width: 240)
    }

    private func validityIcon(for definition: SourceDefinition) -> some View {
        let errors = model.validationErrors(for: definition)
        return Image(systemName: errors.isEmpty ? "checkmark.circle" : "exclamationmark.triangle")
            .foregroundStyle(errors.isEmpty ? .green : .orange)
            .help(errors.isEmpty ? String(localized: "Valid") : errors.map(\.description)
                .joined(separator: "\n"))
            .accessibilityLabel(errors.isEmpty ? "Valid" : "Has errors")
    }

    // MARK: Detail

    @ViewBuilder private var detail: some View {
        if let draft, isSelectedCustom {
            CustomSourceEditor(
                model: model,
                definition: Binding(
                    get: { draft },
                    set: { newValue in
                        self.draft = newValue
                        do {
                            try model.saveDefinition(newValue)
                            saveFailure = nil
                        } catch {
                            saveFailure = Self.sentence(error)
                        }
                    }
                )
            )
            .id(draft.id)
            .safeAreaInset(edge: .top, spacing: 0) {
                if let saveFailure {
                    Text("Changes aren't being saved: \(saveFailure)")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                }
            }
        } else if let starter = selectedStarter {
            starterPreview(starter)
        } else {
            ContentUnavailableView(
                "No Source Selected", systemImage: "network",
                description: Text("Select a source, or add one with +.")
            )
        }
    }

    private func starterPreview(_ starter: SourceDefinition) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(starter.displayName).font(.headline)
                Spacer()
                Label("Read-only", systemImage: "lock").font(.caption).foregroundStyle(.secondary)
            }
            Text("Search: \(starter.search.urlTemplate)")
                .font(.caption).foregroundStyle(.secondary)
            Text("Release: \(starter.release.urlTemplate)")
                .font(.caption).foregroundStyle(.secondary)
            Text("Shipped with Liner. Duplicate it to make an editable copy.")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button("Duplicate to Edit") { duplicate(starter) }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            Text(CountText.customSources(model.customDefinitions.count))
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Done") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(12)
        .confirmationDialog(
            "Delete this custom source?",
            isPresented: Binding(
                get: { confirmingDeleteID != nil },
                set: {
                    if !$0 {
                        confirmingDeleteID = nil
                    }
                }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) { deleteConfirmed() }
            Button("Cancel", role: .cancel) { confirmingDeleteID = nil }
        } message: {
            Text("This also removes its saved secret, if any. This can't be undone.")
        }
        .alert(
            alert?.title ?? "",
            isPresented: Binding(
                get: { alert != nil },
                set: {
                    if !$0 {
                        alert = nil
                    }
                }
            ),
            presenting: alert
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { alert in
            Text(alert.message)
        }
    }

    // MARK: Actions

    private var isSelectedCustom: Bool {
        guard let selection else { return false }
        return model.customDefinitions.contains { $0.id == selection }
    }

    private var selectedStarter: SourceDefinition? {
        StarterDefinitions.all.first { $0.id == selection }
    }

    /// Error text without a trailing period, so callers can add their own punctuation.
    private static func sentence(_ error: Error) -> String {
        var text = error.localizedDescription
        if text.hasSuffix(".") {
            text.removeLast()
        }
        return text
    }

    private var draftName: String {
LibraryModel.displayName(draft?.displayName ?? "")
    }

    private func loadDraft() {
        saveFailure = nil
        guard let selection else {
            draft = nil
            return
        }
        draft = model.customDefinitions.first { $0.id == selection }
    }

    private func addNew() {
        let id = uniqueID(base: "custom-source")
        let definition = SourceDefinition(
            id: id,
            displayName: "New Source",
            search: RequestSpec(
                urlTemplate: "https://",
                headers: [:],
                resultsPath: nil,
                fields: [:]
            ),
            release: RequestSpec(
                urlTemplate: "https://",
                headers: [:],
                resultsPath: nil,
                fields: [:]
            )
        )
        do {
            try model.saveDefinition(definition)
        } catch {
            alert = AppAlert(
                title: String(localized: "Couldn't Add Source"),
                message: String(localized: "\(Self.sentence(error)) Try again.")
            )
            return
        }
        selection = id
    }

    private func duplicateSelected() {
        if let starter = selectedStarter {
            duplicate(starter)
        } else if let selection,
                  let existing = model.customDefinitions.first(where: { $0.id == selection })
        {
            duplicate(existing)
        }
    }

    /// Copies a definition (starter or custom) under a fresh id. Deliberately doesn't copy
    /// any Keychain secret — the duplicate is a different source as far as auth is
    /// concerned, and silently sharing a secret across it would be surprising.
    private func duplicate(_ source: SourceDefinition) {
        var copy = source
        copy.id = uniqueID(base: "\(source.id)-copy")
        copy.displayName = "\(source.displayName) copy"
        do {
            try model.saveDefinition(copy)
        } catch {
            alert = AppAlert(
                title: String(localized: "Couldn't Duplicate Source"),
                message: String(localized: "\(Self.sentence(error)) Try again.")
            )
            return
        }
        selection = copy.id
    }

    /// Clears the Keychain secret before deleting the definition, and bails out of the
    /// delete entirely if the clear fails — freeing `id` while an orphaned secret is still
    /// under it would let a later Add/Duplicate that regenerates the same id silently
    /// adopt that stale secret (lookup is purely id-keyed).
    private func deleteConfirmed() {
        guard let id = confirmingDeleteID else { return }
        confirmingDeleteID = nil
        saveFailure = nil
        do {
            try model.clearCustomToken(for: id)
        } catch {
            alert = AppAlert(
                title: String(localized: "Couldn't Delete"),
                message: String(
                    localized: "Couldn't clear the saved secret for \"\(id)\", so it wasn't deleted. Try again."
                )
            )
            return
        }
        do {
            try model.deleteDefinition(id: id)
        } catch {
            alert = AppAlert(
                title: String(localized: "Couldn't Delete"),
                message: String(localized: "\(Self.sentence(error)) Try again.")
            )
            return
        }
        if selection == id {
            selection = model.customDefinitions.first?.id ?? StarterDefinitions.all.first?.id
        }
    }

    private func uniqueID(base: String) -> String {
        let taken = Set(model.customDefinitions.map(\.id)).union(StarterDefinitions.all.map(\.id))
        guard taken.contains(base) else { return base }
        var suffix = 2
        while taken.contains("\(base)-\(suffix)") {
            suffix += 1
        }
        return "\(base)-\(suffix)"
    }
}

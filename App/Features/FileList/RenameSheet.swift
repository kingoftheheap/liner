import MetaCore
import SwiftUI

/// Rename the selected files from a `%token%` pattern, with a live preview (REN-03)
/// and a reminder that originals are backed up first.
struct RenameSheet: View {
    @Bindable var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var pattern = "%artist% - %title%"
    @State private var shortenLongNames = false
    @FocusState private var patternFocused: Bool
    /// "Save Pattern As…" (REN-05): the name being typed, and the confirmation shown when
    /// a saved pattern already has it.
    @State private var savingPattern = false
    @State private var saveName = ""
    @State private var confirmingReplace = false
    @State private var managingPatterns = false

    var body: some View {
        let proposals = model.previewRename(pattern: pattern, shortenLongNames: shortenLongNames)
        let changing = proposals.filter(\.changes).count
        let anyTooLong = proposals.contains(where: \.nameTooLong)
        let suggestions = anyTooLong ? model.renameSuggestions(pattern: pattern) : []

        return VStack(alignment: .leading, spacing: 12) {
            Text("Rename \(model.targetScopeLabel(model.actionTargets.count))")
                .font(.headline)

            HStack {
                TextField("Pattern", text: $pattern)
                    .textFieldStyle(.roundedBorder)
                    .focused($patternFocused)
                Menu("Presets") {
                    Section("Built-in") {
                        ForEach(RenamePattern.presets, id: \.name) { preset in
                            Button(preset.name) { pattern = preset.pattern }
                        }
                    }
                    if !model.savedRenamePatterns.isEmpty {
                        Section("Saved") {
                            ForEach(model.savedRenamePatterns, id: \.name) { saved in
                                Button(saved.name) { pattern = saved.pattern }
                            }
                        }
                    }
                    Divider()
                    Button("Save Pattern As…") {
                        saveName = ""
                        savingPattern = true
                    }
                    .disabled(pattern.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Manage Saved Patterns…") { managingPatterns = true }
                        .disabled(model.savedRenamePatterns.isEmpty)
                }
                .fixedSize()
                .help("Pick a built-in or saved pattern, or save this one under a name")
            }
            Text(
                "Tokens: %title% %artist% %album% %albumartist% %track% %year% %genre% %composer% %chaptertitle%. A “/” creates folders."
            )
            .font(.caption)
            .foregroundStyle(.secondary)

            // #65: names over the 255-byte limit are flagged below; offer patterns that
            // fit, or cutting just the long names.
            if anyTooLong || shortenLongNames {
                VStack(alignment: .leading, spacing: 4) {
                    if anyTooLong {
                        Label(
                            "Some names are longer than macOS allows (255 characters). Those files won’t be renamed.",
                            systemImage: "exclamationmark.triangle"
                        )
                        if suggestions.isEmpty {
                            Text("No shorter pattern fits every file.")
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Patterns that fit:")
                                .foregroundStyle(.secondary)
                            ForEach(suggestions.prefix(3), id: \.self) { suggestion in
                                Button(suggestion) { pattern = suggestion }
                                    .buttonStyle(.link)
                                    .help("Use this pattern")
                            }
                        }
                    }
                    Toggle("Shorten long names", isOn: $shortenLongNames)
                        .help("Cut only the names that are too long, keeping the extension")
                }
                .font(.caption)
            }

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(proposals) { proposal in
                        HStack(spacing: 8) {
                            // Middle truncation keeps the extension visible; hover shows
                            // the full name.
                            Text(proposal.sourceName)
                                .truncationMode(.middle)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .help(proposal.sourceName)
                            Image(systemName: "arrow.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                            let destination = proposal.problem
                                .map { String(localized: "Not renamed: \($0)") }
                                ?? proposal.destinationName
                            Text(destination)
                                .truncationMode(.middle)
                                .foregroundStyle(proposal.changes ? .primary : .secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .help(destination)
                        }
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .font(.callout)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(
                            "\(proposal.sourceName), becomes \(proposal.problem.map { "not renamed: \($0)" } ?? proposal.destinationName)"
                        )
                    }
                }
                .padding(.vertical, 4)
            }
            .frame(minHeight: 200)

            if model.hasUnsavedChanges {
                Label(
                    "Save your changes (⌘S) before renaming.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            HStack {
                Label("Originals are backed up before renaming.", systemImage: "shield")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if changing == 0 {
                    Text(
                        !proposals.isEmpty && proposals.allSatisfy { $0.problem != nil }
                            ? "Nothing can be renamed: see the problems below."
                            : "Nothing to rename: every name already matches."
                    ).font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(CountText.renameButton(changing)) {
                    model.applyRename(pattern: pattern, shortenLongNames: shortenLongNames)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(changing == 0 || model.hasUnsavedChanges)
            }
        }
        .padding(20)
        // Resizable: never smaller than the original fixed size, so nothing clips at
        // larger text sizes (NFR-04). A sheet's window is resizable only with
        // .fitted sizing; without it SwiftUI ignores the max sizes.
        .frame(
            minWidth: 600, idealWidth: 600, maxWidth: .infinity,
            minHeight: 460, idealHeight: 460, maxHeight: .infinity
        )
        .presentationSizing(.fitted)
        .defaultFocus($patternFocused, true)
        .onAppear { pattern = model.renameStartPattern }
        .alert("Save Pattern", isPresented: $savingPattern) {
            TextField("Name", text: $saveName)
            Button("Save") {
                if model.hasSavedRenamePattern(named: saveName) {
                    confirmingReplace = true
                } else {
                    model.saveRenamePattern(name: saveName, pattern: pattern)
                }
            }
            .disabled(saveName.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saves “\(pattern)” under a name in the Presets menu.")
        }
        .confirmationDialog(
            "Replace the saved pattern “\(saveName.trimmingCharacters(in: .whitespaces))”?",
            isPresented: $confirmingReplace
        ) {
            Button("Replace") { model.saveRenamePattern(name: saveName, pattern: pattern) }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $managingPatterns) {
            SavedRenamePatternsSheet(model: model)
        }
    }
}

/// Renames and deletes saved rename patterns (REN-05).
private struct SavedRenamePatternsSheet: View {
    @Bindable var model: LibraryModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Saved Patterns").font(.headline)
            if model.savedRenamePatterns.isEmpty {
                Text("No saved patterns.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(Array(model.savedRenamePatterns.enumerated()), id: \.element.name) {
                        index, saved in
                        SavedPatternRow(model: model, index: index, saved: saved)
                    }
                }
                .listStyle(.bordered(alternatesRowBackgrounds: true))
            }
            HStack {
                Text("Click a name to rename it. Press Return to keep the new name.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 480, idealWidth: 480, minHeight: 300, idealHeight: 300)
    }
}

private struct SavedPatternRow: View {
    @Bindable var model: LibraryModel
    let index: Int
    let saved: SavedRenamePattern
    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                TextField("Name", text: $name)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit(commit)
                Text(saved.pattern)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(saved.pattern)
            }
            Spacer()
            IconButton("Delete \(saved.name)", systemImage: "trash") {
                model.deleteSavedRenamePattern(at: index)
            }
        }
        .onAppear { name = saved.name }
        .onChange(of: focused) { _, isFocused in
            if !isFocused {
                commit()
            }
        }
    }

    /// Keeps the new name, or puts the old one back when it is blank or already taken.
    private func commit() {
        if name != saved.name, !model.renameSavedRenamePattern(at: index, to: name) {
            name = saved.name
        }
    }
}

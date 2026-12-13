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
                    ForEach(RenamePattern.presets, id: \.name) { preset in
                        Button(preset.name) { pattern = preset.pattern }
                    }
                }
                .fixedSize()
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
                            "Some names are longer than macOS allows (255 bytes). Those files won’t be renamed.",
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
    }
}

import MetaCore
import SwiftUI

/// Lists the selected file's backups, newest first; "Review Changes…" shows what restoring
/// the chosen one would change, then Restore puts it back (#5). The current file is
/// backed up before it is replaced, so a restore can be undone.
struct RestoreBackupSheet: View {
    @Bindable var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: URL?
    /// Set once "Review Changes…" has read the backup: the second page.
    @State private var changes: [RestoreChange]?
    @State private var reading = false

    var body: some View {
        let target = model.restoreTarget
        let backups = target.map(model.backups(for:)) ?? []

        return VStack(alignment: .leading, spacing: 12) {
            if let changes, let chosen {
                preview(changes, backup: chosen, target: target)
            } else {
                picker(backups, target: target)
            }
        }
        .padding(20)
        .frame(
            minWidth: 520, idealWidth: 520, maxWidth: .infinity,
            minHeight: 340, idealHeight: 340, maxHeight: .infinity
        )
        .presentationSizing(.fitted)
        .onAppear { chosen = backups.first }
    }

    // MARK: Page 1: pick a backup

    @ViewBuilder
    private func picker(_ backups: [URL], target: URL?) -> some View {
        Text("Restore “\(target?.lastPathComponent ?? "")” from Backup")
            .font(.headline)
            .lineLimit(2)

        if backups.isEmpty {
            Group {
                if model.backupsEnabled {
                    Text(
                        "This file has no backups yet. Liner makes one each time it saves or renames the file."
                    )
                } else {
                    Text("This file has no backups. Backups are off in Settings ▸ Backups.")
                }
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            List(backups, id: \.self, selection: $chosen) { backup in
                HStack {
                    Text(Self.dateText(backup))
                    Spacer()
                    Text(Self.sizeText(backup))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .frame(minHeight: 160)
        }

        if model.hasUnsavedChanges {
            Label(
                "Save your changes (⌘S) before restoring a backup.",
                systemImage: "exclamationmark.triangle"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }

        HStack {
            if reading {
                ProgressView().controlSize(.small)
            }
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Review Changes…") {
                guard let chosen, let target else { return }
                reading = true
                Task {
                    if let found = await model.restoreChanges(restoring: chosen, to: target) {
                        changes = found
                    } else {
                        model.alert = AppAlert(
                            title: String(localized: "Couldn't Read Backup"),
                            message: String(
                                localized: "Liner couldn't read the tags in this backup."
                            )
                        )
                    }
                    reading = false
                }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(chosen == nil || target == nil || model.hasUnsavedChanges || reading)
        }
    }

    // MARK: Page 2: what will change

    @ViewBuilder
    private func preview(_ changes: [RestoreChange], backup: URL, target: URL?) -> some View {
        Text("Restore the backup from \(Self.dateText(backup))?")
            .font(.headline)
            .lineLimit(2)

        if changes.isEmpty {
            Text(
                "The tags and cover in this backup are the same as now. Restoring still replaces the file with the backup."
            )
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    GridRow {
                        Text("Field")
                        Text("Now")
                        Text("After Restore")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    Divider()
                    ForEach(changes) { change in
                        GridRow {
                            Text(change.field)
                            Self.value(change.now).foregroundStyle(.secondary)
                            Self.value(change.restored)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 160)
        }

        HStack {
            Label(
                "The current file is backed up first, so you can undo this.",
                systemImage: "shield"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            Spacer()
            Button("Back") { self.changes = nil }
                .keyboardShortcut(.cancelAction)
            Button("Restore") {
                if let target {
                    Task { await model.restoreBackup(backup, to: target) }
                }
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(target == nil || model.hasUnsavedChanges)
        }
    }

    /// A field value, or a dimmed "(empty)" when the field is missing.
    private static func value(_ text: String) -> Text {
        text.isEmpty ? Text("(empty)").italic() : Text(text)
    }

    private static func dateText(_ backup: URL) -> String {
        guard let date = BackupStore.date(of: backup) else { return backup.lastPathComponent }
        return date.formatted(date: .abbreviated, time: .standard)
    }

    private static func sizeText(_ backup: URL) -> String {
        let size = (try? backup.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
}

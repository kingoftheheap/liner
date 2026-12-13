import AppKit
import MetaCore
import SwiftUI

/// Settings ▸ Backups: on/off, how many to keep per file, the folder, and the space the
/// folder uses (#5, #85).
struct BackupSettingsSection: View {
    @Bindable var model: LibraryModel
    @State private var spaceUsed: String?
    @State private var problem: String?
    /// Bumped when a window becomes key, so "Space used" is recounted after saves made in
    /// the library window while Settings stayed open.
    @State private var recount = 0
    @State private var deleteAge = BackupAge.threeMonths
    /// Backups "Delete…" found, waiting for the confirmation dialog.
    @State private var pendingDelete: PendingDelete?
    @State private var deleteResult: String?

    var body: some View {
        let root = model.activeBackupStore.root

        Section {
            Toggle("Back up files before changing them", isOn: $model.backupsEnabled)
            Picker("Backups to keep per file", selection: $model.backupsToKeep) {
                ForEach(LibraryModel.backupsToKeepChoices, id: \.self) { count in
                    Text(count == 0 ? String(localized: "All") : "\(count)").tag(count)
                }
            }
            .disabled(!model.backupsEnabled)
            LabeledContent("Folder") {
                VStack(alignment: .trailing, spacing: 6) {
                    Text((root.path as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(root.path)
                    HStack {
                        if model.backupFolder != nil {
                            Button("Use Default") {
                                problem = nil
                                model.backupFolder = nil
                            }
                        }
                        Button("Show in Finder") { reveal(root) }
                        Button("Choose…") { chooseFolder() }
                    }
                }
            }
            LabeledContent("Space used", value: spaceUsed ?? String(localized: "Counting…"))
            LabeledContent("Delete backups older than") {
                HStack {
                    Picker("Delete backups older than", selection: $deleteAge) {
                        ForEach(BackupAge.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Button("Delete…") { findOldBackups() }
                }
            }
            if let deleteResult {
                Text(deleteResult)
                    .foregroundStyle(.secondary)
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
            }
        } header: {
            Text("Backups")
        } footer: {
            Group {
                if model.backupsEnabled {
                    Text(
                        "Liner copies each file before changing it. When a file has more backups than this, the oldest are deleted. Changing the folder doesn't move the backups already made."
                    )
                } else {
                    Label(
                        "Backups are off: a saved change or rename can't be undone from Liner.",
                        systemImage: "exclamationmark.triangle"
                    )
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .onReceive(NotificationCenter.default
            .publisher(for: NSWindow.didBecomeKeyNotification))
        { _ in
            recount += 1
        }
        .confirmationDialog(
            pendingDelete.map {
                String(localized: "Delete \(CountText.backups($0.urls.count)) (\($0.size))?")
            } ?? "",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: {
                    if !$0 {
                        pendingDelete = nil
                    }
                }
            )
        ) {
            Button("Delete", role: .destructive) { deleteOldBackups() }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text(
                "This can't be undone. Only Liner's backup copies are deleted; your audio files aren't changed."
            )
        }
        // The result line is about the folder it ran on.
        .onChange(of: root) { deleteResult = nil }
        .task(id: "\(root.path)#\(recount)") {
            let store = model.activeBackupStore
            let bytes = await Task.detached(priority: .utility) { store.totalSize() }.value
            spaceUsed = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        }
    }

    /// Lists the backups older than the chosen age off the main thread, then asks first.
    private func findOldBackups() {
        deleteResult = nil
        let store = model.activeBackupStore
        let cutoff = deleteAge.cutoff(from: .now)
        let age = deleteAge.label
        Task {
            let (urls, bytes) = await Task.detached(priority: .userInitiated) { () -> (
                [URL],
                Int64
            ) in
                let urls = store.backups(olderThan: cutoff)
                let bytes = urls.reduce(Int64(0)) {
                    $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
                }
                return (urls, bytes)
            }.value
            if urls.isEmpty {
                deleteResult = String(localized: "No backups are older than \(age).")
            } else {
                pendingDelete = PendingDelete(
                    urls: urls, cutoff: cutoff,
                    size: ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
                )
            }
        }
    }

    private func deleteOldBackups() {
        guard let pending = pendingDelete else { return }
        pendingDelete = nil
        let store = model.activeBackupStore
        Task {
            let deleted = await Task.detached(priority: .userInitiated) {
                store.deleteBackups(olderThan: pending.cutoff)
            }.value
            deleteResult = String(localized: "Deleted \(CountText.backups(deleted)).")
            deleteAge = .threeMonths // so a later Delete… doesn't start from "any age"
            recount += 1
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Choose")
        panel.message = String(localized: "Choose where Liner keeps backups.")
        guard panel.runModal() == .OK, let picked = panel.url else { return }
        let folder = picked.resolvingSymlinksInPath()
        guard FileManager.default.isWritableFile(atPath: folder.path) else {
            problem =
                String(
                    localized: "Liner can't write to “\(folder.lastPathComponent)”. Choose another folder."
                )
            return
        }
        problem = nil
        let isDefault = folder.standardizedFileURL == BackupStore.defaultRoot().standardizedFileURL
        model.backupFolder = isDefault ? nil : folder
    }

    /// Opens the folder in Finder, creating it first if no backup has been made yet.
    private func reveal(_ folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }
}

private struct PendingDelete {
    let urls: [URL]
    let cutoff: Date
    let size: String
}

/// The ages "Delete backups older than" offers (#85).
enum BackupAge: CaseIterable {
    case week, month, threeMonths, year, any

    var label: String {
        switch self {
        case .week: String(localized: "1 week")
        case .month: String(localized: "1 month")
        case .threeMonths: String(localized: "3 months")
        case .year: String(localized: "1 year")
        case .any: String(localized: "any age (all backups)")
        }
    }

    /// Backups made before this date are older than the age; `.any` takes every backup.
    func cutoff(from now: Date) -> Date {
        let calendar = Calendar.current
        return switch self {
        case .week: calendar.date(byAdding: .day, value: -7, to: now) ?? now
        case .month: calendar.date(byAdding: .month, value: -1, to: now) ?? now
        case .threeMonths: calendar.date(byAdding: .month, value: -3, to: now) ?? now
        case .year: calendar.date(byAdding: .year, value: -1, to: now) ?? now
        case .any: now.addingTimeInterval(1) // a backup made this second counts too
        }
    }
}

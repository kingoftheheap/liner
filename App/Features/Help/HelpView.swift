import SwiftUI

/// Help ▸ Liner Help (#70): how the app is used, in the order a new user needs it.
/// Static text; the install steps stay in the README because whoever reads this window
/// has already opened the app.
struct HelpView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Liner Help").font(.title)
                section("Open files") {
                    "Choose File ▸ Open Folder… (⌘O), or drop a folder or audio files on the window. Every file is selected after opening."
                }
                section("Edit tags") {
                    "Select files, then type in the Tag Panel (⌥⌘I shows or hides it). With several files selected, a field shows “Multiple values” when they differ; typing a value sets it on all of them. You can also edit a cell in the file list directly. A field can hold several values, such as two artists: they are shown separated by `\\\\` (two backslashes), and typing `\\\\` between names saves them as separate values."
                }
                section("Save") {
                    "Nothing is written until you choose File ▸ Save (⌘S). A dot before a file name marks unsaved changes. Undo (⌘Z) and Redo (⇧⌘Z) work on tag changes; cover changes can't be undone with ⌘Z."
                }
                section("Get tags online") {
                    "Tags ▸ Get Tags… (⇧⌘T) looks up the album or audiobook on MusicBrainz, Audible, Discogs or a custom source, shows what would change, and applies it when you confirm."
                }
                section("Rename files") {
                    "File ▸ Rename Files… (⇧⌘R) renames the selected files from their tags, for example %track%. %title%. The sheet shows every new name before anything moves."
                }
                section("Other tools") {
                    "Tags ▸ Number Tracks…, Quick Actions… and Saved Edits change tags in bulk. Edit ▸ Copy Tags and Paste Tags copy one file's fields onto other files. Edit ▸ Filter Files… (⌘F) shows only files whose name or tags contain some text."
                }
                section("Backups") {
                    "Before Liner changes or renames a file, it copies the original to ~/Library/Application Support/Liner/Backups, in folders that mirror where the file was. Settings ▸ Backups sets how many backups of each file to keep (the oldest are deleted), where they are kept, and whether to make them at all, shows the space they use, and can delete backups older than an age you pick. To undo changes, select one file and choose File ▸ Restore from Backup…; the current file is backed up first."
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func section(_ title: LocalizedStringKey,
                         _ body: () -> LocalizedStringKey) -> some View
    {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(body()).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

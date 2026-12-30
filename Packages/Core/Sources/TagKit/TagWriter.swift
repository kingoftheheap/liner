import Foundation
import MetaCore

/// Crash-safe tag writes (NFR-02). The original file is never written in place:
/// edits are applied to a temp copy in the same directory, then swapped in with an
/// atomic `replaceItemAt`. A crash mid-write leaves the original intact. Before any
/// change, the pristine original is copied to the backup store so the edit can be
/// rolled back.
public enum TagWriter {
    public enum WriteError: Error, Equatable {
        case openFailed(String)
        case saveFailed(String)
        /// The format can't store these field names; nothing was written (#33).
        case fieldsNotSupported(path: String, keys: [String])
    }

    /// Backs up the original, copies `path` to a sibling temp file, applies `mutate`,
    /// saves, then atomically replaces the original. Pass `backup: nil` to skip the
    /// backup (e.g. in tests); the default keeps a recoverable copy.
    public static func update(
        path: String,
        backup: BackupStore? = BackupStore(),
        id3: ID3SaveOptions = ID3SaveOptions(),
        _ mutate: (TagFile) -> Void
    ) throws {
        let url = URL(fileURLWithPath: path)
        let fm = FileManager.default
        try FileSafety.assertNotSymlink(url) // don't write tags through a link (NFR-06)
        // Pruned only after the file is replaced, and removed if the save fails, so a failing
        // save leaves the backup history as it was (#95).
        let made = try backup?.backup(url, prune: false)
        do {
            try write(path: path, id3: id3, mutate)
        } catch {
            if let made { try? fm.removeItem(at: made) }
            throw error
        }
        backup?.prune(url)
    }

    /// Copies `path` to a hidden sibling, applies `mutate`, saves, then replaces `path`.
    private static func write(
        path: String, id3: ID3SaveOptions, _ mutate: (TagFile) -> Void
    ) throws {
        let url = URL(fileURLWithPath: path)
        let fm = FileManager.default
        // The temp copy keeps the file's extension last: TagLib picks its parser from the
        // extension, and without one it guesses from the contents, which opened MKA and MKV
        // files holding FLAC audio as FLAC and damaged them. Hidden, so a leftover copy
        // isn't listed by the scanner.
        let ext = url.pathExtension
        let tmp = url.deletingLastPathComponent().appendingPathComponent(
            // Not the file's name: with it, a long name went past 255 characters (#37).
            ".liner-\(UUID().uuidString).tmp" +
                (ext.isEmpty ? "" : ".\(ext)")
        )

        try FileSafety.copyUnlocked(url, to: tmp)
        var cleanupTmp = true
        defer { if cleanupTmp { try? fm.removeItem(at: tmp) } }

        // Scope the TagFile so its FileRef is released (file closed) before the swap.
        do {
            guard let file = TagFile.open(path: tmp.path) else { throw WriteError.openFailed(path) }
            mutate(file)
            guard file.rejectedKeys.isEmpty else {
                throw WriteError.fieldsNotSupported(path: path, keys: file.rejectedKeys)
            }
            guard file.save(id3: id3) else { throw WriteError.saveFailed(path) }
        }

        _ = try fm.replaceItemAt(url, withItemAt: tmp)
        cleanupTmp = false // tmp was consumed by the replace
    }
}

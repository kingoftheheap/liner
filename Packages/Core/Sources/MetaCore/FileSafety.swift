import Foundation

/// Guards for user-facing file writes (NFR-06). Liner refuses to write through a
/// symlinked file so a tag write, backup, or rename can't rewrite a link target
/// masquerading as an audio file.
///
/// `assertNotSymlink` checks the **final path component** only (`O_NOFOLLOW` semantics).
/// Linked *ancestor* folders are handled where they can occur (#25): loaded files come
/// from `AudioLibraryScanner`, which doesn't descend into linked folders and resolves the
/// paths it returns, and a rename checks the folders it moves into with
/// `assertNoLinkedFolder`. Checking every ancestor would wrongly flag system links such
/// as `/var`, `/tmp` and `/Volumes`.
public enum FileSafety {
    public enum Violation: Error, Equatable, LocalizedError {
        /// The final path component of a write target is a symbolic link.
        case symbolicLink(path: String)

        public var errorDescription: String? {
            switch self {
            case let .symbolicLink(path):
                "\(path) is a symbolic link; Liner won't write through links."
            }
        }
    }

    /// Throws `Violation.symbolicLink` if `url`'s final path component is a symbolic
    /// link. A missing file is not a violation — the subsequent write fails on its own.
    public static func assertNotSymlink(_ url: URL) throws {
        let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey])
        if values?.isSymbolicLink == true {
            throw Violation.symbolicLink(path: url.path)
        }
    }

    /// The first existing folder on the way from `base` down to `target`'s folder that is a
    /// symbolic link, or nil. Only folders below `base` count, so system links above it
    /// (`/var`, `/Volumes`) don't.
    public static func firstLinkedFolder(below base: URL, toward target: URL) -> URL? {
        let root = base.standardizedFileURL.path
        var folder = target.deletingLastPathComponent().standardizedFileURL
        var found: URL?
        while folder.path.hasPrefix(root + "/") {
            let values = try? folder.resourceValues(forKeys: [.isSymbolicLinkKey])
            if values?.isSymbolicLink == true {
                found = folder // keep walking up: report the outermost link
            }
            folder = folder.deletingLastPathComponent()
        }
        return found
    }

    /// Throws `Violation.symbolicLink` if a folder between `base` and `target` is a
    /// symbolic link, so a rename can't move a file through it to another place (#25).
    public static func assertNoLinkedFolder(below base: URL, toward target: URL) throws {
        if let link = firstLinkedFolder(below: base, toward: target) {
            throw Violation.symbolicLink(path: link.path)
        }
    }

    /// Copies `source` to `destination` and clears the copy's Locked flag. A copy of a
    /// locked file is locked too, and a locked file can't be deleted, so Liner's own copies
    /// (backups, temp and restore copies) are unlocked to stay removable (#95).
    public static func copyUnlocked(_ source: URL, to destination: URL) throws {
        let fm = FileManager.default
        try fm.copyItem(at: source, to: destination)
        try? fm.setAttributes([.immutable: false], ofItemAtPath: destination.path)
    }

    /// `url` if nothing exists there, else the first free `<name>.1`, `<name>.2`, ...
    /// beside it, so a backup or preserved file never overwrites an existing one.
    public static func uniqueSibling(_ url: URL) -> URL {
        let fm = FileManager.default
        var candidate = url
        var n = 1
        while fm.fileExists(atPath: candidate.path) {
            candidate = url.deletingLastPathComponent()
                .appendingPathComponent("\(url.lastPathComponent).\(n)")
            n += 1
        }
        return candidate
    }

    /// Moves a file that exists but won't decode (partial write / schema change) to
    /// `<name>.corrupt` (or `.corrupt.<n>`) beside it, so the next save doesn't
    /// overwrite recoverable data. Best effort: a failed move is ignored.
    public static func moveAsideCorrupt(_ url: URL) {
        let corrupt = url.deletingLastPathComponent()
            .appendingPathComponent("\(url.lastPathComponent).corrupt")
        try? FileManager.default.moveItem(at: url, to: uniqueSibling(corrupt))
    }
}

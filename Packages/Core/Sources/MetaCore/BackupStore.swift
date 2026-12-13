import Foundation

/// Keeps copies of original files before Liner modifies them, so any change (tag
/// edit or rename) can be rolled back (data safety, NFR-02). Backups live outside
/// the user's music folders, mirroring each original's path with a timestamp suffix
/// so the source location stays recoverable.
public struct BackupStore: Sendable {
    public let root: URL
    /// How many backups of each file to keep; older ones are deleted after each new
    /// backup of that file (#5). 0 keeps every backup.
    public var keepPerFile: Int

    public init(root: URL = BackupStore.defaultRoot(), keepPerFile: Int = 0) {
        self.root = root
        self.keepPerFile = keepPerFile
    }

    /// `~/Library/Application Support/Liner/Backups` (falls back to a temp dir).
    public static func defaultRoot() -> URL {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Liner/Backups", isDirectory: true)
    }

    /// Copies `fileURL` into the backup tree and returns the backup's URL. Never
    /// overwrites an existing backup (a numeric suffix is added on collision).
    @discardableResult
    public func backup(_ fileURL: URL, at date: Date = Date()) throws -> URL {
        try FileSafety.assertNotSymlink(fileURL) // never back up through a link (NFR-06)
        let source = fileURL.resolvingSymlinksInPath()
        let folder = folder(for: source)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let name = "\(source.lastPathComponent).\(Self.stamp(date)).bak"
        let destination = FileSafety.uniqueSibling(folder.appendingPathComponent(name))
        try FileManager.default.copyItem(at: source, to: destination)
        if keepPerFile > 0 {
            // The new backup exists, so a failed delete only leaves an extra old copy.
            for old in backups(for: source).dropFirst(keepPerFile) {
                try? FileManager.default.removeItem(at: old)
            }
        }
        return destination
    }

    /// Bytes used by the backups under `root` (#85); 0 when the folder doesn't exist yet.
    /// Other files (a user-chosen folder's own files, Finder's .DS_Store) don't count.
    public func totalSize() -> Int64 {
        allBackups().reduce(0) {
            $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
    }

    /// Every file under `root` named the way `backup` names them.
    private func allBackups() -> [URL] {
        guard let files = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isRegularFileKey]
        ) else { return [] }
        var found: [URL] = []
        for case let url as URL in files {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                  url.lastPathComponent.range(
                      of: #"\.\d{8}-\d{6}\.bak(\.\d+)?$"#, options: .regularExpression
                  ) != nil
            else { continue }
            found.append(url)
        }
        return found
    }

    /// Every backup under `root` made before `cutoff` (#85). Only files named the way
    /// `backup` names them count, so other files in a user-chosen folder are never listed.
    public func backups(olderThan cutoff: Date) -> [URL] {
        allBackups().filter { Self.date(of: $0).map { $0 < cutoff } ?? false }
    }

    /// Deletes `backups(olderThan:)` and any folders that leaves empty; returns how many
    /// backups were deleted.
    @discardableResult
    public func deleteBackups(olderThan cutoff: Date) -> Int {
        let fm = FileManager.default
        var deleted = 0
        var folders = Set<URL>()
        for url in backups(olderThan: cutoff) where (try? fm.removeItem(at: url)) != nil {
            deleted += 1
            folders.insert(url.deletingLastPathComponent())
        }
        // Walk up from each emptied folder, stopping at `root` or the first one holding
        // anything besides Finder's .DS_Store.
        let rootPath = root.standardizedFileURL.path
        for start in folders {
            var folder = start.standardizedFileURL
            while folder.path.hasPrefix(rootPath + "/"),
                  let names = try? fm.contentsOfDirectory(atPath: folder.path),
                  names.allSatisfy({ $0 == ".DS_Store" }),
                  (try? fm.removeItem(at: folder)) != nil
            {
                folder = folder.deletingLastPathComponent()
            }
        }
        return deleted
    }

    /// The backups of `fileURL` (at its current path), newest first.
    public func backups(for fileURL: URL) -> [URL] {
        let source = fileURL.resolvingSymlinksInPath()
        let folder = folder(for: source)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path),
              let pattern = try? NSRegularExpression(pattern: "^"
                  + NSRegularExpression.escapedPattern(for: source.lastPathComponent)
                  + #"\.(\d{8}-\d{6})\.bak(?:\.(\d+))?$"#)
        else { return [] }
        let found = names.compactMap { name -> (stamp: String, suffix: Int, url: URL)? in
            let ns = name as NSString
            guard let m = pattern.firstMatch(
                in: name,
                range: NSRange(location: 0, length: ns.length)
            )
            else { return nil }
            let suffix = m.range(at: 2)
                .location == NSNotFound ? 0 : Int(ns.substring(with: m.range(at: 2))) ?? 0
            return (ns.substring(with: m.range(at: 1)), suffix, folder.appendingPathComponent(name))
        }
        return found.sorted { ($0.stamp, $0.suffix) > ($1.stamp, $1.suffix) }.map(\.url)
    }

    public enum RestoreError: Error, Equatable, LocalizedError {
        /// The chosen file isn't one of this file's backups.
        case notABackup(path: String)

        public var errorDescription: String? {
            switch self {
            case let .notABackup(path): "\(path) isn't a backup of this file."
            }
        }
    }

    /// Puts `backup`'s contents back at `fileURL` (#5). The current file is backed up
    /// first, so a restore can be undone by restoring that backup. `backup` is copied
    /// aside before that, because the new backup may delete it under `keepPerFile`.
    public func restore(_ backup: URL, to fileURL: URL) throws {
        let fm = FileManager.default
        try FileSafety.assertNotSymlink(fileURL)
        let target = fileURL.resolvingSymlinksInPath()
        guard backups(for: target).contains(where: {
            $0.standardizedFileURL.path == backup.standardizedFileURL.path
        }) else {
            throw RestoreError.notABackup(path: backup.path)
        }
        let staged = target.deletingLastPathComponent()
            .appendingPathComponent(
                ".\(target.lastPathComponent).liner-restore-\(UUID().uuidString)"
            )
        try fm.copyItem(at: backup, to: staged)
        do {
            try self.backup(target)
            _ = try fm.replaceItemAt(target, withItemAt: staged)
        } catch {
            try? fm.removeItem(at: staged)
            throw error
        }
    }

    /// When a backup was made, read from its name; nil for a name `backup` didn't write.
    public static func date(of backup: URL) -> Date? {
        let parts = backup.lastPathComponent.components(separatedBy: ".")
        guard let bak = parts.lastIndex(of: "bak"), bak > 0 else { return nil }
        let stamp = Array(parts[bak - 1])
        guard stamp.count == 15, stamp[8] == "-" else { return nil }
        func number(_ range: Range<Int>) -> Int? {
            Int(String(stamp[range]))
        }
        var c = DateComponents()
        c.year = number(0 ..< 4)
        c.month = number(4 ..< 6)
        c.day = number(6 ..< 8)
        c.hour = number(9 ..< 11)
        c.minute = number(11 ..< 13)
        c.second = number(13 ..< 15)
        return Calendar(identifier: .gregorian).date(from: c)
    }

    /// The folder holding `source`'s backups: its own folder's path mirrored under `root`.
    private func folder(for source: URL) -> URL {
        let relativeDir = String(source.deletingLastPathComponent().path.drop { $0 == "/" })
        return root.appendingPathComponent(relativeDir, isDirectory: true)
    }

    /// Compact sortable timestamp (yyyyMMdd-HHmmss) built without DateFormatter so
    /// the type stays trivially Sendable.
    private static func stamp(_ date: Date) -> String {
        let c = Calendar(identifier: .gregorian)
            .dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(
            format: "%04d%02d%02d-%02d%02d%02d",
            c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0
        )
    }
}

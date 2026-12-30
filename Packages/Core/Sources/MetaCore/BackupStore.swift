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
    /// overwrites an existing backup (a numeric suffix is added on collision). With
    /// `prune` false, older backups stay until `prune(_:)`: a caller that changes the file
    /// prunes only once the change worked, so a failed save can't delete real history (#95).
    @discardableResult
    public func backup(_ fileURL: URL, at date: Date = Date(), prune: Bool = true) throws -> URL {
        try FileSafety.assertNotSymlink(fileURL) // never back up through a link (NFR-06)
        let source = fileURL.resolvingSymlinksInPath()
        let folder = folder(for: source)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let name = "\(Self.baseName(source.lastPathComponent)).\(Self.stamp(date)).bak"
        let destination = FileSafety.uniqueSibling(folder.appendingPathComponent(name))
        try FileManager.default.copyItem(at: source, to: destination)
        if prune {
            self.prune(source)
        }
        return destination
    }

    /// Deletes `fileURL`'s oldest backups past `keepPerFile` (0 keeps all). A failed delete
    /// only leaves an extra old copy.
    public func prune(_ fileURL: URL) {
        guard keepPerFile > 0 else { return }
        for old in backups(for: fileURL.resolvingSymlinksInPath()).dropFirst(keepPerFile) {
            try? FileManager.default.removeItem(at: old)
        }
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
                      of: #"\.\d{8}-\d{6}Z?\.bak(\.\d+)?$"#, options: .regularExpression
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
                  + NSRegularExpression.escapedPattern(for: Self.baseName(source.lastPathComponent))
                  + #"\.(\d{8}-\d{6}Z?)\.bak(?:\.(\d+))?$"#)
        else { return [] }
        let found = names.compactMap { name -> (date: Date, suffix: Int, url: URL)? in
            let ns = name as NSString
            guard let m = pattern.firstMatch(
                in: name,
                range: NSRange(location: 0, length: ns.length)
            )
            else { return nil }
            let suffix = m.range(at: 2)
                .location == NSNotFound ? 0 : Int(ns.substring(with: m.range(at: 2))) ?? 0
            guard let date = Self.date(fromStamp: ns.substring(with: m.range(at: 1)))
            else { return nil }
            return (date, suffix, folder.appendingPathComponent(name))
        }
        // By the time each stamp names, not by the text: a local-time stamp from before
        // #32 can sort after a newer one when the clock went back.
        return found.sorted {
            ($0.date, $0.suffix) > ($1.date, $1.suffix)
        }.map(\.url)
    }

    /// Renames `backups` (from `backups(for:)`, newest first) to the name and folder of the
    /// file now at `newPath`, so Restore still lists them after a rename (#45). The caller
    /// lists them before anything moves, so a batch that swaps two names keeps each file's
    /// backups apart. Each keeps its time stamp; one that can't be moved stays where it was.
    /// Returns how many moved.
    @discardableResult
    public func moveBackups(_ backups: [URL], to newPath: URL) -> Int {
        let newPath = newPath.resolvingSymlinksInPath()
        guard !backups.isEmpty,
              let stampPattern =
              try? NSRegularExpression(pattern: #"\.(\d{8}-\d{6}Z?)\.bak(?:\.\d+)?$"#)
        else { return 0 }
        let folder = folder(for: newPath)
        guard (try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true
        )) != nil else { return 0 }
        var moved = 0
        // Oldest first, so when two share a stamp the older keeps the lower suffix.
        for backup in backups.reversed() {
            let name = backup.lastPathComponent as NSString
            guard let match = stampPattern.firstMatch(
                in: name as String, range: NSRange(location: 0, length: name.length)
            ) else { continue }
            let stamp = name.substring(with: match.range(at: 1))
            let target = folder.appendingPathComponent(
                "\(Self.baseName(newPath.lastPathComponent)).\(stamp).bak"
            )
            let destination = FileSafety.uniqueSibling(target)
            if (try? FileManager.default.moveItem(at: backup, to: destination)) != nil {
                moved += 1
            }
        }
        return moved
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
    /// first, so a restore can be undone by restoring that backup. Older backups are pruned
    /// only once the file is back, so a failed restore keeps the one it was restoring (#95).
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
                ".liner-restore-\(UUID().uuidString)" // no file name in it: fits any name (#37)
            )
        try fm.copyItem(at: backup, to: staged)
        var made: URL?
        do {
            made = try self.backup(target, prune: false)
            _ = try fm.replaceItemAt(target, withItemAt: staged)
        } catch {
            try? fm.removeItem(at: staged)
            if let made { try? fm.removeItem(at: made) }
            throw error
        }
        prune(target)
    }

    /// When a backup was made, read from its name; nil for a name `backup` didn't write.
    public static func date(of backup: URL) -> Date? {
        let parts = backup.lastPathComponent.components(separatedBy: ".")
        guard let bak = parts.lastIndex(of: "bak"), bak > 0 else { return nil }
        return date(fromStamp: parts[bak - 1])
    }

    /// `yyyyMMdd-HHmmssZ` is UTC (#32); `yyyyMMdd-HHmmss`, from earlier versions, is local
    /// time.
    private static func date(fromStamp text: String) -> Date? {
        let stamp = Array(text)
        let utc = stamp.count == 16 && stamp[15] == "Z"
        guard stamp.count == 15 || utc, stamp[8] == "-" else { return nil }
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
        var calendar = Calendar(identifier: .gregorian)
        if utc, let zone = TimeZone(identifier: "UTC") { calendar.timeZone = zone }
        return calendar.date(from: c)
    }

    /// The file name a backup's name starts with. A name too long to take the stamp within
    /// 255 bytes is cut on a character boundary and given a short hash of the whole name,
    /// so its backups can still be made and found (#37).
    static func baseName(_ name: String) -> String {
        let limit = 255 - ".yyyyMMdd-HHmmssZ.bak.99".utf8.count
        guard name.utf8.count > limit else { return name }
        var hash: UInt32 = 2_166_136_261 // FNV-1a: stable across launches, unlike Hasher
        for byte in name.utf8 {
            hash = (hash ^ UInt32(byte)) &* 16_777_619
        }
        let tag = "~" + String(format: "%08x", hash)
        var cut = ""
        for character in name {
            guard cut.utf8.count + String(character).utf8.count + tag.utf8.count <= limit
            else { break }
            cut.append(character)
        }
        return cut + tag
    }

    /// The folder holding `source`'s backups: its own folder's path mirrored under `root`.
    private func folder(for source: URL) -> URL {
        let relativeDir = String(source.deletingLastPathComponent().path.drop { $0 == "/" })
        return root.appendingPathComponent(relativeDir, isDirectory: true)
    }

    /// Compact timestamp in UTC (yyyyMMdd-HHmmssZ), so it never goes back when the clock
    /// changes for daylight saving or a new time zone (#32). Built without DateFormatter so
    /// the type stays trivially Sendable.
    private static func stamp(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        if let zone = TimeZone(identifier: "UTC") { calendar.timeZone = zone }
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(
            format: "%04d%02d%02d-%02d%02d%02dZ",
            c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0
        )
    }
}

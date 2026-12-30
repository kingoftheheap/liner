import Foundation

/// A proposed rename: where a file is now and where the pattern would move it.
public struct RenameProposal: Sendable, Equatable, Identifiable {
    public var id: URL {
        source
    }

    public let source: URL
    public let destination: URL
    /// Why the file can't be renamed under this pattern (it then stays where it is).
    public let problem: String?
    /// The problem is a name longer than macOS allows (#65).
    public let nameTooLong: Bool

    public init(source: URL, destination: URL, problem: String? = nil, nameTooLong: Bool = false) {
        self.source = source
        self.destination = destination
        self.problem = problem
        self.nameTooLong = nameTooLong
    }

    /// True when the rename would actually move/rename the file.
    public var changes: Bool {
        source.standardizedFileURL != destination.standardizedFileURL
    }

    public var sourceName: String {
        source.lastPathComponent
    }

    /// Destination shown relative to the source's folder (includes any subfolders).
    public var destinationName: String {
        let base = source.deletingLastPathComponent().standardizedFileURL.path
        let dest = destination.standardizedFileURL.path
        if dest.hasPrefix(base + "/") {
            return String(dest.dropFirst(base.count + 1))
        }
        return destination.lastPathComponent
    }
}

/// Builds preview proposals for renaming tracks under a pattern (REN-03). Each
/// destination is rooted at the file's own folder; pattern folders become
/// subfolders (REN-02). Collisions — within the batch and against existing files —
/// are resolved with a numeric suffix (REN-04).
public enum RenamePlanner {
    /// Widest zero-pad width a track number can request.
    static let maxTrackWidth = 4

    /// Zero-pad width for track numbers: at least 2, or the digit count of the
    /// largest numeric track (the part before any `/`). The count comes from the
    /// number's value (so leading zeros ("001") don't widen it), capped at `maxTrackWidth`. `plan`
    /// calls this
    /// separately for each source folder, so pass the tracks of one folder.
    public static func trackWidth(for tracks: [LoadedTrack]) -> Int {
        var width = 2
        for track in tracks {
            guard let raw = track.tags.first(TagKey.track) else { continue }
            let number = (raw.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
                .first.map(String.init) ?? raw)
                .trimmingCharacters(in: .whitespaces)
            if !number.isEmpty, number.allSatisfy(\.isASCII), number.allSatisfy(\.isNumber) {
                let significant = number.drop(while: { $0 == "0" }).count
                // Values wider than maxTrackWidth are junk, not track numbers: they must not
                // widen every other file's name (they render as-is).
                if significant <= maxTrackWidth {
                    width = max(width, significant)
                }
            }
        }
        return width
    }

    /// The longest file or folder name macOS allows, in UTF-16 units.
    public static let maxNameLength = 255

    /// A name's length as the file system counts it: UTF-16 units of the decomposed form.
    /// APFS and HFS+ both allow 255 units, not 255 bytes: 255 "あ" (765 bytes) fit, while
    /// 128 emoji or 128 decomposed "é" (256 units) don't (measured, #38). Names reach the
    /// file system decomposed, so that form is the one counted.
    static func nameLength(_ name: some StringProtocol) -> Int {
        String(name).decomposedStringWithCanonicalMapping.utf16.count
    }

    /// `name` cut at a whole character to fit `budget` units, without a trailing space or
    /// separator; unchanged when it already fits.
    static func truncated(_ name: String, toLength budget: Int) -> String {
        guard nameLength(name) > budget else { return name }
        var out = ""
        var used = 0
        for char in name {
            let size = nameLength(String(char))
            if used + size > budget {
                break
            }
            out.append(char)
            used += size
        }
        let trailing = Set(" -–—,;:")
        while let last = out.last, last.isWhitespace || trailing.contains(last) {
            out.removeLast()
        }
        return out
    }

    /// The patterns, from `pattern` with one token removed and then the presets, under
    /// which every track's name fits (#65). Offered when the current pattern doesn't.
    public static func patternsThatFit(_ tracks: [LoadedTrack],
                                       instead pattern: RenamePattern) -> [String]
    {
        var seen: Set<String> = [pattern.pattern]
        return (pattern.withEachTokenRemoved + RenamePattern.presets.map(\.pattern))
            .filter { candidate in
                guard seen.insert(candidate).inserted,
                      RenamePattern(candidate).hasToken else { return false }
                return !plan(tracks, pattern: RenamePattern(candidate))
                    .contains(where: \.nameTooLong)
            }
    }

    /// `relative` with each component fitted to `maxNameLength` (the last one together with
    /// `ext`), or, without `shorten`, the length of the longest component that is over.
    private static func fitted(_ relative: String, ext: String,
                               shorten: Bool) -> (path: String, overBy: Int?)
    {
        let extLength = ext.isEmpty ? 0 : nameLength(ext) + 1
        var parts = relative.split(separator: "/").map(String.init)
        var longest: Int?
        for index in parts.indices {
            let extra = index == parts.count - 1 ? extLength : 0
            let size = nameLength(parts[index]) + extra
            guard size > maxNameLength else { continue }
            if shorten {
                parts[index] = truncated(parts[index], toLength: maxNameLength - extra)
            } else {
                longest = max(longest ?? 0, size)
            }
        }
        return (parts.joined(separator: "/"), longest)
    }

    public static func plan(
        _ tracks: [LoadedTrack],
        pattern: RenamePattern,
        shortenLongNames: Bool = false
    ) -> [RenameProposal] {
        plan(tracks, shortenLongNames: shortenLongNames) { track, width in
            pattern.render(tags: track.tags, trackWidth: width)
        }
    }

    /// Plans renames to new names that keep each file's extension and folder (QA-01): the
    /// name without extension goes through `transform`. Characters macOS can't have in a
    /// name, including `/`, become `_`, so no folders are created.
    public static func plan(
        _ tracks: [LoadedTrack],
        renamingStems transform: (String) -> String
    ) -> [RenameProposal] {
        plan(tracks) { track, _ in
            sanitizeFilename(transform(track.url.deletingPathExtension().lastPathComponent))
        }
    }

    /// Plans renames where `name` gives each file's new relative path without extension
    /// (given the folder's track-number width); `/` in it makes subfolders.
    public static func plan(
        _ tracks: [LoadedTrack],
        shortenLongNames: Bool = false,
        name: (LoadedTrack, Int) -> String
    ) -> [RenameProposal] {
        let fm = FileManager.default
        var widths: [String: Int] = [:]
        for (folder, group) in Dictionary(
            grouping: tracks,
            by: { $0.url.deletingLastPathComponent().standardizedFileURL.path }
        ) {
            widths[folder] = trackWidth(for: group)
        }

        // Render each destination once; collisions are resolved below.
        let wanted: [Wanted] = tracks.map { track in
            let directory = track.url.deletingLastPathComponent()
            let ext = track.url.pathExtension
            let width = widths[directory.standardizedFileURL.path] ?? 2
            let rendered = name(track, width)
            let cleaned = cleanComponents(rendered)
            let (relative, tooLong) = fitted(
                cleaned.isEmpty ? track.url.deletingPathExtension().lastPathComponent : cleaned,
                ext: ext, shorten: shortenLongNames
            )

            var destination = directory.appendingPathComponent(relative)
            if !ext.isEmpty {
                destination = destination.appendingPathExtension(ext)
            }
            let problem = tooLong.map { "name too long (\($0) of \(maxNameLength) characters)" }
                ?? folderClash(destination, under: directory, fm: fm).map {
                    "a file named “\($0)” already exists where the folder would go"
                }
                ?? FileSafety.firstLinkedFolder(below: directory, toward: destination).map {
                    "the folder “\($0.lastPathComponent)” is a symbolic link; Liner won't move files through links"
                }
            return Wanted(
                source: track.url.standardizedFileURL, destination: destination, ext: ext,
                problem: problem, nameTooLong: tooLong != nil
            )
        }

        // A batch member's current name is free for another member only if that member
        // moves away (swaps and chains; the executor steps it aside first). Start from
        // the members known to stay, and re-plan if resolving keeps another one in place.
        let sourceKeys = Set(wanted.map { collisionKey($0.source.path) })
        var staying = Set(wanted.filter {
            $0.problem != nil
                || isSameFile($0.destination.standardizedFileURL.path, $0.source.path, fm: fm)
        }.map { collisionKey($0.source.path) })
        while true {
            let proposals = resolveAll(wanted, vacating: sourceKeys.subtracting(staying), fm: fm)
            let nowStaying = Set(proposals.filter { !$0.changes }
                .map { collisionKey($0.source.path) })
            if nowStaying.isSubset(of: staying) {
                return proposals
            }
            staying.formUnion(nowStaying)
        }
    }

    private struct Wanted {
        let source: URL
        let destination: URL
        let ext: String
        let problem: String?
        let nameTooLong: Bool
    }

    private static func resolveAll(
        _ wanted: [Wanted],
        vacating: Set<String>,
        fm: FileManager
    ) -> [RenameProposal] {
        var claimed = Set<String>()
        return wanted.map { item in
            if let problem = item.problem {
                return RenameProposal(
                    source: item.source, destination: item.source, problem: problem,
                    nameTooLong: item.nameTooLong
                )
            }
            let destination = resolve(
                item.destination, ext: item.ext, source: item.source,
                claimed: &claimed, vacating: vacating, fm: fm
            )
            return RenameProposal(source: item.source, destination: destination.standardizedFileURL)
        }
    }

    /// The name of an existing regular file sitting where one of the destination's
    /// pattern folders (below `directory`) would have to be created, if any.
    private static func folderClash(_ destination: URL, under directory: URL,
                                    fm: FileManager) -> String?
    {
        let root = directory.standardizedFileURL.path
        var folder = destination.deletingLastPathComponent().standardizedFileURL
        while folder.path.hasPrefix(root + "/") {
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: folder.path, isDirectory: &isDirectory),
               !isDirectory.boolValue
            {
                return folder.lastPathComponent
            }
            folder = folder.deletingLastPathComponent()
        }
        return nil
    }

    /// Strips leading dots, whitespace and invisible characters from each `/`-separated
    /// component (a leading dot makes a hidden file or folder) and drops components that
    /// end up empty, so a name of only invisible characters falls back to the original.
    private static func cleanComponents(_ rendered: String) -> String {
        rendered.split(separator: "/", omittingEmptySubsequences: true)
            .map { $0.drop(while: { $0 == "." || isBlank($0) }) }
            .filter { !$0.allSatisfy(isBlank) }
            .joined(separator: "/")
    }

    /// Whitespace, or a character that renders as nothing (zero-width space/joiners,
    /// word joiner, byte-order mark).
    private static func isBlank(_ char: Character) -> Bool {
        char.isWhitespace || char.unicodeScalars.allSatisfy {
            $0.properties.isWhitespace || [0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF]
                .contains($0.value)
        }
    }

    /// Names that APFS (case-insensitive, normalization-insensitive) treats as one.
    static func collisionKey(_ path: String) -> String {
        path.precomposedStringWithCanonicalMapping.lowercased()
    }

    /// True when both paths are the same object on disk, regardless of spelling.
    static func isSameFile(_ a: String, _ b: String, fm: FileManager = .default) -> Bool {
        if a == b {
            return true
        }
        guard collisionKey(a) == collisionKey(b),
              let x = try? fm.attributesOfItem(atPath: a),
              let y = try? fm.attributesOfItem(atPath: b),
              let xi = x[.systemFileNumber] as? UInt64, let yi = y[.systemFileNumber] as? UInt64,
              let xd = x[.systemNumber] as? UInt64, let yd = y[.systemNumber] as? UInt64
        else { return false }
        return xi == yi && xd == yd
    }

    private static func resolve(
        _ desired: URL,
        ext: String,
        source: URL,
        claimed: inout Set<String>,
        vacating: Set<String>,
        fm: FileManager
    ) -> URL {
        func isFree(_ url: URL) -> Bool {
            let path = url.standardizedFileURL.path
            let key = collisionKey(path)
            if claimed.contains(key) {
                return false
            }
            // The source keeping its own name (or only changing its case/normalization) is
            // fine, and so is a batch member's name that it moves away from; another
            // existing file is not.
            if fm.fileExists(atPath: path), !vacating.contains(key),
               !isSameFile(path, source.standardizedFileURL.path, fm: fm)
            {
                return false
            }
            return true
        }

        if isFree(desired) {
            claimed.insert(collisionKey(desired.standardizedFileURL.path))
            return desired
        }
        // The suffix goes before the source's real extension, never inside the rendered
        // name ("Dr. Who" -> "Dr. Who (1)" for a file without an extension).
        let dir = desired.deletingLastPathComponent()
        let stem = ext.isEmpty ? desired.lastPathComponent : desired.deletingPathExtension()
            .lastPathComponent
        let extLength = ext.isEmpty ? 0 : nameLength(ext) + 1
        var n = 1
        while true {
            // A name at the length limit gives up characters so the suffix still fits.
            let suffix = " (\(n))"
            let base = truncated(stem, toLength: maxNameLength - extLength - nameLength(suffix))
            var candidate = dir.appendingPathComponent(base + suffix)
            if !ext.isEmpty {
                candidate = candidate.appendingPathExtension(ext)
            }
            if isFree(candidate) {
                claimed.insert(collisionKey(candidate.standardizedFileURL.path))
                return candidate
            }
            n += 1
        }
    }
}

/// Executes renames: backs up each original first (if a store is given), creates any
/// intermediate folders, then moves the file.
///
/// A batch runs in two phases when a destination is a batch member's current name:
/// another member's (a swap or chain) or its own (a case/normalization-only rename,
/// which a direct move on APFS can no-op or fail). Every original is backed up before
/// anything moves; such files first step aside to a unique temporary name in their own
/// folder, then everything moves to its final name.
public enum RenameExecutor {
    /// A file a batch couldn't rename, and why.
    public struct Failure: Sendable {
        public let source: URL
        public let error: any Error
    }

    /// What a batch did: each moved file's old (standardized) URL mapped to its new
    /// one, plus the files that failed.
    public struct BatchResult: Sendable {
        public var moved: [URL: URL] = [:]
        public var failures: [Failure] = []
    }

    /// A file that stepped aside to a temporary name, couldn't reach its destination,
    /// and couldn't be put back either: it is left at `temporary`.
    public struct LeftAtTemporaryName: LocalizedError {
        public let temporary: URL
        public let destination: URL
        public let reason: String

        public var errorDescription: String? {
            "it couldn't be moved to “\(destination.lastPathComponent)” (\(reason)) "
                + "and was left at \(temporary.path)"
        }
    }

    public static func execute(_ proposals: [RenameProposal], backup: BackupStore?) -> BatchResult {
        let fm = FileManager.default
        var result = BatchResult()
        func fail(_ proposal: RenameProposal, _ error: any Error) {
            result.failures.append(Failure(source: proposal.source, error: error))
        }

        // Back up every original before anything moves; refuse links (NFR-06).
        var ready: [RenameProposal] = []
        // Each source's backups, listed before anything moves, to move along with it.
        var backupsOf: [URL: [URL]] = [:]
        // The backup this rename made of each source. Older ones are pruned only once the
        // file has moved, and this one is removed if it stays put, so a failed rename
        // leaves the backup history as it was (#95).
        var madeBackup: [URL: URL] = [:]
        func undoBackup(_ proposal: RenameProposal) {
            if let made = madeBackup[proposal.source] { try? fm.removeItem(at: made) }
        }
        for proposal in proposals where proposal.changes {
            do {
                try FileSafety.assertNotSymlink(proposal.source)
                if let backup {
                    madeBackup[proposal.source] = try backup.backup(proposal.source, prune: false)
                }
                backupsOf[proposal.source] = backup?.backups(for: proposal.source)
                ready.append(proposal)
            } catch { fail(proposal, error) }
        }

        // Phase 1: files whose current name is a destination step aside.
        let destinationKeys = Set(ready.map {
            RenamePlanner.collisionKey($0.destination.standardizedFileURL.path)
        })
        var temporary: [URL: URL] = [:]
        var moving: [RenameProposal] = []
        for proposal in ready {
            let sourceKey = RenamePlanner.collisionKey(proposal.source.standardizedFileURL.path)
            guard destinationKeys.contains(sourceKey) else {
                moving.append(proposal)
                continue
            }
            let temp = temporaryURL(for: proposal.source)
            do {
                try fm.moveItem(at: proposal.source, to: temp)
                temporary[proposal.source] = temp
                moving.append(proposal)
            } catch {
                undoBackup(proposal)
                fail(proposal, error)
            }
        }

        // Phase 2: everything moves to its final name. moveItem never overwrites, so a
        // destination still held by a file that couldn't step aside fails safely.
        for proposal in moving {
            let temp = temporary[proposal.source]
            do {
                // Checked again here: a link may have appeared since the preview (#25).
                try FileSafety.assertNoLinkedFolder(
                    below: proposal.source.deletingLastPathComponent(), toward: proposal.destination
                )
                try fm.createDirectory(
                    at: proposal.destination.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try fm.moveItem(at: temp ?? proposal.source, to: proposal.destination)
                result.moved[proposal.source.standardizedFileURL] = proposal.destination
                // The file's backups follow it, so Restore still lists them (#45).
                if let backup, let backups = backupsOf[proposal.source] {
                    backup.moveBackups(backups, to: proposal.destination)
                    backup.prune(proposal.destination)
                }
            } catch {
                guard let temp else {
                    undoBackup(proposal)
                    fail(proposal, error)
                    continue
                }
                if (try? fm.moveItem(at: temp, to: proposal.source)) != nil {
                    undoBackup(proposal)
                    fail(proposal, error)
                } else {
                    // Left at a temporary name: its backup is kept.
                    // The file now lives at `temp`; report that so callers reload it there.
                    result.moved[proposal.source.standardizedFileURL] = temp
                    fail(proposal, LeftAtTemporaryName(
                        temporary: temp,
                        destination: proposal.destination,
                        reason: error.localizedDescription
                    ))
                }
            }
        }
        return result
    }

    /// A unique, visible (not dot-prefixed) temporary name next to `source`, keeping its
    /// extension so a file left there is still recognisable.
    private static func temporaryURL(for source: URL) -> URL {
        let ext = source.pathExtension
        let name = "liner-rename-\(UUID().uuidString)" + (ext.isEmpty ? "" : ".\(ext)")
        return source.deletingLastPathComponent().appendingPathComponent(name)
    }
}

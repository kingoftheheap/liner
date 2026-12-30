import Foundation

/// Finds supported audio files in folders (LIB-01) and expands Finder drops
/// (LIB-02) into a flat, de-duplicated, path-sorted file list. Pure filesystem
/// traversal — no tag reading happens here.
public enum AudioLibraryScanner {
    /// Supported audio files under `directory`. With `recursive` false, only the
    /// directory's immediate children are considered. Hidden files are skipped.
    public static func scan(directory: URL, recursive: Bool = true) -> [URL] {
        let fm = FileManager.default
        var found: [URL] = []
        if recursive {
            let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles]
            guard let enumerator = fm.enumerator(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: options
            ) else { return [] }
            for case let url as URL in enumerator where SupportedFormats.isSupported(url: url) {
                found.append(url)
            }
        } else {
            guard let items = try? fm.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { return [] }
            found = items.filter { SupportedFormats.isSupported(url: $0) }
        }
        return sortedUnique(found)
    }

    /// Expands a mixed list of file and folder URLs (e.g. a drag-and-drop) into the
    /// supported audio files they contain.
    public static func expand(_ urls: [URL], recursive: Bool = true) -> [URL] {
        let fm = FileManager.default
        var found: [URL] = []
        for url in urls {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue {
                found.append(contentsOf: scan(directory: url, recursive: recursive))
            } else if SupportedFormats.isSupported(url: url) {
                found.append(url)
            }
        }
        return sortedUnique(found)
    }

    /// True when `urls` (files and/or folders) hold at least one supported audio file.
    /// Stops at the first one found, so a large dropped folder is not walked in full.
    public static func containsSupportedAudio(_ urls: [URL], recursive: Bool = true) -> Bool {
        let fm = FileManager.default
        for url in urls {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            if !isDirectory.boolValue {
                if SupportedFormats.isSupported(url: url) {
                    return true
                }
                continue
            }
            let options: FileManager.DirectoryEnumerationOptions = recursive
                ? [.skipsHiddenFiles]
                : [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
            guard let enumerator = fm.enumerator(
                at: url, includingPropertiesForKeys: nil, options: options
            ) else { continue }
            for case let item as URL in enumerator where SupportedFormats.isSupported(url: item) {
                return true
            }
        }
        return false
    }

    private static func sortedUnique(_ urls: [URL]) -> [URL] {
        // Canonicalize the folder first: FileManager's enumerator resolves symlinks (e.g.
        // the macOS temp dir /var -> /private/var) while caller-built URLs may not, so the
        // same file can otherwise appear under two path spellings. Only the folder: a
        // symlinked file must stay a link, so saving and renaming refuse it (NFR-06, #89).
        var seen = Set<String>()
        var result: [URL] = []
        let canonical = urls.map {
            $0.deletingLastPathComponent().resolvingSymlinksInPath()
                .appendingPathComponent($0.lastPathComponent)
        }
        for url in canonical.sorted(by: finderOrder) where seen.insert(url.path).inserted {
            result.append(url)
        }
        return result
    }

    /// Finder's order (#93): path components compared one by one with
    /// `localizedStandardCompare`, so numbers sort by value (Chapter 2 before
    /// Chapter 10) and case doesn't split the list. Names Finder counts as equal
    /// fall back to byte order, so the order is always the same.
    private static func finderOrder(_ a: URL, _ b: URL) -> Bool {
        for (left, right) in zip(a.pathComponents, b.pathComponents) where left != right {
            switch left.localizedStandardCompare(right) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame: return left < right
            }
        }
        return a.pathComponents.count < b.pathComponents.count
    }
}

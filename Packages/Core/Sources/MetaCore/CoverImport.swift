import Foundation

/// Where a Saved Edit's Import Cover action reads from, and how (AG-02, #39). Saved Edits
/// files can come from other people (AG-05), so the file name they carry is untrusted: it
/// must name a file in the audio file's own folder, and only a regular image-sized file is
/// read. Otherwise "../../dev/zero" could exhaust memory, and a name reaching into another
/// folder could copy a private picture into the user's audio files.
public enum CoverImport {
    /// Larger than any real cover; a file over this is skipped, not read.
    public static let maxBytes = 20 * 1024 * 1024

    /// `filename` in `audioFile`'s folder, or nil when it isn't a plain file name: empty,
    /// "." or "..", or containing "/" or a NUL.
    public static func location(of filename: String, nextTo audioFile: URL) -> URL? {
        guard !filename.isEmpty, filename != ".", filename != "..",
              !filename.contains("/"), !filename.contains("\0")
        else { return nil }
        return audioFile.deletingLastPathComponent().appendingPathComponent(filename)
    }

    /// The file's bytes when it is a regular file (not a link, folder or device) of at most
    /// `maxBytes`; nil otherwise or when it can't be read.
    public static func read(_ url: URL, maxBytes: Int = maxBytes) -> Data? {
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]
        guard let values = try? url.resourceValues(forKeys: keys),
              values.isSymbolicLink == false, values.isRegularFile == true,
              let size = values.fileSize, size <= maxBytes,
              let handle = try? FileHandle(forReadingFrom: url)
        else { return nil }
        defer { try? handle.close() }
        // Read one byte past the limit, so a file that grew after the check is refused too.
        guard let data = try? handle.read(upToCount: maxBytes + 1), data.count <= maxBytes
        else { return nil }
        return data
    }
}

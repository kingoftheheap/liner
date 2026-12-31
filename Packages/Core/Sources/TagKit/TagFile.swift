import Foundation
import MetaCore
import TagKitC

/// Swift-safe handle to one audio file's tags, wrapping the TagKitC C facade.
///
/// Keys are TagLib's standardized uppercase property names (`TITLE`, `ARTIST`,
/// `ALBUM`, `DATE`, `TRACKNUMBER`, `GENRE`, ...). The facade upper-cases keys, so
/// callers may pass any case. All engine I/O is intended to run behind the
/// `TagStore` actor (NFR-01); this class is the per-file primitive that actor owns.
///
/// `save()` writes in place. For user files, prefer ``TagWriter/update(path:_:)``,
/// which never mutates the original destructively (NFR-02).
public final class TagFile {
    private let handle: OpaquePointer

    private init(handle: OpaquePointer) {
        self.handle = handle
    }

    /// Opens a file for tag access. Returns nil if it cannot be read or parsed.
    public static func open(path: String) -> TagFile? {
        guard let handle = path.withCString({ tk_open($0) }) else { return nil }
        return TagFile(handle: handle)
    }

    deinit {
        tk_close(handle)
    }

    /// Audio length in milliseconds, or nil when the file has no readable audio properties
    /// (a zero or negative length is treated as unreadable).
    public var durationMs: Int? {
        let ms = tk_duration_ms(handle)
        return ms <= 0 ? nil : Int(ms)
    }

    // MARK: Text properties

    /// All values for `key` (multi-valued fields return more than one). Empty if absent.
    public func values(forKey key: String) -> [String] {
        var count = 0
        guard let arr = key.withCString({ tk_property(handle, $0, &count) }) else { return [] }
        defer { tk_free_strings(arr, count) }
        return Self.stringArray(arr, count)
    }

    /// Keys set with values that this file's format can't store, in the order tried (#33).
    public private(set) var rejectedKeys: [String] = []

    /// Replaces all values for `key`. Passing an empty array removes the field. A key the
    /// format can't store is not set and is added to `rejectedKeys`.
    public func setValues(_ values: [String], forKey key: String) {
        let stored = key.withCString { k in
            Self.withCStringArray(values) { ptr, count in
                tk_set_property(handle, k, ptr, count)
            }
        }
        if !stored { rejectedKeys.append(TagKey.normalized(key)) }
    }

    /// Every property key present on the file.
    public func allKeys() -> [String] {
        var count = 0
        guard let arr = tk_all_keys(handle, &count) else { return [] }
        defer { tk_free_strings(arr, count) }
        return Self.stringArray(arr, count)
    }

    // MARK: Cover art (ART-01)

    /// The first embedded picture and its MIME type, or nil if there is none.
    public func cover() -> (data: Data, mimeType: String)? {
        var len = 0
        var mime: UnsafeMutablePointer<CChar>?
        guard let buf = tk_cover(handle, &len, &mime) else { return nil }
        defer {
            tk_free_bytes(buf)
            if let mime { tk_free_string(mime) }
        }
        let data = Data(bytes: buf, count: len)
        let mimeType = mime.flatMap { String(validatingCString: $0) } ?? ""
        return (data, mimeType)
    }

    /// Sets the cover art, replacing any existing pictures.
    @discardableResult
    public func setCover(_ data: Data, mimeType: String) -> Bool {
        data.withUnsafeBytes { raw in
            mimeType.withCString { m in
                tk_set_cover(handle, raw.bindMemory(to: UInt8.self).baseAddress, data.count, m)
            }
        }
    }

    /// Removes all embedded pictures.
    @discardableResult
    public func removeCover() -> Bool {
        tk_remove_cover(handle)
    }

    // MARK: Persistence

    /// Writes pending changes to the file in place. Returns false on failure.
    /// Prefer ``TagWriter/update(path:_:)`` for crash-safe writes (NFR-02).
    @discardableResult
    public func save(id3: ID3SaveOptions = ID3SaveOptions()) -> Bool {
        tk_save(handle, Int32(id3.version.rawValue), id3.removeID3v1)
    }

    // MARK: C bridging helpers

    private static func stringArray(
        _ arr: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>,
        _ count: Int
    ) -> [String] {
        (0 ..< count).compactMap { arr[$0].map { String(cString: $0) } }
    }

    /// Builds a `const char *const *` from `[String]` valid for the closure's duration.
    private static func withCStringArray<R>(
        _ strings: [String],
        _ body: (UnsafePointer<UnsafePointer<CChar>?>?, Int) -> R
    ) -> R {
        let cStrings: [UnsafePointer<CChar>?] = strings.map { UnsafePointer(strdup($0)) }
        defer { cStrings.forEach { $0.map { free(UnsafeMutablePointer(mutating: $0)) } } }
        return cStrings.withUnsafeBufferPointer { body($0.baseAddress, strings.count) }
    }
}

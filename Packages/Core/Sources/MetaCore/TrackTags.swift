import Foundation

/// Standardized (uppercase) TagLib property keys for the common editable fields
/// (EDIT-05). Used by default columns and the tag panel.
public enum TagKey {
    public static let title = "TITLE"
    public static let artist = "ARTIST"
    public static let album = "ALBUM"
    public static let albumArtist = "ALBUMARTIST"
    public static let date = "DATE"
    public static let track = "TRACKNUMBER"
    public static let disc = "DISCNUMBER"
    public static let genre = "GENRE"
    public static let composer = "COMPOSER"
    public static let comment = "COMMENT"

    /// A field name as TagLib keys it: composed (NFC), with only a–z upper-cased, as
    /// TagLib's `String::upper` does. Swift's `uppercased()` also changes "ä", so a TXXX
    /// "Erzähler" (TagLib: "ERZäHLER") was looked up as "ERZÄHLER" and missed (#99).
    public static func normalized(_ key: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in key.precomposedStringWithCanonicalMapping.unicodeScalars {
            if ("a" ... "z").contains(scalar), let upper = Unicode.Scalar(scalar.value - 0x20) {
                scalars.append(upper)
            } else {
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }
}

/// An immutable, `Sendable` snapshot of one file's tags. Produced by the tag engine
/// off the main thread and handed to the UI; the UI never touches a live tag handle.
public struct TrackTags: Sendable, Equatable {
    /// Property key (`TagKey.normalized`) → values (multi-valued fields keep all values).
    public var fields: [String: [String]]

    public init(fields: [String: [String]] = [:]) {
        self.fields = fields
    }

    /// First value for `key` (case-insensitive), or nil if absent.
    public func first(_ key: String) -> String? {
        fields[TagKey.normalized(key)]?.first
    }

    /// All values for `key` (case-insensitive).
    public func all(_ key: String) -> [String] {
        fields[TagKey.normalized(key)] ?? []
    }

    /// Sets `key` to `values`; an empty array removes the field entirely (EDIT-06).
    public mutating func setValues(_ values: [String], forKey key: String) {
        let k = TagKey.normalized(key)
        if values.isEmpty {
            fields[k] = nil
        } else {
            fields[k] = values
        }
    }
}

/// One row in the file list: a file URL plus its tag snapshot and dirty state.
public struct LoadedTrack: Sendable, Identifiable, Equatable {
    public var id: URL {
        url
    }

    public let url: URL
    public var tags: TrackTags
    /// True when the in-memory tags differ from disk (set during editing, M3).
    public var isDirty: Bool

    /// Audio length in milliseconds from the file's audio properties; nil if unknown.
    public var durationMs: Int?

    public init(url: URL, tags: TrackTags, isDirty: Bool = false, durationMs: Int? = nil) {
        self.url = url
        self.tags = tags
        self.isDirty = isDirty
        self.durationMs = durationMs
    }

    public var fileName: String {
        url.lastPathComponent
    }

    /// A field's values as one editable string, separated by `MultiValue.separator`, with
    /// line breaks and other invisible characters shown as symbols (`VisibleText`, #52).
    public func display(_ key: String) -> String {
        VisibleText.shown(MultiValue.join(tags.all(key)))
    }
}

/// How a field's several values (TAG-07) are shown and typed in one text box: separated
/// by `\\`, Mp3tag's convention (#34). `/` and `;` occur in real names (AC/DC), `\\` doesn't.
public enum MultiValue {
    public static let separator = "\\\\"

    public static func join(_ values: [String]) -> String {
        values.joined(separator: separator)
    }

    /// The values typed in `text`. Without a separator the text is one value, kept as typed;
    /// with one, each part is trimmed and empty parts are dropped. Empty text is no values.
    public static func split(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        guard text.contains(separator) else { return [text] }
        return text.components(separatedBy: separator)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

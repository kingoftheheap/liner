import Foundation
import MetaCore

/// A user-configurable file-list column (CST-01), bound either to the filename or a
/// tag field. Codable so column layouts persist across launches (CST-03).
struct ColumnSpec: Identifiable, Equatable, Codable {
    enum Kind: String, Codable {
        case fileName
        case tag
    }

    /// Stable identifier. For tag columns this is the uppercase tag key.
    var id: String
    /// The English title stored with the layout (CST-03). Shown through `displayTitle`,
    /// which translates the built-in columns; never changed, so stored layouts still load.
    var title: String
    var kind: Kind
    var width: Double

    /// The text shown for `track` in this column.
    func value(for track: LoadedTrack) -> String {
        switch kind {
        case .fileName: track.fileName
        case .tag: track.display(id)
        }
    }

    /// Tag keys whose values are numbers. Their columns are right-aligned with
    /// monospaced digits so values line up (NFR-04).
    static let numericKeys: Set<String> = [
        TagKey.track, TagKey.disc, TagKey.date,
        "BPM", "TRACKTOTAL", "TOTALTRACKS", "DISCTOTAL", "TOTALDISCS",
    ]

    /// True for a tag column that holds numbers (Track, Disc, Year, ...).
    var isNumeric: Bool {
        kind == .tag && Self.numericKeys.contains(TagKey.normalized(id))
    }

    static let fileName = ColumnSpec(id: "fileName", title: "File", kind: .fileName, width: 260)

    static func tag(_ key: String, _ title: String, width: Double = 160) -> ColumnSpec {
        ColumnSpec(id: key, title: title, kind: .tag, width: width)
    }

    /// The columns shown on first launch.
    static let defaults: [ColumnSpec] = [
        .fileName,
        .tag(TagKey.title, "Title"),
        .tag(TagKey.artist, "Artist"),
        .tag(TagKey.album, "Album"),
        .tag(TagKey.track, "Track", width: 64),
    ]

    /// The header text: the translated name for a built-in column, else the stored title.
    var displayTitle: String {
        switch kind {
        case .fileName: String(localized: "File")
        case .tag: Self.label(forKey: id) ?? title
        }
    }

    /// A tag field offered in the "Columns" menu and the Tag Panel. `title` is the stored
    /// English name; `label` is what the user sees.
    struct Field {
        let key: String
        let title: String
        var label: String {
            ColumnSpec.label(forKey: key) ?? title
        }
    }

    /// Tag fields offered in the "Columns" menu (EDIT-05).
    static let candidates: [Field] = [
        Field(key: TagKey.title, title: "Title"),
        Field(key: TagKey.artist, title: "Artist"),
        Field(key: TagKey.album, title: "Album"),
        Field(key: TagKey.albumArtist, title: "Album Artist"),
        Field(key: TagKey.date, title: "Year"),
        Field(key: TagKey.track, title: "Track"),
        Field(key: TagKey.disc, title: "Disc"),
        Field(key: TagKey.genre, title: "Genre"),
        Field(key: TagKey.composer, title: "Composer"),
        Field(key: TagKey.comment, title: "Comment"),
    ]

    /// The name shown for any field: the built-in label, else the key in title case
    /// ("NARRATOR" → "Narrator").
    static func displayName(forKey key: String) -> String {
        label(forKey: key) ?? key.capitalized
    }

    /// The user-visible name of a built-in tag field, or nil for any other key.
    static func label(forKey key: String) -> String? {
        switch TagKey.normalized(key) {
        case TagKey.title: String(localized: "Title")
        case TagKey.artist: String(localized: "Artist")
        case TagKey.album: String(localized: "Album")
        case TagKey.albumArtist: String(localized: "Album Artist")
        case TagKey.date: String(localized: "Year")
        case TagKey.track: String(localized: "Track")
        case TagKey.disc: String(localized: "Disc")
        case TagKey.genre: String(localized: "Genre")
        case TagKey.composer: String(localized: "Composer")
        case TagKey.comment: String(localized: "Comment")
        default: nil
        }
    }
}

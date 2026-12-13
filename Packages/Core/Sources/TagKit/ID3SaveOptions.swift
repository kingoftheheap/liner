/// How a save writes ID3 tags (TAG-06, #103). MP3, WAV and AIFF carry ID3v2; only MP3 has
/// ID3v1. The defaults keep each file as it is.
public struct ID3SaveOptions: Sendable, Equatable {
    /// The ID3v2 version to write. Raw values are stored in settings.
    public enum Version: Int, Sendable, CaseIterable {
        /// Each file's own version; ID3v2.4 for a file without an ID3v2 tag.
        case keep = 0
        case v23 = 3
        case v24 = 4
    }

    public var version: Version
    /// Drop an MP3's ID3v1 tag. Otherwise an existing one is kept and updated, and none
    /// is added.
    public var removeID3v1: Bool

    public init(version: Version = .keep, removeID3v1: Bool = false) {
        self.version = version
        self.removeID3v1 = removeID3v1
    }
}

import Foundation

/// The audio container/codec file extensions Liner reads and writes (FMT-01).
/// Used as an allowlist when scanning folders, so non-audio files are ignored and
/// only known types are ever handed to the tag engine.
public enum SupportedFormats {
    public static let extensions: Set<String> = [
        "mp3", "mp4", "m4a", "m4b", "m4v", "mka", "mkv",
        "flac", "ogg", "opus", "aif", "aiff", "dsf", "mpc",
        "wv", "wav", "webm",
    ]

    /// True if `url`'s extension is a supported audio type (case-insensitive).
    public static func isSupported(url: URL) -> Bool {
        extensions.contains(url.pathExtension.lowercased())
    }
}

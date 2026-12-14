// Filename helpers for tag→filename rename (REN). Pure and portable.

import Foundation

/// Characters that are illegal or unsafe in macOS / cross-platform filenames.
/// `/` and `:` are both path-significant on macOS; the rest are reserved on common
/// filesystems we may write to over a network share.
private let illegalFilenameCharacters: Set<Character> = [
    "/", "\\", ":", "*", "?", "\"", "<", ">", "|", "\0",
]

/// Replaces illegal filesystem characters so a rendered rename pattern (REN-04)
/// never produces an unwritable path. Collapses leading/trailing whitespace that
/// would otherwise be silently trimmed (or rejected) by the filesystem.
///
/// Control characters from tag values (#43) are kept out too: a line break or tab (from a
/// multi-line Comment, say) becomes a space, and other control characters and the
/// invisible text-direction marks are removed. A right-to-left override could otherwise
/// make "song‮3pm.exe" display as "songexe.mp3", and line breaks break scripts and
/// network shares.
public func sanitizeFilename(_ raw: String, replacement: Character = "_") -> String {
    var scalars = String.UnicodeScalarView()
    for scalar in raw.unicodeScalars {
        if scalar == "\n" || scalar == "\r" || scalar == "\t" {
            scalars.append(" ")
        } else if scalar.properties.generalCategory == .control || directionMarks.contains(scalar) {
            continue
        } else {
            scalars.append(scalar)
        }
    }
    let mapped = String(scalars).map { illegalFilenameCharacters.contains($0) ? replacement : $0 }
    return String(mapped).trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Invisible marks that change how surrounding text is displayed: LRM/RLM/ALM, the
/// embeddings and overrides (U+202A–U+202E) and the isolates (U+2066–U+2069).
private let directionMarks: Set<Unicode.Scalar> = Set(
    [0x200E, 0x200F, 0x061C, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2066, 0x2067, 0x2068, 0x2069]
        .compactMap(Unicode.Scalar.init)
)

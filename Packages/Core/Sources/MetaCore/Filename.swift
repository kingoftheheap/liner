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
public func sanitizeFilename(_ raw: String, replacement: Character = "_") -> String {
    let mapped = raw.map { illegalFilenameCharacters.contains($0) ? replacement : $0 }
    return String(mapped).trimmingCharacters(in: .whitespacesAndNewlines)
}

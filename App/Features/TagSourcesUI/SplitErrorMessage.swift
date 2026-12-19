import AudioSplit
import Foundation

/// User-facing text for a split that was refused or failed (SPL-04).
enum SplitErrorMessage {
    static func text(for error: Error) -> String {
        switch error {
        case SplitRefusal.unsavedEdits:
            String(localized: "Save or undo your changes first.")
        case SplitRefusal.orderUnclear:
            String(
                localized: "Track tags and file names give different orders. Correct the Track tags first."
            )
        case let SplitError.unreadable(name):
            String(localized: "“\(name)” couldn't be read.")
        case let SplitError.unsupportedFormat(name):
            String(
                localized: "“\(name)” can't be split. Only MP3 and AAC (M4A, M4B) files can."
            )
        case SplitError.mixedFormats:
            String(localized: "The files differ in format, sample rate or channels.")
        case let SplitError.lengthMismatch(difference) where difference > 0:
            String(
                localized: "These files are \(clock(Double(difference) / 1000)) longer than the chapter list. They may be a different edition."
            )
        case let SplitError.lengthMismatch(difference):
            String(
                localized: "These files are \(clock(Double(-difference) / 1000)) shorter than the chapter list. They may be a different edition, or a file may be missing."
            )
        case SplitError.noChapterLengths:
            String(localized: "The chapter list can't be used: its lengths are missing or wrong.")
        case let SplitError.sourceChanged(name):
            String(localized: "“\(name)” changed since the preview. Go back and try again.")
        case SplitError.notEnoughSpace:
            String(localized: "There isn't enough free disk space for the new files.")
        case let SplitError.writeFailed(name):
            String(localized: "“\(name)” couldn't be written.")
        case let SplitError.checkFailed(name):
            String(localized: "“\(name)” didn't pass the check after writing. Nothing was kept.")
        default:
            String(localized: "The split couldn't be finished: \(LibraryModel.describe(error))")
        }
    }

    /// "4:12" or "1:04:12".
    static func clock(_ seconds: Double) -> String {
        let total = Int(seconds)
        let h = total / 3600, m = total % 3600 / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

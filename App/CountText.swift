import Foundation

/// Text that contains a count (NFR-04). Each string has plural variations in
/// `App/Resources/Localizable.xcstrings`, so "1 file" / "2 files" comes from the catalog
/// instead of a hand-built `n == 1 ? "" : "s"`. Kept in one place so tests can check
/// that the catalog's plural rules resolve inside the app bundle.
enum CountText {
    /// "1 file" / "2 files".
    static func files(_ n: Int) -> String {
        String(localized: "\(n) files")
    }

    /// Whole-list scope: "all 1 file" / "all 3 files".
    static func allFiles(_ n: Int) -> String {
        String(localized: "all \(n) files")
    }

    /// Scope with nothing selected and the filter on: "all 1 shown file" / "all 2 shown files".
    static func allShownFiles(_ n: Int) -> String {
        String(localized: "all \(n) shown files")
    }

    /// Selection scope: "1 selected file" / "2 selected files".
    static func selectedFiles(_ n: Int) -> String {
        String(localized: "\(n) selected files")
    }

    /// Alert header when some files could not be saved.
    static func couldNotSave(_ n: Int) -> String {
        String(localized: "Couldn't save \(n) files:")
    }

    /// Alert header when some files could not be renamed.
    static func couldNotRename(_ n: Int) -> String {
        String(localized: "Couldn't rename \(n) files:")
    }

    /// Saved Edits cover import that found no usable image for some files.
    static func couldNotImportCover(_ n: Int) -> String {
        String(
            localized: "Couldn't import a cover for \(n) files (the named file is missing or not a PNG/JPEG image)."
        )
    }

    /// Rename sheet's primary button: "Rename Files" when nothing changes, else
    /// "Rename 1 File" / "Rename 3 Files".
    static func renameButton(_ n: Int) -> String {
        n > 0 ? String(localized: "Rename \(n) Files") : String(localized: "Rename Files")
    }

    /// Whole-list run confirmation title: "Run on all 1 file?" / "Run on all 3 files?".
    static func runOnAllQuestion(_ n: Int) -> String {
        String(localized: "Run on all \(n) files?")
    }

    /// Whole-list run confirmation button: "Run on all 1 file" / "Run on all 3 files".
    static func runOnAllButton(_ n: Int) -> String {
        String(localized: "Run on all \(n) files")
    }

    /// Settings summary of custom and built-in sources.
    static func customSourceSummary(custom: Int, builtIn: Int) -> String {
        String(localized: "\(custom) custom sources defined, plus \(builtIn) built-in sources.")
    }

    /// Saved Edits import: "1 saved edit" / "2 saved edits".
    static func savedEdits(_ n: Int) -> String {
        String(localized: "\(n) saved edits")
    }

    static func backups(_ n: Int) -> String {
        String(localized: "\(n) backups")
    }

    /// Custom Sources window footer: "1 custom source." / "2 custom sources."
    static func customSources(_ n: Int) -> String {
        String(localized: "\(n) custom sources.")
    }

    /// Custom source tester: "1 candidate parsed." / "4 candidates parsed."
    static func candidatesParsed(_ n: Int) -> String {
        String(localized: "\(n) candidates parsed.")
    }

    /// Get Tags search result: how many of the open files its song list names,
    /// "Matches 11 of your 12 files".
    /// With `otherTracks`, the tracks it has that are none of the files (a deluxe edition's
    /// extras): "Matches 12 of your 12 files, plus 4 other tracks".
    static func matchesFiles(_ found: Int, of total: Int, otherTracks: Int = 0) -> String {
        if otherTracks > 0 {
            return String(
                localized: "Matches \(found) of your \(total) files, plus \(otherTracks) other tracks"
            )
        }
        return String(localized: "Matches \(found) of your \(total) files")
    }

    /// Get Tags preview: files whose title or name doesn't match the track they're paired with.
    static func titlesDontMatch(_ n: Int) -> String {
        String(
            localized: "\(n) files' titles or names don't match their tracks. Check the marked rows before you apply."
        )
    }

    /// Get Tags preview: files whose length doesn't fit their chapter.
    static func lengthsDontMatch(_ n: Int) -> String {
        String(
            localized: "\(n) files are a different length from their chapters. Check the marked rows before you apply."
        )
    }

    /// Get Tags preview: files matched by length while another file or chapter is almost as close.
    static func lengthsAmbiguous(_ n: Int) -> String {
        String(
            localized: "\(n) files have almost the same length as another file or chapter. Listen to them, then tick the ones whose chapter is right."
        )
    }

    /// Get Tags search result: "1 track" / "12 tracks".
    static func tracks(_ n: Int) -> String {
        String(localized: "\(n) tracks")
    }
}

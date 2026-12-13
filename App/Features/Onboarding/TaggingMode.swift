import Foundation

/// What the user mostly tags; picked once in the first-launch wizard (changeable in Settings).
enum TaggingMode: String, CaseIterable, Sendable {
    case audiobooks
    case music

    var displayName: String {
        switch self {
        case .audiobooks: String(localized: "Audiobooks")
        case .music: String(localized: "Music")
        }
    }

    /// Get Tags source selected when none has been remembered.
    var defaultSourceID: String {
        switch self {
        case .audiobooks: "audible"
        case .music: "musicbrainz"
        }
    }

    /// Rename sheet's starting pattern.
    var renamePattern: String {
        switch self {
        case .audiobooks: "%track%. %chaptertitle%"
        case .music: "%track%. %title%"
        }
    }

    /// The step's longer description, shown on hover.
    func guideHelp(_ step: GuideStep) -> String {
        switch (self, step) {
        case (.audiobooks,
              .getTags): String(
                localized: "Get Tags \u{2014} look up the book and check the chapter matches"
            )
        case (.music,
              .getTags): String(
                localized: "Get Tags \u{2014} look up the album and check the track matches"
            )
        case (_, .save): String(localized: "Save (\u{2318}S)")
        case (.audiobooks, .rename): String(localized: "Rename Files \u{2014} Audiobook preset")
        case (.music, .rename): String(localized: "Rename Files \u{2014} Track. Title preset")
        }
    }
}

/// The three steps of the guide bar shown after a folder opens.
enum GuideStep: Int, CaseIterable, Sendable {
    case getTags
    case save
    case rename

    /// The guide bar's step label: the name of the toolbar button the step points to.
    var label: String {
        switch self {
        case .getTags: String(localized: "Get Tags")
        case .save: String(localized: "Save")
        case .rename: String(localized: "Rename Files")
        }
    }
}

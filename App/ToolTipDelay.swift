import Foundation

/// How long the pointer must rest on a control before its tooltip shows (#116). macOS waits
/// about a second, so the tip on an icon-only button was often never seen. AppKit reads
/// `NSInitialToolTipDelay` (milliseconds) from the app's defaults; Apple doesn't document
/// it, so a later macOS may ignore it and simply keep its own delay.
enum ToolTipDelay {
    static let key = "NSInitialToolTipDelay"
    static let milliseconds = 300

    /// Registers the shorter delay as a default: a value set with `defaults write` wins.
    /// Call before any window opens.
    static func register(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [key: milliseconds])
    }
}

/// Tag Panel text that tests check.
enum TagPanelText {
    /// The ✕ button's tip: it empties the value, which Save removes from the files (#116).
    static func clearHelp(_ label: String) -> String {
        String(
            localized: "Empty \(label) in the selected files. Save then removes it from them. To take the field off this panel, right-click it."
        )
    }
}

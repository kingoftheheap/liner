import Foundation
import Testing
@testable import Liner

// #116: macOS waits about a second before showing a tooltip, so the tip on an icon-only
// button such as the Tag Panel's ✕ was often never seen.

/// The app shortens the wait when it starts (the tests run inside the app).
@Test func launchShortensTheToolTipDelay() {
    #expect(UserDefaults.standard.integer(forKey: "NSInitialToolTipDelay") == 300)
}

/// The shorter wait is only a default: a delay the user set with `defaults write` wins.
@Test func aToolTipDelayTheUserSetWins() throws {
    let name = "liner.tests.tooltip"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    defaults.set(1000, forKey: ToolTipDelay.key)
    ToolTipDelay.register(in: defaults)
    #expect(defaults.integer(forKey: ToolTipDelay.key) == 1000)

    defaults.removeObject(forKey: ToolTipDelay.key)
    #expect(defaults.integer(forKey: ToolTipDelay.key) == 300)
}

/// The ✕ tip says that Save removes the field, and how to take it off the panel instead.
@Test func clearButtonTipSaysWhatSaveDoes() {
    #expect(TagPanelText.clearHelp("Artist") ==
        "Empty Artist in the selected files. Save then removes it from them. To take the field off this panel, right-click it.")
}

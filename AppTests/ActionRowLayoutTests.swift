import AppKit
import MetaCore
import SwiftUI
import Testing
@testable import Liner

/// Every Saved Edits action row fits the editor column at the panel's minimum size.
/// The panel is at least 780 pt wide and the group list takes 220 pt; after the divider,
/// the editor's 12 pt padding on each side and the list's row insets and scroller, about
/// 500 pt are left. 480 leaves room for small differences between macOS versions.
@MainActor
@Test(arguments: Action.newActionTemplates)
func actionRowFitsSavedEditsPanel(_ action: Action) {
    let row = NSHostingView(rootView: ActionRow(
        action: .constant(action),
        onCommit: {},
        onRemove: {}
    ))
    #expect(row.fittingSize.width <= 480, "\(action.title) is \(row.fittingSize.width) pt wide")
}

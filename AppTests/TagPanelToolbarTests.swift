import AppKit
import Testing
@testable import Liner

// #64: the Tag Panel is a full-height inspector. Its toggle is declared inside the inspector,
// so macOS splits the toolbar at the panel's edge and the file list's buttons stay to its
// left, at any panel width, instead of being drawn over the panel. Checked by position, not
// item order: macOS 15 and later list the same toolbar items in different orders.

@MainActor private func libraryWindow() async throws -> NSWindow {
    for _ in 0 ..< 100 {
        if let window = LibraryWindowMarker.window, window.toolbar?.items.isEmpty == false {
            return window
        }
        try await Task.sleep(for: .milliseconds(100))
    }
    return try #require(LibraryWindowMarker.window)
}

/// Where the Tag Panel starts and where each on-screen toolbar item is, in window coordinates.
/// Items in the » overflow menu have no window and are left out.
@MainActor private func toolbarLayout(_ window: NSWindow) throws
    -> (panelStart: CGFloat, items: [(label: String, minX: CGFloat, maxX: CGFloat)])
{
    let items = try #require(window.toolbar?.items)
    let separator = try #require(items.lazy.compactMap { $0 as? NSTrackingSeparatorToolbarItem }
        .first)
    // The pane after the divider is the Tag Panel; the content pane can run under it.
    let panes = separator.splitView.arrangedSubviews
    let pane = try #require(panes.indices.contains(separator.dividerIndex + 1)
        ? panes[separator.dividerIndex + 1] : nil)
    let placed = items.compactMap { item -> (label: String, minX: CGFloat, maxX: CGFloat)? in
        guard let view = item.view, view.window != nil else { return nil }
        let frame = view.convert(view.bounds, to: nil)
        return (item.label, frame.minX, frame.maxX)
    }
    return (pane.convert(pane.bounds, to: nil).minX, placed)
}

@MainActor private func expectItemsClearThePanel(_ window: NSWindow, _ when: String) throws {
    let layout = try toolbarLayout(window)
    let described = "\(when): panel starts at x=\(layout.panelStart); items "
        + layout.items.map { "\($0.label.isEmpty ? "spacer" : $0.label) \($0.minX)–\($0.maxX)" }
        .joined(separator: ", ")
    let toggles = layout.items.filter { $0.label == "Tag Panel" }
    #expect(toggles.count == 1, "\(described)")
    #expect(toggles.allSatisfy { $0.minX >= layout.panelStart }, "\(described)")
    #expect(
        layout.items.filter { $0.label != "Tag Panel" }.allSatisfy { $0.maxX <= layout.panelStart },
        "\(described)"
    )
}

@MainActor @Test func fileListToolbarStaysLeftOfTheTagPanel() async throws {
    let window = try await libraryWindow()
    let model = try #require((window.delegate as? LibraryWindowCloseGuard)?.model)
    let wasShown = model.showsTagPanel
    model.showsTagPanel = true
    try await Task.sleep(for: .milliseconds(500))
    try expectItemsClearThePanel(window, "default width")

    // Widen the panel to its maximum, as dragging the divider does; macOS saves the
    // width, so put the divider back afterwards.
    let separator = try #require(window.toolbar?.items.lazy
        .compactMap { $0 as? NSTrackingSeparatorToolbarItem }.first)
    let split = separator.splitView
    let original = split.arrangedSubviews[separator.dividerIndex + 1].frame.minX
    split.setPosition(split.bounds.width - 420, ofDividerAt: separator.dividerIndex)
    try await Task.sleep(for: .milliseconds(500))
    try expectItemsClearThePanel(window, "420 pt panel")
    split.setPosition(original, ofDividerAt: separator.dividerIndex)
    model.showsTagPanel = wasShown
}

// #72: a longer label ("Rename Files") must not push a file-list item into the » overflow
// menu at the window's minimum width. #77: on macOS 15 the closed Tag Panel's button needs
// the window to be about 90 pt wider than the file list's own minimum, so the two differ.
@MainActor @Test func everyToolbarItemFitsAtMinimumWidth() async throws {
    let window = try await libraryWindow()
    let model = try #require((window.delegate as? LibraryWindowCloseGuard)?.model)
    let wasShown = model.showsTagPanel
    let originalFrame = window.frame
    defer {
        window.setFrame(originalFrame, display: true)
        model.showsTagPanel = wasShown
    }
    @MainActor func setWidth(_ width: CGFloat) {
        var frame = window.frame
        frame.size.width = window.frameRect(forContentRect: NSRect(
            x: 0, y: 0, width: width, height: 480
        )).width
        window.setFrame(frame, display: true)
    }
    @MainActor func overflow() throws -> [String] {
        // A search item has no view; its field is where it shows (#117).
        try #require(window.toolbar?.items)
            .filter {
                !$0.label.isEmpty
                    && (($0 as? NSSearchToolbarItem)?.searchField ?? $0.view)?.window == nil
            }
            .map(\.label)
    }
    for shown in [false, true] {
        model.showsTagPanel = shown
        try await Task.sleep(for: .milliseconds(300))
        // 890 is the window's minimum with the Tag Panel closed (LinerApp); with it open the
        // minimum is the file list's 770 plus the panel.
        let minimum = max(890, window.contentMinSize.width)
        setWidth(minimum)
        try await Task.sleep(for: .milliseconds(500))
        let atMinimum = try overflow()
        // On failure, widen until everything fits, so the message says how much room is missing.
        var fitsFrom: CGFloat?
        if !atMinimum.isEmpty {
            for width in stride(from: minimum + 10, through: minimum + 600, by: 10) {
                setWidth(width)
                try await Task.sleep(for: .milliseconds(150))
                if try overflow().isEmpty {
                    fitsFrom = width
                    break
                }
            }
        }
        #expect(
            atMinimum.isEmpty,
            """
            Tag Panel \(shown ? "shown" : "hidden"), minimum \(minimum) pt: in overflow \(atMinimum); \
            everything fits from \(fitsFrom.map { "\($0) pt" } ?? "beyond +600 pt")
            """
        )
    }
}

// #52: dragging the divider to the window edge (as fast as possible: one jump) collapses the
// Tag Panel the same way the toolbar button hides it, and showing it again brings it back
// at its normal width.
@MainActor @Test func draggingTheDividerToTheEdgeHidesTheTagPanel() async throws {
    let window = try await libraryWindow()
    let model = try #require((window.delegate as? LibraryWindowCloseGuard)?.model)
    let wasShown = model.showsTagPanel
    defer { model.showsTagPanel = wasShown }
    model.showsTagPanel = true
    try await Task.sleep(for: .milliseconds(500))
    let separator = try #require(window.toolbar?.items.lazy
        .compactMap { $0 as? NSTrackingSeparatorToolbarItem }.first)
    let split = separator.splitView
    let pane = split.arrangedSubviews[separator.dividerIndex + 1]

    split.setPosition(split.bounds.width, ofDividerAt: separator.dividerIndex)
    try await Task.sleep(for: .milliseconds(500))
    #expect(split.isSubviewCollapsed(pane))
    #expect(model.showsTagPanel == false)

    model.showsTagPanel = true
    try await Task.sleep(for: .milliseconds(500))
    #expect(!split.isSubviewCollapsed(pane))
    #expect(pane.frame.width >= 260)
}

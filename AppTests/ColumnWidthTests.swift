import AppKit
import Testing
@testable import Liner

// #91: dragging a column edge in the file list saves the new widths; a resize that isn't a
// drag (such as a window resize stretching the columns) does not. Drives the live library window
// with real mouse events,
// on a settings domain of its own so the user's saved columns are never touched.

@MainActor private func liveLibrary() async throws -> (NSWindow, LibraryModel, NSTableView) {
    for _ in 0 ..< 100 {
        if let window = LibraryWindowMarker.window,
           let model = (window.delegate as? LibraryWindowCloseGuard)?.model,
           let table = findTable(in: window.contentView)
        {
            return (window, model, table)
        }
        try await Task.sleep(for: .milliseconds(100))
    }
    throw CancellationError()
}

@MainActor private func findTable(in view: NSView?) -> NSTableView? {
    guard let view else { return nil }
    if let table = view as? NSTableView {
        return table
    }
    return view.subviews.lazy.compactMap { findTable(in: $0) }.first
}

@MainActor private func mouse(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow)
    -> NSEvent?
{
    NSEvent.mouseEvent(
        with: type, location: point, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
    )
}

@MainActor @Test func draggingAColumnEdgeSavesWidthsButOtherResizesDoNot() async throws {
    let (window, model, table) = try await liveLibrary()
    let header = try #require(table.headerView)
    let suite = "liner.tests.columnWidths.draggingAColumnEdgeSavesWidthsButOtherResizesDoNot"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defaults.removePersistentDomain(forName: suite) // values a stopped run left
    // Keep the tagging mode so the first-launch sheet doesn't appear over the window.
    defaults.set(model.taggingMode?.rawValue, forKey: "onboarding.taggingMode")
    let realDefaults = model.sourceDefaults
    defer {
        model.sourceDefaults = realDefaults
        defaults.removePersistentDomain(forName: suite)
    }
    model.sourceDefaults = defaults
    try await Task.sleep(for: .milliseconds(300))
    #expect(table.tableColumns.map(\.identifier.rawValue) == model.columns.map(\.id))

    // Drag the right edge of the first column 60 pt to the right. The header's tracking
    // loop reads the queued drag and mouse-up after the mouse-down is delivered.
    let edge = header.headerRect(ofColumn: 0)
    let start = header.convert(NSPoint(x: edge.maxX - 1, y: edge.midY), to: nil)
    let end = NSPoint(x: start.x + 60, y: start.y)
    let widthBefore = table.tableColumns[0].width
    for (type, point) in [(NSEvent.EventType.leftMouseDragged, end), (.leftMouseUp, end)] {
        try NSApp.postEvent(#require(mouse(type, at: point, in: window)), atStart: false)
    }
    try header.mouseDown(with: #require(mouse(.leftMouseDown, at: start, in: window)))
    try await Task.sleep(for: .milliseconds(800))

    let dragged = table.tableColumns[0].width
    #expect(dragged > widthBefore + 20, "the drag didn't resize the column")
    #expect(model.columns.first?.width == Double(dragged), "dragged width not saved")
    #expect(defaults.data(forKey: "fileList.columns.v1") != nil)

    // A resize that isn't the user's drag (a window resize stretching the columns, done
    // here directly so it doesn't depend on the screen size) leaves the saved widths alone.
    let saved = model.columns
    table.tableColumns[0].width = dragged + 40
    try await Task.sleep(for: .milliseconds(800))
    #expect(table.tableColumns[0].width != dragged, "the column didn't resize")
    #expect(model.columns == saved, "a resize that wasn't a drag overwrote the saved widths")
}

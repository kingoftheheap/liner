import AppKit
import Testing
@testable import Liner

// #117: the file filter is a search field in the toolbar, where Finder, Mail and Music put
// theirs, instead of a box at the bottom that a user didn't know was there.

@MainActor private func libraryWindow() async throws -> NSWindow {
    for _ in 0 ..< 100 {
        if let window = LibraryWindowMarker.window, window.toolbar?.items.isEmpty == false {
            return window
        }
        try await Task.sleep(for: .milliseconds(100))
    }
    return try #require(LibraryWindowMarker.window)
}

@MainActor private func searchItem(_ window: NSWindow) throws -> NSSearchToolbarItem {
    try #require(window.toolbar?.items.lazy.compactMap { $0 as? NSSearchToolbarItem }.first)
}

@MainActor private func textFields(in view: NSView) -> [NSTextField] {
    (view as? NSTextField).map { [$0] } ?? [] + view.subviews.flatMap { textFields(in: $0) }
}

@MainActor @Test func theFilterIsASearchFieldInTheToolbar() async throws {
    let window = try await libraryWindow()
    let model = try #require((window.delegate as? LibraryWindowCloseGuard)?.model)
    let saved = model.filterText
    defer { model.filterText = saved }

    let field = try searchItem(window).searchField
    model.filterText = "Daughtry"
    try await Task.sleep(for: .milliseconds(200))
    #expect(field.stringValue == "Daughtry")
}

@MainActor @Test func theStatusBarHasNoFilterBoxAnyMore() async throws {
    let window = try await libraryWindow()
    let content = try #require(window.contentView)
    let boxes = textFields(in: content)
        .filter { ($0.placeholderString ?? "").localizedCaseInsensitiveContains("filter") }
    #expect(boxes.isEmpty, "filter boxes in the window: \(boxes.map(\.placeholderString))")
}

@MainActor @Test func filterFilesPutsTheCaretInTheToolbarSearchField() async throws {
    let window = try await libraryWindow()
    let model = try #require((window.delegate as? LibraryWindowCloseGuard)?.model)
    let field = try searchItem(window).searchField
    window.makeFirstResponder(nil)

    model.focusFilter()
    try await Task.sleep(for: .milliseconds(300))
    let editor = window.firstResponder as? NSText
    #expect(
        editor?.delegate === field,
        "first responder: \(String(describing: window.firstResponder))"
    )
    window.makeFirstResponder(nil)
}

import AppKit
import Testing
@testable import Liner

// #69/#70: the menu bar the app builds at run time, read from NSApp.mainMenu, so menu
// items and their shortcuts are checked as macOS shows them rather than from the source.

@MainActor private func mainMenu() async throws -> NSMenu {
    for _ in 0 ..< 100 {
        if let menu = NSApp.mainMenu, menu.item(withTitle: "Tags") != nil {
            return menu
        }
        try await Task.sleep(for: .milliseconds(100))
    }
    return try #require(NSApp.mainMenu)
}

/// Every item under `menu`, submenus included.
@MainActor private func allItems(_ menu: NSMenu) -> [NSMenuItem] {
    menu.items.flatMap { [$0] + ($0.submenu.map(allItems) ?? []) }
}

@MainActor
@Test func aboutItemOpensLinersOwnPanel() async throws {
    let app = try #require(try await mainMenu().items.first?.submenu)
    let about = try #require(app.item(withTitle: "About Liner"))
    // The system's own item opens the panel without the licence and source credits.
    #expect(about.action != #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
}

@MainActor
@Test func editMenuHoldsLinerItems() async throws {
    let edit = try #require(try await mainMenu().item(withTitle: "Edit")?.submenu)
    let titles = Set(allItems(edit).map(\.title))
    for title in [
        "Select All Files", "Deselect All", "Filter Files…", "Copy Tags", "Paste Tags",
        "Clear Field", "Paste Cover", "Remove Cover…", "Remove Tags…",
    ] {
        #expect(titles.contains(title), "Edit menu lacks \(title)")
    }
}

@MainActor
@Test func noShortcutIsUsedTwice() async throws {
    // macOS adds Start Dictation… and Emoji & Symbols to the Edit menu itself, and on some
    // versions (the macos-26 CI image) twice; they aren't Liner's shortcuts.
    let systemActions: Set<Selector> = [
        NSSelectorFromString("startDictation:"),
        NSSelectorFromString("orderFrontCharacterPalette:"),
    ]
    let shortcuts = try await allItems(mainMenu())
        .filter { !$0.keyEquivalent.isEmpty }
        .filter { $0.action.map { !systemActions.contains($0) } ?? true }
        .map { "\($0.keyEquivalentModifierMask.rawValue)-\($0.keyEquivalent) \($0.title)" }
    var seen: [String: String] = [:]
    for entry in shortcuts {
        let parts = entry.split(separator: " ", maxSplits: 1)
        let key = String(parts[0])
        let title = parts.count > 1 ? String(parts[1]) : ""
        #expect(seen[key] == nil, "\(title) and \(seen[key] ?? "") share a shortcut")
        seen[key] = title
    }
}

@MainActor
@Test func helpAndViewMenusHoldLinerItems() async throws {
    let menu = try await mainMenu()
    let help = try #require(menu.items.last?.submenu)
    let linerHelp = try #require(allItems(help).first { $0.title == "Liner Help" })
    // macOS neither showed nor ran ⌘? on this item (manual check E1/E2), so none is set.
    #expect(linerHelp.keyEquivalent.isEmpty)
    let view = try #require(menu.item(withTitle: "View")?.submenu)
    #expect(allItems(view).contains { $0.title == "Columns" })
}

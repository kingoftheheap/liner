import AppKit
import Testing
@testable import Liner

// M8 tool windows: when Esc closes a tool window (`EscapeKeyPolicy`) and where Undo/Redo go
// (`UndoRouting`). Both are pure decisions; the AppKit wiring around them is checked by hand.

private func shouldClose(
    keyCode: UInt16 = 53,
    modifiers: NSEvent.ModifierFlags = [],
    eventIsInWindow: Bool = true,
    windowHasAttachedSheet: Bool = false,
    hasMarkedText: Bool = false,
    isEnabled: Bool = true
) -> Bool {
    EscapeKeyPolicy.shouldClose(
        keyCode: keyCode, modifiers: modifiers, eventIsInWindow: eventIsInWindow,
        windowHasAttachedSheet: windowHasAttachedSheet, hasMarkedText: hasMarkedText,
        isEnabled: isEnabled
    )
}

@Test func escapeClosesFromAnyPlainFocus() {
    #expect(EscapeKeyPolicy.shouldClose(
        keyCode: 53, modifiers: [], eventIsInWindow: true,
        windowHasAttachedSheet: false, hasMarkedText: false, isEnabled: true
    ))
}

@Test func escapeDoesNotClose() {
    // Each condition alone flips the result to false.
    #expect(!shouldClose(keyCode: 36)) // Return
    #expect(!shouldClose(modifiers: [.command]))
    #expect(!shouldClose(modifiers: [.option]))
    #expect(!shouldClose(modifiers: [.control]))
    #expect(!shouldClose(modifiers: [.shift]))
    #expect(!shouldClose(eventIsInWindow: false))
    #expect(!shouldClose(windowHasAttachedSheet: true)) // a confirmation dialog
    #expect(!shouldClose(hasMarkedText: true)) // IME composition
    #expect(!shouldClose(isEnabled: false)) // saved edit running
}

@Test func escapeIgnoresNonBlockingModifierFlags() {
    // Caps Lock, Fn and the numeric-pad flag don't stop Esc from closing.
    #expect(shouldClose(modifiers: [.capsLock]))
    #expect(shouldClose(modifiers: [.function]))
    #expect(shouldClose(modifiers: [.numericPad]))
}

@Test func undoRoutes() {
    // Library rows: today's behavior.
    #expect(UndoRouting
        .route(keyWindow: .library, fieldEditorActive: true, pendingFieldEdit: true) ==
        .fieldEditor)
    #expect(UndoRouting.route(
        keyWindow: .library,
        fieldEditorActive: true,
        pendingFieldEdit: false
    ) == .model)
    #expect(UndoRouting.route(
        keyWindow: .library,
        fieldEditorActive: false,
        pendingFieldEdit: false
    ) == .model)
    // Tool panels: a text field takes Undo, otherwise the model does (⌘Z after Apply).
    #expect(UndoRouting.route(
        keyWindow: .toolPanel,
        fieldEditorActive: true,
        pendingFieldEdit: false
    ) == .fieldEditor)
    #expect(UndoRouting.route(
        keyWindow: .toolPanel,
        fieldEditorActive: false,
        pendingFieldEdit: false
    ) == .model)
    // Tool actions blocked (sheet, load or run): no model Undo; a text field still takes it.
    #expect(UndoRouting.route(
        keyWindow: .toolPanel,
        fieldEditorActive: false,
        pendingFieldEdit: false,
        toolActionsBlocked: true
    ) == .none)
    #expect(UndoRouting.route(
        keyWindow: .toolPanel,
        fieldEditorActive: true,
        pendingFieldEdit: false,
        toolActionsBlocked: true
    ) == .fieldEditor)
    // Settings, Custom Sources, sheets: tags never change from Undo.
    #expect(UndoRouting
        .route(keyWindow: .other, fieldEditorActive: true, pendingFieldEdit: false) == .fieldEditor)
    #expect(UndoRouting
        .route(keyWindow: .other, fieldEditorActive: false, pendingFieldEdit: false) == .none)
    #expect(UndoRouting
        .route(keyWindow: .none, fieldEditorActive: false, pendingFieldEdit: false) == .none)
}

@MainActor
@Test func undoMenuStaysEnabledWhileToolPanelIsKey() {
    let model = LibraryModel()
    // Library key, no panel key, nothing to undo or pending: disabled (today's rule).
    model.libraryWindowIsKey = true
    model.toolPanelIsKey = false
    #expect(!model.undoMenuEnabled)
    #expect(!model.redoMenuEnabled)
    // A tool panel is key: enabled, so ⌘Z can reach a panel text field's own undo.
    model.toolPanelIsKey = true
    #expect(model.undoMenuEnabled)
    #expect(model.redoMenuEnabled)
}

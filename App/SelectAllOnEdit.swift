import AppKit

// Clicking into a tag value to edit it selects the whole value, so typing replaces it
// (file list cells and Tag Panel fields). AppKit's default puts the cursor where you
// clicked. Clicks inside a value that is already being edited still place the cursor.

/// A file-list cell text field that selects its whole value when a click starts editing.
final class SelectAllOnClickTextField: NSTextField {
    override func mouseDown(with event: NSEvent) {
        let wasEditing = currentEditor() != nil
        // Runs the click (and any drag) to the end: AppKit's text tracking returns on mouse up.
        super.mouseDown(with: event)
        if !wasEditing, let editor = currentEditor() {
            editor.selectAll(nil)
        }
    }
}

@MainActor
enum FieldEditorSelection {
    /// Selects all text in the key window's field editor once the current click has
    /// finished, if `stillEditing` is still true then. Called when a SwiftUI text field gains
    /// focus: the click that focused it is still being tracked, and selecting earlier would be
    /// undone when the click places the cursor.
    static func selectAllAfterClick(while stillEditing: @escaping @MainActor () -> Bool) {
        Task { @MainActor in
            // Wait until the button is up and AppKit has left its mouse-tracking loop.
            repeat {
                try? await Task.sleep(for: .milliseconds(16))
            } while NSEvent.pressedMouseButtons != 0 || RunLoop.current
                .currentMode == .eventTracking
            guard stillEditing(),
                  let editor = NSApp.keyWindow?.firstResponder as? NSTextView,
                  editor.isFieldEditor else { return }
            editor.selectAll(nil)
        }
    }
}

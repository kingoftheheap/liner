import AppKit
import SwiftUI

/// Decides whether a key press closes a tool window (M8): plain Esc in that window, with no
/// confirmation dialog attached, no IME composition in progress, and closing allowed.
/// Only Command, Option, Control and Shift block it; Caps Lock, Fn and the numeric-pad flag
/// are ignored, so Esc with Caps Lock on still closes.
enum EscapeKeyPolicy {
    static let escapeKeyCode: UInt16 = 53
    private static let blockingModifiers: NSEvent.ModifierFlags = [
        .command, .option, .control, .shift,
    ]

    static func shouldClose(
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags,
        eventIsInWindow: Bool,
        windowHasAttachedSheet: Bool,
        hasMarkedText: Bool,
        isEnabled: Bool
    ) -> Bool {
        keyCode == escapeKeyCode
            && modifiers.intersection(blockingModifiers).isEmpty
            && eventIsInWindow
            && !windowHasAttachedSheet
            && !hasMarkedText
            && isEnabled
    }
}

extension View {
    /// Esc closes the window this view is in, from any focus position, including a text field
    /// being edited. It sees the key press before any responder does, and closes with
    /// `performClose`, so the window delegate's `windowShouldClose` still applies.
    /// Pass `isEnabled: false` to make Esc do nothing (for example during a saved-edit run).
    func closesOnEscape(isEnabled: Bool = true) -> some View {
        background(EscapeCloser(isEnabled: isEnabled))
    }
}

/// A zero-size view that installs a local key-down monitor while it is in a window, and acts
/// only on events for that window. Other windows' keys (the library window's Esc cancelling an
/// inline edit, for example) pass through untouched.
private struct EscapeCloser: NSViewRepresentable {
    let isEnabled: Bool

    func makeNSView(context _: Context) -> MonitorView {
        let view = MonitorView()
        view.isEnabled = isEnabled
        return view
    }

    func updateNSView(_ view: MonitorView, context _: Context) {
        view.isEnabled = isEnabled
    }

    static func dismantleNSView(_ view: MonitorView, coordinator _: ()) {
        view.removeMonitor()
    }

    final class MonitorView: NSView {
        var isEnabled = true
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                return handle(event)
            }
        }

        func removeMonitor() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
            monitor = nil
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
            guard let window else { return event }
            let close = EscapeKeyPolicy.shouldClose(
                keyCode: event.keyCode,
                modifiers: event.modifierFlags,
                eventIsInWindow: event.window === window,
                windowHasAttachedSheet: window.attachedSheet != nil,
                hasMarkedText: (window.firstResponder as? NSTextInputClient)?
                    .hasMarkedText() ?? false,
                isEnabled: isEnabled
            )
            guard close else { return event }
            window.performClose(nil)
            return nil
        }
    }
}

import AppKit
import SwiftUI

/// A tool panel (M8). Its own subclass so other code can tell a tool panel from
/// the library window, sheets and Settings with `window is ToolPanelWindow`.
final class ToolPanelWindow: NSPanel {}

/// Owns the tool panels (Quick Actions, Number Tracks, Saved Edits). Each panel is
/// built once, on first open, and reused: closing only orders it out. All panels share the
/// app's one `LibraryModel`; the model records which are open (`openPanels`).
@MainActor
final class ToolPanelController: NSObject, NSWindowDelegate {
    private let model: LibraryModel
    private var panels: [ToolPanel: ToolPanelWindow] = [:]

    init(model: LibraryModel) {
        self.model = model
        super.init()
    }

    /// Shows the panel, building it on first use, and brings it to the front.
    func show(_ panel: ToolPanel) {
        let window = panels[panel] ?? makePanel(panel)
        window.makeKeyAndOrderFront(nil)
    }

    /// Closes every open panel (the library window is closing).
    func closeAll() {
        // On purpose, this also closes panels during a Saved Edits run: the run continues
        // and `isRunningSavedEdit` clears when it finishes.
        // From the model's record, not `isVisible`: a panel hidden while the app is inactive
        // is still open and would come back on reactivation.
        for panel in model.openPanels {
            panels[panel]?.close()
        }
    }

    // MARK: NSWindowDelegate

    /// Blocks closing Saved Edits while it runs (red button, ⌘W and `performClose`).
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let panel = panel(for: sender) else { return true }
        return !(panel == .savedEdits && model.isRunningSavedEdit)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let panel = panel(for: window)
        else { return }
        model.panelDidClose(panel)
    }

    // MARK: Building

    private func panel(for window: NSWindow) -> ToolPanel? {
        panels.first { $0.value === window }?.key
    }

    /// The views' Close/Done button: same guard as the window's close button.
    private func requestClose(_ panel: ToolPanel) {
        guard let window = panels[panel], windowShouldClose(window) else { return }
        window.close()
    }

    private func makePanel(_ panel: ToolPanel) -> ToolPanelWindow {
        let close: () -> Void = { [weak self] in self?.requestClose(panel) }
        let title: String
        let minSize: NSSize
        let content: NSViewController
        switch panel {
        case .quickActions:
            title = "Quick Actions"
            minSize = NSSize(width: 700, height: 540)
            content = host(QuickActionsPanel(model: model, close: close))
        case .numbering:
            title = "Number Tracks"
            minSize = NSSize(width: 640, height: 500)
            content = host(TrackNumberPanel(model: model, close: close))
        case .savedEdits:
            title = "Saved Edits"
            minSize = NSSize(width: 780, height: 540)
            content = host(ActionGroupsPanel(model: model, close: close))
        }

        let window = ToolPanelWindow(
            contentRect: NSRect(origin: .zero, size: minSize),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: true
        )
        // Normal window level, not floating: the user can bring the library window in front
        // of a panel by clicking or dragging it (changed during the hand check). ⇧⌘A / ⇧⌘N /
        // ⇧⌘E bring a covered panel back. Panels stay visible when Liner is inactive.
        window.isFloatingPanel = false
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = false
        window.isReleasedWhenClosed = false
        window.title = title
        window.contentViewController = content
        window.contentMinSize = minSize
        // Setting the content view controller can resize the window to the view's fitting
        // size; start at the minimum, then let a saved frame override it.
        window.setContentSize(minSize)
        window.delegate = self

        let autosaveName = "ToolPanel.\(panel.rawValue)"
        if !window.setFrameUsingName(autosaveName) {
            placeInLibraryWindow(window)
        }
        window.setFrameAutosaveName(autosaveName)

        panels[panel] = window
        return window
    }

    /// Hosting controller that enforces only the views' minimum size, so the window does not
    /// resize itself when the preview's content changes.
    private func host(_ view: some View) -> NSViewController {
        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = [.minSize]
        return controller
    }

    /// First open: inside the library window's top-right, 20 pt from its right edge and
    /// 60 pt below its top. Centered on screen when there is no library window.
    private func placeInLibraryWindow(_ window: NSWindow) {
        guard let library = LibraryWindowMarker.window else {
            window.center()
            return
        }
        let frame = library.frame
        var origin = NSPoint(
            x: frame.maxX - 20 - window.frame.width,
            y: frame.maxY - 60 - window.frame.height
        )
        // Keep the whole panel on screen.
        if let visible = library.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
            origin.x = min(
                max(origin.x, visible.minX),
                max(visible.minX, visible.maxX - window.frame.width)
            )
            origin.y = min(
                max(origin.y, visible.minY),
                max(visible.minY, visible.maxY - window.frame.height)
            )
        }
        window.setFrameOrigin(origin)
    }
}

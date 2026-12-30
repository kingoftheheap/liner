import AppKit
import TagSources

/// Asks before Liner quits with unsaved tag edits (#50). The decision lives in
/// `LibraryModel.terminationDecision`; the prompt is `UnsavedChangesPrompt`, and
/// `LibraryModel.unsavedActionFinished` replies to AppKit once it is answered.
@MainActor
final class LinerAppDelegate: NSObject, NSApplicationDelegate {
    /// Set by `LinerApp.init`. A static, not a property, because SwiftUI creates this object.
    static var model: LibraryModel?

    /// Deletes the HTTP disk cache that versions before 1.1.3 left in Library/Caches: it
    /// holds requests with the Discogs token (#87). Requests no longer use a cache.
    func applicationDidFinishLaunching(_: Notification) {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)
            .first,
            let id = Bundle.main.bundleIdentifier else { return }
        HTTPDiskCache.remove(in: caches.appendingPathComponent(id))
    }

    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        guard let model = Self.model else { return .terminateNow }
        switch model.terminationDecision() {
        case .now: return .terminateNow
        case .later: return .terminateLater
        case .cancel: return .terminateCancel
        }
    }
}

/// The "Do you want to save the changes you made?" prompt for Quit, window close, Open
/// Folder and drop (#50). One AppKit `NSAlert` for all four, so its completion handler is
/// the single place that answers the model, and Quit always gets exactly one reply.
@MainActor
enum UnsavedChangesPrompt {
    /// Shows the prompt on the next run-loop pass, so it never runs inside
    /// `applicationShouldTerminate` or a model task. As a sheet on the library window
    /// when that window is open and has no sheet on it; otherwise app-modal.
    static func show(for model: LibraryModel) {
        DispatchQueue.main.async {
            let alert = makeAlert()
            NSApp.unhide(nil)
            NSApp.activate()
            if let window = LibraryWindowMarker.window,
               window.isVisible || window.isMiniaturized,
               window.attachedSheet == nil
            {
                if window.isMiniaturized {
                    window.deminiaturize(nil)
                }
                window.makeKeyAndOrderFront(nil)
                alert.beginSheetModal(for: window) { response in
                    model.answerUnsavedPrompt(choice(for: response))
                }
            } else {
                // No open library window, or a sheet or alert (Get Tags, Rename, an error)
                // is already on it.
                model.answerUnsavedPrompt(choice(for: alert.runModal()))
            }
        }
    }

    private static func makeAlert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = String(localized: "Do you want to save the changes you made?")
        alert
            .informativeText =
            String(localized: "Your changes will be lost if you don't save them.")
        alert.addButton(withTitle: String(localized: "Save")) // first button: default, Return
        // Esc is set explicitly: AppKit gives it to a button titled "Cancel", which a
        // translated title might not match.
        alert.addButton(withTitle: String(localized: "Cancel")).keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: String(localized: "Don't Save")).hasDestructiveAction = true
        return alert
    }

    private static func choice(for response: NSApplication.ModalResponse) -> UnsavedChoice {
        switch response {
        case .alertFirstButtonReturn: .save
        case .alertThirdButtonReturn: .discard
        default: .cancel
        }
    }
}

/// Stands in as the library window's delegate so closing it (red button, ⌘W, File > Close)
/// asks first when there are unsaved edits (#50). Every other delegate call goes to
/// SwiftUI's own delegate, which this wraps, so SwiftUI's window handling is unchanged.
@MainActor
final class LibraryWindowCloseGuard: NSObject, NSWindowDelegate {
    /// SwiftUI's delegate, in a Sendable box so the nonisolated forwarding overrides can
    /// read it (AppKit only calls them on the main thread). A `nonisolated(unsafe)`
    /// property of type `NSObject?` doesn't compile on Swift 6.1 (Xcode 16.4, CI).
    /// Strong, so a notification AppKit forwards here never reaches a freed object;
    /// SwiftUI owns it anyway.
    private nonisolated let originalBox: WrappedDelegate
    private(set) weak var model: LibraryModel?
    /// Set only during `closeWithoutAsking`.
    private var bypassGuard = false

    init(wrapping original: (any NSWindowDelegate)?, model: LibraryModel) {
        originalBox = WrappedDelegate(original as? NSObject)
        self.model = model
        super.init()
    }

    /// Closes `window` after the prompt was answered Save or Don't Save. Goes through
    /// `performClose` so SwiftUI's own `windowShouldClose` still runs; the guard itself
    /// is skipped once.
    static func closeWithoutAsking(_ window: NSWindow) {
        let closeGuard = window.delegate as? LibraryWindowCloseGuard
        closeGuard?.bypassGuard = true
        window.performClose(nil)
        closeGuard?.bypassGuard = false
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if !bypassGuard, let model, !model.requestCloseWindow() {
            return false
        }
        return (originalBox.object as? NSWindowDelegate)?.windowShouldClose?(sender) ?? true
    }

    // MARK: Forwarding

    override nonisolated func responds(to aSelector: Selector!) -> Bool {
        super.responds(to: aSelector) || (originalBox.object?.responds(to: aSelector) ?? false)
    }

    override nonisolated func forwardingTarget(for aSelector: Selector!) -> Any? {
        if let original = originalBox.object, original.responds(to: aSelector) {
            return original
        }
        return super.forwardingTarget(for: aSelector)
    }
}

/// Holds SwiftUI's window delegate for `LibraryWindowCloseGuard`. Unchecked: the object
/// is set once and only used on the main thread, where AppKit calls the delegate.
private final class WrappedDelegate: @unchecked Sendable {
    let object: NSObject?

    init(_ object: NSObject?) {
        self.object = object
    }
}

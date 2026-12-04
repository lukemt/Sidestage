import AppKit
import SwiftUI

/// Owns the single Settings window. Created lazily on first `show()`.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let store: SettingsStore
    private var window: NSWindow?

    init(store: SettingsStore) {
        self.store = store
        super.init()
    }

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = front
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        // Give focus back to the app that was active before. Never `NSApp.hide`: hiding the
        // application hides the strip panel too, which looks like the app has quit.
        let previous = previousApp
        previousApp = nil
        if let previous, !previous.isTerminated {
            previous.activate()
        } else {
            NSApp.deactivate()
        }
    }

    /// The app that was frontmost when the window was opened.
    private var previousApp: NSRunningApplication?

    private static let width: CGFloat = 440
    private static let preferredHeight: CGFloat = 720

    private func makeWindow() -> NSWindow {
        let hosting = NSHostingController(rootView: SettingsView(store: store))
        // The window keeps its own height and the form scrolls inside it. Sized to the form's
        // ideal height it grew past the bottom of the screen, where nothing could be reached.
        hosting.sizingOptions = []
        let visible = NSScreen.main?.visibleFrame.height ?? 800
        let height = min(Self.preferredHeight, visible - 40)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        // Only the height can be changed.
        window.contentMinSize = NSSize(width: Self.width, height: 300)
        window.contentMaxSize = NSSize(width: Self.width, height: .greatestFiniteMagnitude)
        window.title = "Sidestage Settings"
        window.contentViewController = hosting
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }
}

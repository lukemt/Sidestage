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

    private func makeWindow() -> NSWindow {
        let hosting = NSHostingController(rootView: SettingsView(store: store))
        hosting.sizingOptions = [.preferredContentSize]
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 600),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Sidestage Settings"
        window.contentViewController = hosting
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }
}

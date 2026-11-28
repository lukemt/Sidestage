// Thin wrappers over the public Accessibility C API used by several services. All calls
// tolerate a missing Accessibility grant: they return nil/empty instead of failing.

import AppKit
import ApplicationServices
import SidestageCore

enum AX {
    /// Messaging timeout applied to every app element created here, so an unresponsive app
    /// cannot stall the main thread for the system default of ~6 s.
    static let messagingTimeout: Float = 0.25

    /// Whether this process is trusted for Accessibility (no prompt).
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Application element for a pid, with the short messaging timeout set.
    static let configureGlobalTimeout: Void = {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), messagingTimeout)
    }()

    static func application(pid: pid_t) -> AXUIElement {
        _ = configureGlobalTimeout
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        return element
    }

    /// Attribute value, or nil on any error.
    static func value(_ element: AXUIElement, _ attribute: String) -> AnyObject? {
        var value: AnyObject?
        _ = configureGlobalTimeout
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }

    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        value(element, attribute) as? String
    }

    static func children(_ element: AXUIElement) -> [AXUIElement] {
        value(element, kAXChildrenAttribute as String) as? [AXUIElement] ?? []
    }

    /// The app's AX windows (current Space only; AX does not see other Spaces).
    static func windows(pid: pid_t) -> [AXUIElement] {
        value(application(pid: pid), kAXWindowsAttribute as String) as? [AXUIElement] ?? []
    }

    /// True when the app did not answer kAXWindows in time (hung or busy).
    static func isUnresponsive(pid: pid_t) -> Bool {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(application(pid: pid), kAXWindowsAttribute as CFString, &value)
            == .cannotComplete
    }

    /// The app's AX windows keyed by CoreGraphics window id (via `_AXUIElementGetWindow`).
    static func windowsByID(pid: pid_t) -> [WindowID: AXUIElement] {
        var result: [WindowID: AXUIElement] = [:]
        for window in windows(pid: pid) {
            if let id = PrivateAPI.windowID(of: window), result[id] == nil { result[id] = window }
        }
        return result
    }

    /// The AX element of one window, or nil when it is not reachable through AX now.
    static func window(pid: pid_t, windowID: WindowID) -> AXUIElement? {
        windows(pid: pid).first { PrivateAPI.windowID(of: $0) == windowID }
    }

    /// The AX element of a window that `kAXWindows` does not list (another Space, a full-screen
    /// Space), found by probing the app's element ids. Bounded by `budget` because every probe
    /// is a round trip to the app.
    static func remoteWindow(pid: pid_t, windowID: WindowID, budget: TimeInterval = 0.25) -> AXUIElement? {
        guard isTrusted else { return nil }
        let deadline = Date().addingTimeInterval(budget)
        for elementID in UInt64(0)..<3000 {
            if elementID % 50 == 49, Date() > deadline { return nil }
            guard let element = PrivateAPI.axElement(pid: pid, elementID: elementID) else { return nil }
            AXUIElementSetMessagingTimeout(element, messagingTimeout)
            guard PrivateAPI.windowID(of: element) == windowID else { continue }
            if string(element, kAXRoleAttribute as String) == (kAXWindowRole as String) { return element }
        }
        return nil
    }

    /// Performs an action; returns the AX error (`.success` on success).
    @discardableResult
    static func perform(_ element: AXUIElement, _ action: String) -> AXError {
        AXUIElementPerformAction(element, action as CFString)
    }

    /// Action names the element supports.
    static func actionNames(_ element: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
        return names as? [String] ?? []
    }
}

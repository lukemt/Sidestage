// `Sidestage --dump-ax [bundle-id-substring] [window-id ...]`: what the windows of matching apps tell the
// accessibility API, without their web content. A debugging aid (spike S13: which Chrome window
// or web app plays sound); it runs in Sidestage's binary because that has the permission.

import AppKit
import ApplicationServices
import SidestageCore

public enum AXDump {

        private static func attr(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

        private static func text(_ element: AXUIElement, _ name: String) -> String {
        guard let value = attr(element, name) else { return "" }
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return ""
    }

        private static func dump(_ element: AXUIElement, depth: Int, maxDepth: Int) {
        let role = text(element, kAXRoleAttribute)
        if role == "AXWebArea" { return }
        var parts = [role]
        for (label, name) in [
            ("sub", kAXSubroleAttribute), ("title", kAXTitleAttribute), ("desc", kAXDescriptionAttribute),
            ("value", kAXValueAttribute), ("help", kAXHelpAttribute), ("id", "AXIdentifier"),
            ("roledesc", kAXRoleDescriptionAttribute),
        ] {
            let value = text(element, name)
            if !value.isEmpty { parts.append("\(label)=\"\(value.prefix(400))\"") }
        }
        print(String(repeating: "  ", count: depth) + parts.joined(separator: " "))
        guard depth < maxDepth, let children = attr(element, kAXChildrenAttribute) as? [AXUIElement] else { return }
        for child in children.prefix(60) { dump(child, depth: depth + 1, maxDepth: maxDepth) }
    }

    /// Prints the windows and menu-bar extras of every app whose bundle id contains `filter`; `windowIDs`
    /// are looked up as well when the app does not list them (windows on another Space).
    public static func run(filter: String, windowIDs: [WindowID] = []) {
        for app in NSWorkspace.shared.runningApplications {
            guard let id = app.bundleIdentifier, id.contains(filter)
            else { continue }
            let pid = app.processIdentifier
            print("=== \(id) pid \(pid) \(app.localizedName ?? "")")
            let element = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(element, 1.0)
            var windows = (attr(element, kAXWindowsAttribute) as? [AXUIElement]) ?? []
            let listed = Set(windows.compactMap { PrivateAPI.windowID(of: $0) })
            for windowID in windowIDs where !listed.contains(windowID) {
                if let window = AX.remoteWindow(pid: pid, windowID: windowID, budget: 2) {
                    print("  (window \(windowID) found by probing)")
                    windows.append(window)
                }
            }
            for window in windows { dump(window, depth: 1, maxDepth: 9) }
            if let extras = attr(element, "AXExtrasMenuBar") {
                print("  (menu-bar extras)")
                dump(extras as! AXUIElement, depth: 1, maxDepth: 4)
            }
        }
    }
}

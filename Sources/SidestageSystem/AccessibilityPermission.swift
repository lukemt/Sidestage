import AppKit
import ApplicationServices
import SidestageCore

public enum AccessibilityPermission {
    public static var isTrusted: Bool { AX.isTrusted }

    @discardableResult
    public static func requestPrompt() -> Bool {
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    public static func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

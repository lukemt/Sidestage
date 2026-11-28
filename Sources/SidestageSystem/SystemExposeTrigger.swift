import AppKit
import ApplicationServices
import SidestageCore

@MainActor
public final class SystemExposeTrigger: ExposeTrigger {
    public init() {}

    @discardableResult
    public func showExpose(for appID: AppID) -> Bool {
        guard AX.isTrusted else {
            SystemLog.log("expose \(appID): accessibility not trusted")
            return false
        }
        guard let app = AppIdentity.runningApplication(for: appID),
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first,
              let item = Self.dockItem(for: app, dockPID: dock.processIdentifier)
        else {
            SystemLog.log("expose \(appID): dock item not found")
            return false
        }
        let result = AX.perform(item, "AXShowExpose")
        SystemLog.log("expose \(appID): AXShowExpose=\(result.rawValue)")
        return result == .success
    }

    private static func dockItem(for app: NSRunningApplication, dockPID: pid_t) -> AXUIElement? {
        for list in AX.children(AX.application(pid: dockPID)) {
            for item in AX.children(list) where AX.string(item, kAXSubroleAttribute as String) == "AXApplicationDockItem" {
                if let url = AX.value(item, kAXURLAttribute as String) as? URL, let bundle = app.bundleURL,
                   url.standardizedFileURL.path == bundle.standardizedFileURL.path { return item }
                if let title = AX.string(item, kAXTitleAttribute as String), title == app.localizedName { return item }
            }
        }
        return nil
    }
}

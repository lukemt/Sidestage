// Mapping between running applications and core `AppID`s. Shared by every system service so
// the same app always gets the same id.

import AppKit
import SidestageCore

public enum AppIdentity {
    /// Sidestage's own pid (always dropped from inventories and front order).
    public static let ownPID: pid_t = ProcessInfo.processInfo.processIdentifier

    /// Prefix of the fallback id for apps without a bundle identifier.
    public static let pidPrefix = ItemKey.transientAppPrefix

    /// Bundle identifier, falling back to "pid:<n>". Never contains "+".
    public static func appID(for app: NSRunningApplication) -> AppID {
        if let bundleID = app.bundleIdentifier, !bundleID.isEmpty, !bundleID.contains("+") {
            return bundleID
        }
        return pidPrefix + String(app.processIdentifier)
    }

    /// True for apps the strip shows: regular activation policy, not Sidestage itself, not terminated.
    public static func isEligible(_ app: NSRunningApplication) -> Bool {
        app.activationPolicy == .regular && app.processIdentifier != ownPID && !app.isTerminated
    }

    /// Eligible running apps keyed by pid.
    public static func eligibleAppsByPID() -> [pid_t: NSRunningApplication] {
        var result: [pid_t: NSRunningApplication] = [:]
        for app in NSWorkspace.shared.runningApplications where isEligible(app) {
            result[app.processIdentifier] = app
        }
        return result
    }

    /// The running app for an id: "pid:<n>" resolves by pid, anything else by bundle id
    /// (eligible instances preferred, first one wins). Nil when not running.
    public static func runningApplication(for appID: AppID) -> NSRunningApplication? {
        if appID.hasPrefix(pidPrefix) {
            guard let pid = pid_t(appID.dropFirst(pidPrefix.count)) else { return nil }
            return NSRunningApplication(processIdentifier: pid)
        }
        let candidates = NSRunningApplication.runningApplications(withBundleIdentifier: appID)
            .filter { !$0.isTerminated && $0.processIdentifier != ownPID }
        return candidates.first(where: isEligible) ?? candidates.first
    }

    /// Localized display name, falling back to the id.
    public static func displayName(for app: NSRunningApplication) -> String {
        if let name = app.localizedName, !name.isEmpty { return name }
        return appID(for: app)
    }
}

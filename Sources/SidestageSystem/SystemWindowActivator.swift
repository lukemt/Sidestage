import AppKit
import ApplicationServices
import SidestageCore

@MainActor
public final class SystemWindowActivator: WindowActivator {
    enum Path: Equatable { case publicFirst, privateDirect }

    private let snapshotProvider: @MainActor () -> SystemSnapshot?

    public init(snapshotProvider: @escaping @MainActor () -> SystemSnapshot?) {
        self.snapshotProvider = snapshotProvider
    }

    public func activate(windowID: WindowID, appID: AppID) async -> Bool {
        let started = Date()
        let snapshot = snapshotProvider()
        let window = snapshot?.anyWindow(windowID)

        let pid: pid_t
        if let serverPID = PrivateAPI.queryWindows([windowID])[windowID]?.pid {
            pid = serverPID
        } else if let app = AppIdentity.runningApplication(for: appID) {
            pid = app.processIdentifier
        } else {
            SystemLog.log("activate wid=\(windowID) app=\(appID): no running process")
            return false
        }
        guard let app = NSRunningApplication(processIdentifier: pid) else {
            SystemLog.log("activate wid=\(windowID) pid=\(pid): no running application")
            return false
        }

        let targetIsFrontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        let path = Self.initialPath(
            window: window, currentSpaceID: snapshot?.currentSpaceID, targetIsFrontmostApp: targetIsFrontmost)
        var steps: [String] = []
        let preClickPID = NSWorkspace.shared.frontmostApplication?.processIdentifier

        if window?.isMinimized == true, let ax = AX.window(pid: pid, windowID: windowID) {
            let result = AXUIElementSetAttributeValue(ax, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            steps.append("unminimize=\(result.rawValue)")
        }

        if path == .publicFirst {
            let ok = app.activate(options: [])
            steps.append("activate=\(ok)")
            try? await Task.sleep(for: .milliseconds(250))
            let top = Self.topWindow(
                in: Self.onScreenWindows(), known: snapshot.map { Set($0.windows.map(\.id)).union([windowID]) })
            let verified = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid && top == windowID
            steps.append(verified ? "verified=true" : "verified=false top=\(top.map(String.init) ?? "none")")
            if verified {
                finish(windowID, pid, path, steps, true, started)
                return true
            }
            let nowFront = NSWorkspace.shared.frontmostApplication?.processIdentifier
            if Task.isCancelled || (nowFront != pid && nowFront != preClickPID) {
                steps.append("abandoned")
                finish(windowID, pid, path, steps, false, started)
                return false
            }
        }

        let localAX = AX.window(pid: pid, windowID: windowID)
        // A window on another Space is raised BEFORE the process is fronted. Fronting first makes
        // Stage Manager swap to the app's window on this Space (or to an empty stage) and only
        // then switch Space: two animations instead of one.
        let remoteAX = localAX == nil ? AX.remoteWindow(pid: pid, windowID: windowID) : nil
        if let remoteAX {
            steps.append("raise(remote)=\(AX.perform(remoteAX, kAXRaiseAction as String).rawValue)")
        }
        if let psn = PrivateAPI.processSerialNumber(for: pid) {
            steps.append("front=\(PrivateAPI.setFrontProcess(psn, windowID: windowID))")
            steps.append("makeKey=\(PrivateAPI.postMakeKeyEvents(psn, windowID: windowID))")
        } else {
            steps.append("psn=nil")
        }
        if let localAX {
            steps.append("raise=\(AX.perform(localAX, kAXRaiseAction as String).rawValue)")
        } else if remoteAX == nil {
            steps.append("raise=no-ax-window")
        }
        try? await Task.sleep(for: .milliseconds(250))
        if let window, let now = PrivateAPI.activeSpaceID(), now != window.spaceID {
            steps.append("space=\(now)-not-\(window.spaceID)")
        }
        let result = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        finish(windowID, pid, path, steps, result, started)
        return result
    }

    static func initialPath(window: WindowInfo?, currentSpaceID: SpaceID?, targetIsFrontmostApp: Bool) -> Path {
        if let window, window.spaceKind == .fullscreen { return .privateDirect }
        if let window, let currentSpaceID, window.spaceID != currentSpaceID { return .privateDirect }
        return targetIsFrontmostApp ? .privateDirect : .publicFirst
    }

    private static func onScreenWindows() -> [[String: Any]] {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
    }

    /// The topmost normal window in a front-to-back window list. `known` limits it to the
    /// windows of the snapshot, so overlays and panels of other apps do not count.
    /// The public call is verified against this and not against the app's own windows: Chrome
    /// can become the frontmost app while its window stays behind a web app window.
    static func topWindow(in list: [[String: Any]], known: Set<WindowID>?) -> WindowID? {
        for entry in list {
            guard (entry[kCGWindowLayer as String] as? Int) == 0,
                  let id = entry[kCGWindowNumber as String] as? UInt32,
                  known?.contains(id) ?? true
            else { continue }
            return id
        }
        return nil
    }

    private func finish(
        _ wid: WindowID, _ pid: pid_t, _ path: Path, _ steps: [String], _ result: Bool, _ started: Date
    ) {
        let ms = Int(Date().timeIntervalSince(started) * 1000)
        SystemLog.log("activate wid=\(wid) pid=\(pid) path=\(path) \(steps.joined(separator: " ")) result=\(result) \(ms)ms")
    }
}

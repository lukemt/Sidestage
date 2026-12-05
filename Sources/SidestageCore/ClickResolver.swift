public enum ClickResolver {
    /// Decides what a click on `item` does (rules 14-16).
    public static func resolve(_ item: AppGroupItem, snapshot: SystemSnapshot, mode: MultiWindowClick) -> ClickAction {
        // Rule 14: no multi-window look. `mode` does not apply.
        if !item.hasMultiWindowLook {
            if item.isActive { return .none }
            guard let id = liveFrontWindow(item, snapshot: snapshot) else { return .none }
            return .activateWindow(id)
        }

        // Rule 16: multi-app items use the first app's windows. An item of one desktop
        // (rule 9) stands for its windows there only.
        guard let app = item.appIDs.first else { return .none }
        let windows = chooserWindows(for: app, snapshot: snapshot).filter {
            item.spaceID == nil || $0.spaceID == item.spaceID
        }
        if windows.isEmpty { return .none }

        switch mode {
        case .automatic:
            // Rule 15: native App Exposé, unless the app has a full-screen window.
            if windows.contains(where: { $0.spaceKind == .fullscreen }) {
                return .windowList(appID: app, windows: windows)
            }
            return .nativeExpose(app)
        case .windowList:
            return .windowList(appID: app, windows: windows)
        case .activateThenChoose:
            if item.isActive {
                return .windowList(appID: app, windows: windows)
            }
            if let id = liveFrontWindow(item, snapshot: snapshot) {
                return .activateWindow(id)
            }
            return .windowList(appID: app, windows: windows)
        }
    }

    /// All windows of the app on every Space, in chooser order.
    public static func chooserWindows(for appID: AppID, snapshot: SystemSnapshot) -> [WindowInfo] {
        var seen = Set<WindowID>()
        var unique: [WindowInfo] = []
        for window in snapshot.windows where window.appID == appID {
            if seen.insert(window.id).inserted {
                unique.append(window)
            }
        }
        let currentSpace = snapshot.currentSpaceID
        return unique.sorted { a, b in
            let aCurrent = a.spaceID == currentSpace
            let bCurrent = b.spaceID == currentSpace
            if aCurrent != bCurrent { return aCurrent }
            if a.spaceID != b.spaceID { return a.spaceID < b.spaceID }
            if a.isMinimized != b.isMinimized { return !a.isMinimized }
            if a.order != b.order { return a.order < b.order }
            return a.id < b.id
        }
    }

    /// First window, in stage order then front-to-back within each stage, that exists in the
    /// snapshot and is not minimized.
    private static func liveFrontWindow(_ item: AppGroupItem, snapshot: SystemSnapshot) -> WindowID? {
        let byID = snapshot.windowsByID
        for stage in item.stages {
            for id in stage.windowIDs {
                if let window = byID[id], !window.isMinimized {
                    return id
                }
            }
        }
        // Rule 12 items (all windows on other Spaces) have no stages: their own front window.
        let elsewhere = item.elsewhereWindowIDs.compactMap { byID[$0] }
        if let window = elsewhere.first(where: { !$0.isMinimized }) ?? elsewhere.first {
            return window.id
        }
        if item.stages.isEmpty, let app = item.appIDs.first {
            let windows = chooserWindows(for: app, snapshot: snapshot)
            return (windows.first { !$0.isMinimized } ?? windows.first)?.id
        }
        return nil
    }
}

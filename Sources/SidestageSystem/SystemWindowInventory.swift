import AppKit
import SidestageCore

struct AppDescriptor: Hashable {
    var appID: AppID
    var name: String
}

@MainActor
public final class SystemWindowInventory: WindowInventoryProvider {
    private var titleCache = WindowTitleCache()
    private var lastFullTitleRead: Date = .distantPast
    private static var loggedMissing = false

    public init() {
        if !Self.loggedMissing {
            Self.loggedMissing = true
            let missing = PrivateAPI.missingSymbols
            if !missing.isEmpty { SystemLog.log("missing private symbols: \(missing.joined(separator: ", "))") }
        }
    }

    public func spaces() -> [SpaceDescriptor] {
        SpaceTopology.parse(PrivateAPI.managedDisplaySpaces())
    }

    public func currentSpace() -> SpaceInfo? { currentSpace(in: spaces()) }

    public func spaceOrder() -> [SpaceID] { spaces().map(\.id) }

    public func fullScreenSpaces() -> Set<SpaceID> {
        Set(spaces().filter { $0.kind == .fullscreen }.map(\.id))
    }

    private func currentSpace(in descriptors: [SpaceDescriptor]) -> SpaceInfo? {
        guard let id = PrivateAPI.activeSpaceID() ?? descriptors.first(where: { $0.isCurrentOnDisplay })?.id
        else { return nil }
        let kind = descriptors.first(where: { $0.id == id })?.kind ?? .user
        return SpaceInfo(id: id, kind: kind)
    }

    public func allWindows() -> [WindowInfo] {
        let descriptors = spaces()
        let currentID = currentSpace(in: descriptors)?.id
        var apps: [pid_t: AppDescriptor] = [:]
        for (pid, app) in AppIdentity.eligibleAppsByPID() {
            apps[pid] = AppDescriptor(appID: AppIdentity.appID(for: app), name: AppIdentity.displayName(for: app))
        }
        var visibleIDs: [SpaceID: [WindowID]] = [:]
        var allIDs: [SpaceID: [WindowID]] = [:]
        var rows: [WindowID: WindowServerRow] = [:]
        for space in descriptors where space.kind == .user {
            let visible = PrivateAPI.windowIDs(inSpace: space.id, options: PrivateAPI.spaceWindowsVisible)
            let all = PrivateAPI.windowIDs(inSpace: space.id, options: PrivateAPI.spaceWindowsIncludingMinimized)
            visibleIDs[space.id] = visible
            allIDs[space.id] = all
            var union: [WindowID] = []
            var seen = Set<WindowID>()
            for id in visible + all where seen.insert(id).inserted { union.append(id) }
            if !union.isEmpty {
                rows.merge(PrivateAPI.queryWindows(union)) { _, new in new }
            }
        }
        var spaceOf: [WindowID: SpaceID] = [:]
        for (space, ids) in allIDs { for id in ids where spaceOf[id] == nil || space == currentID { spaceOf[id] = space } }
        logWindowChanges(rows: rows, apps: apps, spaceOf: spaceOf)
        var windows = Self.assemble(
            spaces: descriptors, currentSpaceID: currentID, visibleIDs: visibleIDs, allIDs: allIDs,
            rows: rows, apps: apps)
        applyTitles(&windows, currentID: currentID, rows: rows, descriptors: descriptors)
        return windows
    }

    /// Rule 17: windows that belong to no stage, on every desktop, the current one first and
    /// front to back within each:
    /// - real windows of accessory apps (menu-bar apps and the like, Sidestage itself included);
    /// - floating panels of any app, such as an incoming-call window.
    public func looseWindows() -> [WindowInfo] {
        let descriptors = spaces()
        guard let current = currentSpace(in: descriptors), current.kind == .user else { return [] }
        let ordered = descriptors.filter { $0.id == current.id }
            + descriptors.filter { $0.id != current.id && $0.kind == .user }
        var apps: [pid_t: (descriptor: AppDescriptor, accessory: Bool)?] = [:]
        var seen = Set<WindowID>()
        var result: [WindowInfo] = []
        for space in ordered {
            let ids = PrivateAPI.windowIDs(inSpace: space.id, options: PrivateAPI.spaceWindowsVisible)
            guard !ids.isEmpty else { continue }
            let rows = PrivateAPI.queryWindows(ids)
            var order = 0
            for id in ids where !seen.contains(id) {
                guard let row = rows[id] else { continue }
                let real = WindowFilter.isRealWindow(row)
                let panel = WindowFilter.isFloatingPanel(row) || WindowFilter.isPanelAtNormalLevel(row)
                guard real || panel else { continue }
                if apps[row.pid] == nil {
                    var entry: (descriptor: AppDescriptor, accessory: Bool)?
                    if let app = NSRunningApplication(processIdentifier: row.pid), !app.isTerminated,
                        app.activationPolicy != .prohibited
                    {
                        entry = (
                            AppDescriptor(
                                appID: AppIdentity.appID(for: app), name: AppIdentity.displayName(for: app)),
                            app.activationPolicy == .accessory
                        )
                    }
                    apps.updateValue(entry, forKey: row.pid)
                }
                guard let app = apps[row.pid] ?? nil else { continue }
                if real {
                    // A real window of a regular app has a stage and is in the main inventory.
                    guard app.accessory else { continue }
                } else {
                    // Above the utility level only regular apps count (a ringing-call banner);
                    // accessory apps keep their menu-bar and notification windows there.
                    guard row.pid != AppIdentity.ownPID, row.level <= 19 || !app.accessory,
                        Self.isLargeEnough(id)
                    else { continue }
                }
                seen.insert(id)
                result.append(
                    WindowInfo(
                        id: id, appID: app.descriptor.appID, appName: app.descriptor.name,
                        spaceID: space.id, spaceKind: .user, order: order,
                        spaceIndex: space.userIndex))
                order += 1
            }
        }
        return result
    }

    /// Floating panels smaller than this are tool tips, badges and the like.
    private static func isLargeEnough(_ id: WindowID) -> Bool {
        guard let entry = (CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]])?.first,
            let rect = (entry[kCGWindowBounds as String] as? NSDictionary)
                .flatMap({ CGRect(dictionaryRepresentation: $0) })
        else { return false }
        return rect.width >= 100 && rect.height >= 60
    }

    /// Diagnostics (`--dump-rejected`): every top-level window of a regular or accessory app, on
    /// any Space, that the inventory filter drops — one line each with the values the filter reads.
    public func rejectedWindowsReport(includeAccepted: Bool = false) -> [String] {
        var bounds: [WindowID: (CGRect, Bool, String)] = [:]
        if let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] {
            for entry in list {
                guard let id = entry[kCGWindowNumber as String] as? UInt32 else { continue }
                let rect = (entry[kCGWindowBounds as String] as? NSDictionary)
                    .flatMap { CGRect(dictionaryRepresentation: $0) } ?? .zero
                bounds[id] = (
                    rect, (entry[kCGWindowIsOnscreen as String] as? Bool) ?? false,
                    (entry[kCGWindowName as String] as? String) ?? "")
            }
        }
        var lines: [String] = []
        for space in spaces() {
            let ids = PrivateAPI.windowIDs(inSpace: space.id, options: PrivateAPI.spaceWindowsIncludingMinimized)
            let rows = PrivateAPI.queryWindows(ids)
            for id in ids {
                guard let row = rows[id], row.parentID == 0,
                    includeAccepted || !WindowFilter.isRealWindow(row),
                    let app = NSRunningApplication(processIdentifier: row.pid),
                    app.activationPolicy != .prohibited
                else { continue }
                let info = bounds[id]
                let size = info.map { "\(Int($0.0.width))x\(Int($0.0.height))" } ?? "?"
                lines.append(
                    (WindowFilter.isRealWindow(row) ? "REAL " : "")
                        + "space=\(space.id) wid=\(id) app=\(AppIdentity.appID(for: app)) "
                        + "policy=\(app.activationPolicy.rawValue) level=\(row.level) "
                        + "tags=\(String(row.tags, radix: 16)) attrs=\(String(row.attributes, radix: 16)) "
                        + "size=\(size) onscreen=\(info?.1 ?? false) name=\(info?.2 ?? "")")
            }
        }
        return lines
    }

    private var trackedWindows: [WindowID: String] = [:]

    /// Diagnostics: one `WIN` log line whenever a top-level window of a regular app appears,
    /// changes (level, tags, attributes, Space, accepted or not) or goes. Covers the windows the
    /// inventory accepts and every window between the normal and the menu-bar level, so the
    /// log shows what a call window is at each moment.
    private func logWindowChanges(
        rows: [WindowID: WindowServerRow], apps: [pid_t: AppDescriptor], spaceOf: [WindowID: SpaceID]
    ) {
        var now: [WindowID: String] = [:]
        for (id, row) in rows where row.parentID == 0 {
            guard let app = apps[row.pid] else { continue }
            let real = WindowFilter.isRealWindow(row)
            guard real || (1...25).contains(row.level) || WindowFilter.isPanelAtNormalLevel(row)
                || WindowFilter.isMinimizedRealWindow(row)
            else { continue }
            now[id] = "\(app.appID) \(real ? "real" : "dropped") level=\(row.level) "
                + "tags=\(String(row.tags, radix: 16)) attrs=\(String(row.attributes, radix: 16)) "
                + "space=\(spaceOf[id].map(String.init) ?? "?")"
        }
        guard now != trackedWindows else { return }
        func detail(_ id: WindowID) -> String {
            guard let entry = (CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]])?.first
            else { return "" }
            let rect = (entry[kCGWindowBounds as String] as? NSDictionary)
                .flatMap { CGRect(dictionaryRepresentation: $0) } ?? .zero
            return " size=\(Int(rect.width))x\(Int(rect.height))"
                + " onscreen=\((entry[kCGWindowIsOnscreen as String] as? Bool) ?? false)"
                + " name=\((entry[kCGWindowName as String] as? String) ?? "")"
        }
        let first = trackedWindows.isEmpty
        for (id, text) in now.sorted(by: { $0.key < $1.key }) where trackedWindows[id] != text {
            // The first reading after launch would list every window; only the odd ones matter.
            if first && text.contains(" real level=0 ") && text.hasSuffix("1 attrs=3 space=" + (spaceOf[id].map(String.init) ?? "?")) {
                continue
            }
            SystemLog.log("WIN \(trackedWindows[id] == nil ? "+" : "~") wid=\(id) \(text)\(detail(id))")
        }
        for (id, text) in trackedWindows.sorted(by: { $0.key < $1.key }) where now[id] == nil {
            SystemLog.log("WIN - wid=\(id) \(text)")
        }
        trackedWindows = now
    }

    private var unresponsiveUntil: [pid_t: Date] = [:]

    private func applyTitles(
        _ windows: inout [WindowInfo], currentID: SpaceID?, rows: [WindowID: WindowServerRow],
        descriptors: [SpaceDescriptor]
    ) {
        if AX.isTrusted, let currentID {
            var pidOf: [WindowID: pid_t] = [:]
            for window in windows where window.spaceID == currentID {
                if let row = rows[window.id] {
                    pidOf[window.id] = row.pid
                } else if let pid = descriptors.first(where: { $0.id == currentID })?.fullscreenPID {
                    pidOf[window.id] = pid
                }
            }
            var byPID: [pid_t: Set<WindowID>] = [:]
            for (id, pid) in pidOf { byPID[pid, default: []].insert(id) }
            let now = Date()
            let fullRead = now.timeIntervalSince(lastFullTitleRead) >= 2
            for (pid, ids) in byPID {
                if let until = unresponsiveUntil[pid], until > now { continue }
                guard fullRead || ids.contains(where: { titleCache.title(for: $0) == nil }) else { continue }
                let byID = AX.windowsByID(pid: pid)
                if byID.isEmpty, AX.isUnresponsive(pid: pid) {
                    unresponsiveUntil[pid] = now.addingTimeInterval(10)
                    continue
                }
                unresponsiveUntil[pid] = nil
                for (id, element) in byID where ids.contains(id) {
                    titleCache.record(AX.string(element, kAXTitleAttribute as String), for: id)
                }
            }
            if fullRead { lastFullTitleRead = now }
        }
        for index in windows.indices { windows[index].title = titleCache.title(for: windows[index].id) }
        titleCache.prune(keeping: Set(windows.map(\.id)))
    }

    nonisolated static func assemble(
        spaces: [SpaceDescriptor], currentSpaceID: SpaceID?,
        visibleIDs: [SpaceID: [WindowID]], allIDs: [SpaceID: [WindowID]],
        rows: [WindowID: WindowServerRow], apps: [pid_t: AppDescriptor]
    ) -> [WindowInfo] {
        var ordered: [SpaceDescriptor] = []
        if let currentSpaceID, let current = spaces.first(where: { $0.id == currentSpaceID }) {
            ordered.append(current)
        }
        ordered.append(contentsOf: spaces.filter { $0.id != currentSpaceID })

        var result: [WindowInfo] = []
        var seen = Set<WindowID>()
        for space in ordered {
            switch space.kind {
            case .fullscreen:
                guard let wid = space.fullscreenWindowID, let pid = space.fullscreenPID,
                    let app = apps[pid_t(pid)], seen.insert(wid).inserted
                else { continue }
                result.append(
                    WindowInfo(
                        id: wid, appID: app.appID, appName: app.name, spaceID: space.id,
                        spaceKind: .fullscreen, order: 0, isMinimized: false, spaceIndex: nil))
            case .user:
                var counter = 0
                let visible = visibleIDs[space.id] ?? []
                let visibleSet = Set(visible)
                func add(_ id: WindowID, minimized: Bool) {
                    guard let row = rows[id], let app = apps[row.pid], seen.insert(id).inserted else { return }
                    result.append(
                        WindowInfo(
                            id: id, appID: app.appID, appName: app.name, spaceID: space.id,
                            spaceKind: .user, order: counter, isMinimized: minimized,
                            spaceIndex: space.userIndex,
                            followsActiveSpace: WindowFilter.followsActiveSpace(row)))
                    counter += 1
                }
                for id in visible {
                    if let row = rows[id], WindowFilter.isRealWindow(row) { add(id, minimized: false) }
                }
                for id in allIDs[space.id] ?? [] where !visibleSet.contains(id) {
                    if let row = rows[id], WindowFilter.isMinimizedRealWindow(row) { add(id, minimized: true) }
                }
            }
        }
        return result
    }
}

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
        var windows = Self.assemble(
            spaces: descriptors, currentSpaceID: currentID, visibleIDs: visibleIDs, allIDs: allIDs,
            rows: rows, apps: apps)
        applyTitles(&windows, currentID: currentID, rows: rows, descriptors: descriptors)
        return windows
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
                            spaceIndex: space.userIndex))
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

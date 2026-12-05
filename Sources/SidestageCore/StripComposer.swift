import Foundation

public enum StripComposer {
    /// Builds the strip from already-built current-Space items and plain ordering values.
    ///
    /// `fullScreenWindows` become items of their own (rule 18); `snapshot` must then not hold
    /// them (`SystemSnapshot.withoutFullScreenWindows`), so that no app item counts them too.
    /// `statuses` are the resolved statuses (rule 19, `StatusBook.resolved()`); they fill the
    /// live section (rules 20, 22) and exempt kept items from the cap (rule 21).
    public static func compose(
        items: [AppGroupItem],
        snapshot: SystemSnapshot,
        recencyStamps: [ItemKey: UInt64],
        pinnedKeys: [ItemKey],
        settings: SidestageSettings,
        elsewhereStages: [[WindowID]] = [],
        fullScreenWindows: [WindowInfo] = [],
        statuses: [AppID: AppStatus] = [:],
        placedStamps: [PlacedKey: UInt64]? = nil
    ) -> Strip {
        let loose = settings.showLooseWindows ? looseItems(snapshot: snapshot) : []
        let here = snapshot.currentSpaceID
        let perDesktop = settings.showOtherSpaces

        // Current-Space items, de-duplicated by key (first wins). With other Spaces shown they
        // are this desktop's items (rule 9): windows elsewhere have items of their own there,
        // so they give no multi-window look here (rule 6).
        var seenCurrent = Set<ItemKey>()
        var current: [AppGroupItem] = []
        for var item in items where seenCurrent.insert(item.key).inserted {
            if perDesktop {
                item.spaceID = here
                if item.stages.count <= 1 { item.hasMultiWindowLook = false }
            }
            current.append(item)
        }

        // Rule 12: items of other Spaces, one per app (or remembered mixed stage) and desktop.
        // Also needed for live apps when the user does not want other Spaces (rule 20); then
        // only the live ones are shown.
        let hasTopStatus = statuses.values.contains { $0.prominence == .top }
        let elsewhere: [AppGroupItem] =
            settings.showOtherSpaces || hasTopStatus
            ? otherSpaceItems(
                snapshot: snapshot, excluding: seenCurrent, elsewhereStages: elsewhereStages)
            : []
        let extras = settings.showOtherSpaces ? elsewhere : []

        // Rules 20 and 22: the live section. Its apps leave every desktop group.
        let live = liveItems(
            statuses: statuses, current: current, elsewhere: elsewhere, snapshot: snapshot,
            fullScreenWindows: fullScreenWindows)
        let liveKeys = Set(live.compactMap { $0.appGroup?.key })
        let liveFullScreen = Set(live.compactMap { $0.fullScreen?.windowID })
        let candidates = (current + extras).filter { !liveKeys.contains($0.key) }

        // Rule 8: recency of an item on its desktop.
        func stamp(_ item: AppGroupItem) -> UInt64? {
            guard let placedStamps else { return recencyStamps[item.key] }
            return placedStamps[PlacedKey(key: item.key, space: item.spaceID ?? here)]
        }

        // Rules 9 and 10: one group per desktop, its pinned items in pinned order, then its
        // other items by recency, capped. Rule 21: items of apps with a `keep` (or higher)
        // status are never cut and do not count toward the cap.
        var pinnedOrder: [ItemKey: Int] = [:]
        for (index, key) in pinnedKeys.enumerated() where pinnedOrder[key] == nil {
            pinnedOrder[key] = index
        }
        var bySpace: [SpaceID: [AppGroupItem]] = [:]
        var seenIDs = Set<String>()
        for item in candidates where seenIDs.insert(StripItem.appGroup(item).id).inserted {
            bySpace[item.spaceID ?? here, default: []].append(item)
        }
        let kept = Set(statuses.filter { $0.value.prominence >= .keep }.keys)
        var groups: [SpaceID: (pinned: [StripItem], tail: [StripItem])] = [:]
        for (space, members) in bySpace {
            let pinnedHere = members
                .filter { pinnedOrder[$0.key] != nil }
                .sorted { pinnedOrder[$0.key]! < pinnedOrder[$1.key]! }
            let others = recencySorted(
                members.filter { pinnedOrder[$0.key] == nil }, stamp: stamp,
                appFrontOrder: snapshot.appFrontOrder)
            var tail: [StripItem] = []
            var cappedCount = 0
            for item in others {
                if !item.appIDs.contains(where: kept.contains) {
                    guard cappedCount < settings.effectiveMaxRecent else { continue }
                    cappedCount += 1
                }
                tail.append(.appGroup(item))
            }
            guard !pinnedHere.isEmpty || !tail.isEmpty else { continue }
            groups[space] = (pinnedHere.map { .appGroup($0) }, tail)
        }
        // Rule 18: every full-screen window is an item at the place of its own Space (on a
        // full-screen Space its own window too, rule 13).
        var fullScreenSpaces = Set<SpaceID>()
        var seenFullScreen = Set<WindowID>()
        for window in fullScreenWindows
        where !window.appID.isEmpty && !liveFullScreen.contains(window.id)
            && groups[window.spaceID] == nil && seenFullScreen.insert(window.id).inserted {
            fullScreenSpaces.insert(window.spaceID)
            groups[window.spaceID] = ([.fullScreen(fullScreenItem(window))], [])
        }
        // Groups follow the Space order of Mission Control, the current Space at its own place.
        // Spaces missing from that order: the current one first, then desktops by number.
        var position: [SpaceID: Int] = [:]
        for (index, space) in snapshot.spaceOrder.enumerated() where position[space] == nil {
            position[space] = index
        }
        var spaceIndex: [SpaceID: Int] = [:]
        for window in snapshot.windows where spaceIndex[window.spaceID] == nil {
            if let index = window.spaceIndex { spaceIndex[window.spaceID] = index }
        }
        func rank(_ space: SpaceID) -> (Int, Int, Int, SpaceID) {
            (
                position[space] ?? Int.max,
                space == here ? 0 : 1,
                spaceIndex[space] ?? Int.max,
                space
            )
        }
        var pinned: [StripItem] = []
        var pinnedGroupStarts: [Int] = []
        var tailStarts: [Int] = []
        var unpinned: Set<String> = []
        var previous: SpaceID?
        for space in groups.keys.sorted(by: { rank($0) < rank($1) }) {
            // Full-screen windows next to each other form one group.
            let joins = previous.map { fullScreenSpaces.contains($0) } == true
                && fullScreenSpaces.contains(space)
            if !pinned.isEmpty && !joins { pinnedGroupStarts.append(pinned.count) }
            let group = groups[space] ?? ([], [])
            pinned += group.pinned
            if !group.tail.isEmpty { tailStarts.append(pinned.count) }
            unpinned.formUnion(group.tail.map(\.id))
            pinned += group.tail
            previous = space
        }

        // Rule 9a: idle items next to each other are drawn small, the pinned part and the
        // recency tail of a group each on their own.
        var smallItems: Set<String> = []
        if settings.shrinkIdlePins {
            let ranked = recencySorted(
                candidates, stamp: stamp, appFrontOrder: snapshot.appFrontOrder)
            var rankOf: [String: Int] = [:]
            for (index, item) in ranked.enumerated() {
                let id = StripItem.appGroup(item).id
                if rankOf[id] == nil { rankOf[id] = index }
            }
            smallItems = smallItemIDs(
                items: pinned, breaks: pinnedGroupStarts + tailStarts, rankOf: rankOf,
                settings: settings, statuses: statuses)
        }

        var strip = Strip(
            live: live, pinned: pinned, recent: [], pinnedGroupStarts: pinnedGroupStarts,
            loose: loose, smallItems: smallItems, unpinned: unpinned)
        for index in strip.live.indices { strip.live[index] = counted(strip.live[index], snapshot) }
        for index in strip.pinned.indices { strip.pinned[index] = counted(strip.pinned[index], snapshot) }
        return strip
    }

    /// Rule 9a: the app items drawn small. An item is idle when its place in the recency order
    /// (`rankOf` by item id, 0 = most recent) is at least `settings.effectiveIdleRank`, it is not
    /// active, none of its apps has a status and its key is not in `settings.fullSizePins`.
    /// Every run of at least two consecutive idle items between two `breaks` (indices where a
    /// desktop group or its recency tail begins) is small; full-screen items are never idle and
    /// break a run.
    public static func smallItemIDs(
        items: [StripItem],
        breaks: [Int],
        rankOf: [String: Int],
        settings: SidestageSettings,
        statuses: [AppID: AppStatus] = [:]
    ) -> Set<String> {
        guard settings.shrinkIdlePins else { return [] }
        let threshold = settings.effectiveIdleRank
        let fullSize = Set(settings.fullSizePins)
        func isIdle(_ item: StripItem) -> Bool {
            guard let group = item.appGroup, !group.isActive, !fullSize.contains(group.key),
                  !group.appIDs.contains(where: { statuses[$0] != nil }),
                  let rank = rankOf[item.id]
            else { return false }
            return rank >= threshold
        }
        var result: Set<String> = []
        var run: [String] = []
        func flush() {
            if run.count >= 2 { result.formUnion(run) }
            run = []
        }
        let starts = Set(breaks)
        for (index, item) in items.enumerated() {
            if starts.contains(index) { flush() }
            if isIdle(item) { run.append(item.id) } else { flush() }
        }
        flush()
        return result
    }

    /// Rules 20 and 22: the live section, ordered by status start, oldest first (ties by app id).
    ///
    /// For an app with a `top` status: the item holding its most recent window — a current-Space
    /// item (the one with the app's front window), else an other-Space item (the one with the
    /// app's first window in chooser order), else its full-screen window item. An app with a
    /// `keep` or `top` status and no window anywhere gets a status item. An item live because
    /// of several apps appears once, at the place of the oldest status.
    public static func liveItems(
        statuses: [AppID: AppStatus],
        current: [AppGroupItem],
        elsewhere: [AppGroupItem],
        snapshot: SystemSnapshot,
        fullScreenWindows: [WindowInfo] = []
    ) -> [StripItem] {
        let ordered = statuses
            .filter { !$0.key.isEmpty && $0.value.prominence >= .keep }
            .sorted { ($0.value.startedAt, $0.key) < ($1.value.startedAt, $1.key) }
        guard !ordered.isEmpty else { return [] }
        let byID = snapshot.windowsByID

        func target(for app: AppID) -> StripItem? {
            // Current Space: the item holding the app's front window.
            func front(_ item: AppGroupItem) -> (Int, WindowID)? {
                item.stages.flatMap(\.windowIDs)
                    .compactMap { byID[$0] }
                    .filter { $0.appID == app }
                    .map { ($0.order, $0.id) }
                    .min { $0 < $1 }
            }
            let here = current.compactMap { item in front(item).map { (item, $0) } }
            if let best = here.min(by: { $0.1 < $1.1 }) { return .appGroup(best.0) }
            if let item = current.first(where: { $0.appIDs.contains(app) }) { return .appGroup(item) }
            // Other Spaces: the item holding the app's first window in chooser order.
            let away = elsewhere.filter { $0.appIDs.contains(app) }
            for window in ClickResolver.chooserWindows(for: app, snapshot: snapshot) {
                if let item = away.first(where: { $0.elsewhereWindowIDs.contains(window.id) }) {
                    return .appGroup(item)
                }
            }
            if let item = away.first { return .appGroup(item) }
            // Rule 18: a full-screen window that is an item of its own.
            if let window = fullScreenWindows.first(where: { $0.appID == app }) {
                return .fullScreen(fullScreenItem(window))
            }
            return nil
        }

        var live: [StripItem] = []
        var seen = Set<String>()
        for (app, status) in ordered {
            let item: StripItem
            if status.prominence == .top, let found = target(for: app) {
                item = found
            } else if status.prominence == .top
                || !(snapshot.windows.contains { $0.appID == app }
                    || fullScreenWindows.contains { $0.appID == app })
            {
                let name = snapshot.looseWindows.first { $0.appID == app }?.appName ?? ""
                item = .status(StatusItem(appID: app, appName: name))
            } else {
                continue
            }
            if seen.insert(item.id).inserted { live.append(item) }
        }
        return live
    }

    private static func fullScreenItem(_ window: WindowInfo) -> FullScreenItem {
        FullScreenItem(
            windowID: window.id, appID: window.appID, appName: window.appName,
            spaceID: window.spaceID, title: window.title)
    }

    /// Rule 6a: fills `multiWindowCount`. A single-app item with the multi-window look stands
    /// for every window of its app on every Space; a multi-app item for its stages.
    private static func counted(_ item: StripItem, _ snapshot: SystemSnapshot) -> StripItem {
        guard var group = item.appGroup, group.hasMultiWindowLook else { return item }
        if group.appIDs.count == 1, group.spaceID != nil {
            // An item of one desktop stands for its windows there.
            let own = group.stages.isEmpty
                ? group.elsewhereWindowIDs.count
                : group.stages.reduce(0) { $0 + $1.windowIDs.count }
            group.multiWindowCount = max(2, own)
        } else if group.appIDs.count == 1, let app = group.appIDs.first {
            group.multiWindowCount = max(2, snapshot.windows(of: app).count)
        } else {
            group.multiWindowCount = max(2, group.stages.count)
        }
        return .appGroup(group)
    }

    /// Rule 17: loose windows grouped per app, the app with the front window first.
    public static func looseItems(snapshot: SystemSnapshot) -> [LooseWindowItem] {
        var result: [LooseWindowItem] = []
        var seen = Set<WindowID>()
        for window in snapshot.looseWindows
        where !window.appID.isEmpty && !window.isMinimized && seen.insert(window.id).inserted {
            if let index = result.firstIndex(where: { $0.appID == window.appID }) {
                result[index].windowIDs.append(window.id)
            } else {
                result.append(
                    LooseWindowItem(
                        appID: window.appID, appName: window.appName, windowIDs: [window.id]))
            }
        }
        return result
    }

    /// The window that decides which Space an other-Space item belongs to (its badge and its
    /// pinned group): the front one of its windows. Nil for an item with a stage on this Space.
    public static func homeWindow(of item: AppGroupItem, snapshot: SystemSnapshot) -> WindowInfo? {
        guard item.stages.isEmpty else { return nil }
        if let window = item.elsewhereWindowIDs.lazy.compactMap({ snapshot.window($0) }).first {
            return window
        }
        guard let app = item.appIDs.first else { return nil }
        return ClickResolver.chooserWindows(for: app, snapshot: snapshot).first
    }

    /// Rule 12: items for windows on other Spaces, one per app (or remembered mixed stage) and
    /// desktop, sorted by key, then desktop.
    ///
    /// `elsewhereStages` are remembered stages on other Spaces. One holding several apps becomes
    /// a multi-app item of its desktop (merged by app set like rule 4). Every other window counts
    /// toward a single-app item of its desktop. On the current Space only an app whose windows
    /// here are all minimized, and whose key is not in `excluding`, gets such an item.
    public static func otherSpaceItems(
        snapshot: SystemSnapshot,
        excluding: Set<ItemKey>,
        elsewhereStages: [[WindowID]] = []
    ) -> [AppGroupItem] {
        let currentSpaceID = snapshot.currentSpaceID
        let byID = snapshot.windowsByID
        func precedes(_ a: WindowInfo, _ b: WindowInfo) -> Bool { (a.order, a.id) < (b.order, b.id) }
        struct Slot: Hashable { var key: ItemKey; var space: SpaceID }
        var result: [AppGroupItem] = []

        // Mixed stages elsewhere, merged by app set per desktop.
        var grouped = Set<WindowID>()
        var mixed: [Slot: [[WindowInfo]]] = [:]
        for stage in elsewhereStages {
            let windows = stage.compactMap { byID[$0] }.filter {
                $0.spaceID != currentSpaceID && !$0.isMinimized && !$0.appID.isEmpty
                    && !grouped.contains($0.id)
            }
            guard let space = windows.first?.spaceID,
                  windows.allSatisfy({ $0.spaceID == space }),
                  Set(windows.map(\.appID)).count > 1
            else { continue }
            grouped.formUnion(windows.map(\.id))
            let key = ItemKey(appIDs: windows.map(\.appID))
            mixed[Slot(key: key, space: space), default: []].append(windows.sorted(by: precedes))
        }
        for (slot, stages) in mixed {
            let ordered = stages.sorted { precedes($0[0], $1[0]) }
            var appIDs: [AppID] = []
            for window in ordered.flatMap({ $0 }) where !appIDs.contains(window.appID) {
                appIDs.append(window.appID)
            }
            result.append(
                AppGroupItem(
                    key: slot.key,
                    appIDs: appIDs,
                    stages: [],
                    isActive: false,
                    hasMultiWindowLook: ordered.count > 1,
                    elsewhereWindowIDs: ordered.flatMap { $0 }.map(\.id),
                    spaceID: slot.space
                )
            )
        }

        // Single-app items per desktop from the windows that are not part of a mixed stage.
        let visibleHere = Set(
            snapshot.windows.filter { $0.spaceID == currentSpaceID && !$0.isMinimized }.map(\.appID))
        var bySlot: [Slot: [WindowInfo]] = [:]
        var seen = Set<WindowID>()
        for window in snapshot.windows
        where !window.appID.isEmpty && !grouped.contains(window.id) && seen.insert(window.id).inserted {
            let key = ItemKey(window.appID)
            if window.spaceID == currentSpaceID {
                // A minimized current-Space window yields no current-Space item, so it counts here.
                guard !visibleHere.contains(window.appID), !excluding.contains(key) else { continue }
            }
            bySlot[Slot(key: key, space: window.spaceID), default: []].append(window)
        }
        for (slot, windows) in bySlot {
            let ordered = windows.sorted {
                if $0.isMinimized != $1.isMinimized { return !$0.isMinimized }
                return precedes($0, $1)
            }
            result.append(
                AppGroupItem(
                    key: slot.key,
                    appIDs: slot.key.appIDs,
                    stages: [],
                    isActive: false,
                    // One window is activated directly; several need the chooser.
                    hasMultiWindowLook: ordered.count > 1,
                    elsewhereWindowIDs: ordered.map(\.id),
                    spaceID: slot.space
                )
            )
        }
        return result.sorted { ($0.key, $0.spaceID ?? 0) < ($1.key, $1.spaceID ?? 0) }
    }

    /// Rule 8 ordering.
    public static func recencySorted(
        _ items: [AppGroupItem],
        recencyStamps: [ItemKey: UInt64],
        appFrontOrder: [AppID]
    ) -> [AppGroupItem] {
        recencySorted(items, stamp: { recencyStamps[$0.key] }, appFrontOrder: appFrontOrder)
    }

    /// Rule 8 ordering with the stamp of each item from `stamp` (rule 8 per desktop).
    public static func recencySorted(
        _ items: [AppGroupItem],
        stamp: (AppGroupItem) -> UInt64?,
        appFrontOrder: [AppID]
    ) -> [AppGroupItem] {
        var frontRank: [AppID: Int] = [:]
        for (index, appID) in appFrontOrder.enumerated() where frontRank[appID] == nil {
            frontRank[appID] = index
        }
        func bestRank(_ item: AppGroupItem) -> Int {
            item.appIDs.map { frontRank[$0] ?? Int.max }.min() ?? Int.max
        }
        return items.sorted { lhs, rhs in
            let lhsStamp = stamp(lhs)
            let rhsStamp = stamp(rhs)
            switch (lhsStamp, rhsStamp) {
            case let (l?, r?):
                if l != r { return l > r }
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                let lRank = bestRank(lhs)
                let rRank = bestRank(rhs)
                if lRank != rRank { return lRank < rRank }
            }
            if lhs.key != rhs.key { return lhs.key < rhs.key }
            return (lhs.spaceID ?? 0) < (rhs.spaceID ?? 0)
        }
    }
}

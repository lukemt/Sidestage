import Foundation

public enum StripComposer {
    /// Builds the strip (rules 8-12, 18, 20-22).
    ///
    /// `items` are the current Space's items (`ItemBuilder`), `elsewhere` the items of the
    /// other Spaces (`otherSpaceItems`). `order` is the fixed order of the item keys (rule 11)
    /// and should hold every key shown; `stamps` say when each item was last used on its
    /// desktop (rule 8). `fullScreenWindows` become items of their own (rule 18); `snapshot`
    /// must then not hold them (`SystemSnapshot.withoutFullScreenWindows`), so that no app item
    /// counts them too. `statuses` are the resolved statuses (rule 19): they fill the live
    /// section (rules 20, 22) and keep their items large (rule 21).
    ///
    /// `trueOrderForGroupOf` is the id of an item being dragged (rule 11a): its group is given
    /// in the fixed order as it is, without moving the small items together.
    public static func compose(
        items: [AppGroupItem],
        elsewhere: [AppGroupItem] = [],
        snapshot: SystemSnapshot,
        order: [ItemKey] = [],
        stamps: [PlacedKey: UInt64] = [:],
        settings: SidestageSettings,
        fullScreenWindows: [WindowInfo] = [],
        statuses: [AppID: AppStatus] = [:],
        trueOrderForGroupOf dragged: String? = nil
    ) -> Strip {
        let loose = settings.showLooseWindows ? looseItems(snapshot: snapshot) : []
        let here = snapshot.currentSpaceID
        let grouped = settings.groupByDesktop

        // Current-Space items, de-duplicated by key (first wins).
        var seenCurrent = Set<ItemKey>()
        var current = items.filter { seenCurrent.insert($0.key).inserted }
        var away = elsewhere
        if grouped {
            // Rule 9: they are this desktop's items. Windows elsewhere have items of their own
            // there, so they give no multi-window look here (rule 6).
            for index in current.indices {
                current[index].spaceID = here
                let windows = current[index].stages.reduce(0) { $0 + $1.windowIDs.count }
                let piled = current[index].stages.count > 1 || (!snapshot.stageManagerEnabled && windows > 1)
                if !piled { current[index].hasMultiWindowLook = false }
            }
        } else {
            // Rule 9: one item per key for all desktops together.
            let flat = flatItems(current: current, elsewhere: elsewhere, snapshot: snapshot)
            current = flat.filter { !$0.stages.isEmpty }
            away = flat.filter { $0.stages.isEmpty }
        }

        // Rules 20 and 22: the live section. Its apps leave every group.
        let live = liveItems(
            statuses: statuses, current: current, elsewhere: away, snapshot: snapshot,
            fullScreenWindows: fullScreenWindows)
        let liveKeys = Set(live.compactMap { $0.appGroup?.key })
        let liveFullScreen = Set(live.compactMap { $0.fullScreen?.windowID })
        var seenIDs = Set<String>()
        let candidates = (current + away).filter {
            !liveKeys.contains($0.key) && seenIDs.insert(StripItem.appGroup($0).id).inserted
        }

        // Rule 8: when an item was last used. A desktop's item by its use there; an item
        // standing for all desktops by its newest use anywhere.
        var seenFullScreen = Set<WindowID>()
        let fullScreen = fullScreenWindows.filter {
            !$0.appID.isEmpty && !liveFullScreen.contains($0.id) && seenFullScreen.insert($0.id).inserted
        }
        // A full-screen window has its own stamp, at its own Space (rule 18).
        let fullScreenPlaces = Set(fullScreen.map { PlacedKey(key: ItemKey($0.appID), space: $0.spaceID) })
        var newest: [ItemKey: UInt64] = [:]
        if !grouped {
            for (placed, stamp) in stamps where !fullScreenPlaces.contains(placed) {
                newest[placed.key] = max(newest[placed.key] ?? 0, stamp)
            }
        }
        func stamp(_ item: AppGroupItem) -> UInt64? {
            grouped ? stamps[PlacedKey(key: item.key, space: item.spaceID ?? here)] : newest[item.key]
        }

        // Rule 9a: large, small or hidden, by recency over the whole strip. The active item,
        // an app with a `keep` (or higher) status (rule 21) and a key pinned large are always
        // large; a key pinned small is never hidden.
        let kept = Set(statuses.filter { $0.value.prominence >= .keep }.keys)
        let ranked = recencySorted(candidates, stamp: stamp, appFrontOrder: snapshot.appFrontOrder)
        var entries = ranked.map { item -> (entry: Sizing.Entry, stamp: UInt64?) in
            let pin = settings.pins[item.key]
            let large = item.isActive || pin == .large || item.appIDs.contains(where: kept.contains)
            let entry = Sizing.Entry(
                id: StripItem.appGroup(item).id, floor: large ? .large : pin == .small ? .small : .hidden)
            return (entry, stamp(item))
        }
        // Rule 18: a full-screen window is sized like an app of its own that is kept in the
        // strip (never hidden). It is in use while its Space is shown; one never used ranks last.
        for window in fullScreen {
            let used = stamps[PlacedKey(key: ItemKey(window.appID), space: window.spaceID)]
            let large = (snapshot.currentSpaceIsFullScreen && window.spaceID == here) || kept.contains(window.appID)
            let entry = Sizing.Entry(id: fullScreenItem(window).id, floor: large ? .large : .small)
            let index = used.flatMap { used in entries.firstIndex { ($0.stamp ?? 0) < used } } ?? entries.count
            entries.insert((entry, used), at: index)
        }
        let sizes = Sizing.sizes(
            ranked: entries.map(\.entry), largeCount: settings.effectiveLargeCount,
            smallCount: settings.effectiveSmallCount)
        let smallItems = Set(sizes.filter { $0.value == .small }.keys)
        let hidden = entries.map(\.entry.id).filter { sizes[$0] == .hidden }

        // Rule 9: the groups. One per desktop in the Space order of Mission Control, a
        // full-screen window at the place of its own Space; or one group for everything.
        var groups: [SpaceID: [StripItem]] = [:]
        var fullScreenSpaces = Set<SpaceID>()
        for item in candidates where sizes[StripItem.appGroup(item).id] != .hidden {
            groups[grouped ? item.spaceID ?? here : here, default: []].append(.appGroup(item))
        }
        for window in fullScreen where sizes[fullScreenItem(window).id] != .hidden {
            if grouped, groups[window.spaceID] == nil { fullScreenSpaces.insert(window.spaceID) }
            groups[grouped ? window.spaceID : here, default: []].append(.fullScreen(fullScreenItem(window)))
        }
        // Spaces missing from the Space order: the current one first, then desktops by number.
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
        var shown: [StripItem] = []
        var groupStarts: [Int] = []
        var previous: SpaceID?
        for space in groups.keys.sorted(by: { rank($0) < rank($1) }) {
            // Full-screen windows next to each other form one group.
            let joins = previous.map { fullScreenSpaces.contains($0) } == true
                && fullScreenSpaces.contains(space)
            if !shown.isEmpty && !joins { groupStarts.append(shown.count) }
            let group = groups[space] ?? []
            shown += arrange(
                group: group, small: smallItems, order: order,
                compact: dragged == nil || !group.contains { $0.id == dragged })
            previous = space
        }

        var strip = Strip(
            live: live, items: shown, groupStarts: groupStarts, loose: loose,
            smallItems: smallItems, hidden: hidden)
        for index in strip.live.indices { strip.live[index] = counted(strip.live[index], snapshot) }
        for index in strip.items.indices { strip.items[index] = counted(strip.items[index], snapshot) }
        return strip
    }

    /// Rule 9, one list for all desktops: one item per key from the current Space's items and
    /// the items of the other Spaces.
    ///
    /// A key with an item here keeps that item; its windows elsewhere belong to it (a single
    /// app's item already has the multi-window look for them, rule 6). A key with items on
    /// other Spaces only gets one item for all of them, its windows in the order of the
    /// Spaces. No item is tied to a desktop (`spaceID` nil).
    public static func flatItems(
        current: [AppGroupItem], elsewhere: [AppGroupItem], snapshot: SystemSnapshot
    ) -> [AppGroupItem] {
        var position: [SpaceID: Int] = [:]
        for (index, space) in snapshot.spaceOrder.enumerated() where position[space] == nil {
            position[space] = index
        }
        func place(_ item: AppGroupItem) -> (Int, SpaceID) {
            let space = item.spaceID ?? snapshot.currentSpaceID
            return (position[space] ?? Int.max, space)
        }
        /// The stages an item of another Space stands for (a single-app one: its windows).
        func parts(_ item: AppGroupItem) -> Int {
            item.multiWindowCount > 0 ? item.multiWindowCount : item.appIDs.count > 1 ? 1 : item.elsewhereWindowIDs.count
        }
        var byKey: [ItemKey: [AppGroupItem]] = [:]
        for item in elsewhere { byKey[item.key, default: []].append(item) }

        var result: [AppGroupItem] = []
        var seen = Set<ItemKey>()
        for var item in current where seen.insert(item.key).inserted {
            item.spaceID = nil
            // Stages of the same apps remembered on other Spaces count toward the pile.
            if item.appIDs.count > 1, let others = byKey[item.key] {
                item.hasMultiWindowLook = true
                item.multiWindowCount = item.stages.count + others.reduce(0) { $0 + parts($1) }
            }
            result.append(item)
        }
        for key in byKey.keys.sorted() where seen.insert(key).inserted {
            let members = (byKey[key] ?? []).sorted { place($0) < place($1) }
            guard var item = members.first else { continue }
            let count = members.reduce(0) { $0 + parts($1) }
            item.spaceID = nil
            item.elsewhereWindowIDs = members.flatMap(\.elsewhereWindowIDs)
            item.hasMultiWindowLook = count > 1
            item.multiWindowCount = item.appIDs.count > 1 && count > 1 ? count : 0
            result.append(item)
        }
        return result
    }

    /// One group in the order it is drawn: sorted by the fixed order (rule 11), then, when
    /// `compact`, its small items moved together two per line (rule 9a, `SmallPlacement`).
    ///
    /// A full-screen item stands directly after the item of its app, or where that item would
    /// be. Keys missing from `order` come last, by key.
    public static func arrange(
        group: [StripItem], small: Set<String>, order: [ItemKey], compact: Bool = true
    ) -> [StripItem] {
        var index: [ItemKey: Int] = [:]
        for (place, key) in order.enumerated() where index[key] == nil { index[key] = place }
        func place(_ item: StripItem) -> (Int, ItemKey, Int, WindowID) {
            switch item {
            case .appGroup(let group):
                return (index[group.key] ?? Int.max, group.key, 0, 0)
            case .fullScreen(let window):
                let key = ItemKey(window.appID)
                return (index[key] ?? Int.max, key, 1, window.windowID)
            case .status(let status):
                let key = ItemKey(status.appID)
                return (index[key] ?? Int.max, key, 2, 0)
            }
        }
        let sorted = group.sorted { place($0) < place($1) }
        guard compact else { return sorted }
        return SmallPlacement.lines(small: sorted.map { small.contains($0.id) }).flatMap { $0 }.map { sorted[$0] }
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

    /// Rule 6a: fills `multiWindowCount` where it is not set yet. A single-app item with the
    /// multi-window look stands for every window of its app on every Space; a multi-app item
    /// for its stages.
    private static func counted(_ item: StripItem, _ snapshot: SystemSnapshot) -> StripItem {
        guard var group = item.appGroup, group.hasMultiWindowLook, group.multiWindowCount == 0
        else { return item }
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

    /// The window that decides which Space an other-Space item belongs to (its badge): the
    /// front one of its windows. Nil for an item with a stage on this Space.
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
            var item = AppGroupItem(
                key: slot.key,
                appIDs: appIDs,
                stages: [],
                isActive: false,
                hasMultiWindowLook: ordered.count > 1,
                elsewhereWindowIDs: ordered.flatMap { $0 }.map(\.id),
                spaceID: slot.space
            )
            // Rule 6a: the stages cannot be read back from the windows.
            if ordered.count > 1 { item.multiWindowCount = ordered.count }
            result.append(item)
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

    /// Rule 8: `items` most recently used first. `stamp` gives the stamp of an item; items
    /// without one come after, by the front-to-back order of their apps, then by key.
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

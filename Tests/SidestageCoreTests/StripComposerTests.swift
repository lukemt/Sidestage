import Foundation
import Testing
@testable import SidestageCore

@Suite struct StripComposerTests {
    // MARK: - Helpers

    private static let currentSpace: SpaceID = 1
    private static let otherSpace: SpaceID = 2
    private static let fullScreenSpace: SpaceID = 3

    private func item(_ apps: [AppID], windowID: WindowID = 0) -> AppGroupItem {
        AppGroupItem(
            key: ItemKey(appIDs: apps),
            appIDs: apps,
            stages: [StageGroup(windowIDs: [windowID], isActive: false)],
            isActive: false,
            hasMultiWindowLook: false
        )
    }

    private func window(
        _ id: WindowID,
        _ app: AppID,
        space: SpaceID,
        order: Int = 0,
        minimized: Bool = false
    ) -> WindowInfo {
        WindowInfo(
            id: id,
            appID: app,
            appName: app,
            spaceID: space,
            spaceKind: space == Self.fullScreenSpace ? .fullscreen : .user,
            order: order,
            isMinimized: minimized
        )
    }

    private func snapshot(
        fullScreen: Bool = false,
        windows: [WindowInfo] = [],
        front: [AppID] = []
    ) -> SystemSnapshot {
        SystemSnapshot(
            currentSpaceID: Self.currentSpace,
            currentSpaceIsFullScreen: fullScreen,
            windows: windows,
            appFrontOrder: front
        )
    }


    private func settings(
        large: Int = SidestageSettings.defaultLargeCount,
        small: Int = SidestageSettings.defaultSmallCount,
        grouped: Bool = false,
        pins: [ItemKey: PinLevel] = [:]
    ) -> SidestageSettings {
        SidestageSettings(groupByDesktop: grouped, largeCount: large, smallCount: small, pins: pins)
    }

    private func key(_ apps: AppID...) -> ItemKey {
        ItemKey(appIDs: apps)
    }

    private func order(_ apps: AppID...) -> [ItemKey] {
        apps.map { ItemKey($0) }
    }

    /// The keys of the app items, in the order given.
    private func keys(_ items: [StripItem]) -> [String] {
        items.compactMap { $0.appGroup?.key.rawValue }
    }

    private func ids(_ items: [StripItem]) -> [String] { items.map(\.id) }

    /// Stamps on `space`, the first app the most recently used.
    private func stamps(_ apps: AppID..., space: SpaceID = StripComposerTests.currentSpace) -> [PlacedKey: UInt64] {
        var result: [PlacedKey: UInt64] = [:]
        for (index, app) in apps.enumerated() {
            result[PlacedKey(key: ItemKey(app), space: space)] = UInt64(100 - index)
        }
        return result
    }

    private func placed(_ stamps: [(AppID, SpaceID, UInt64)]) -> [PlacedKey: UInt64] {
        Dictionary(uniqueKeysWithValues: stamps.map { (PlacedKey(key: key($0.0), space: $0.1), $0.2) })
    }

    /// Composes like the engine does: the items of the other Spaces come from the snapshot.
    private func compose(
        _ snap: SystemSnapshot = SystemSnapshot(currentSpaceID: StripComposerTests.currentSpace),
        items: [AppGroupItem] = [], order: [ItemKey] = [], stamps: [PlacedKey: UInt64] = [:],
        settings: SidestageSettings = SidestageSettings(),
        fullScreen: [WindowInfo] = [], statuses: [AppID: AppStatus] = [:], dragged: String? = nil
    ) -> Strip {
        StripComposer.compose(
            items: items,
            elsewhere: StripComposer.otherSpaceItems(snapshot: snap, excluding: Set(items.map(\.key))),
            snapshot: snap, order: order, stamps: stamps, settings: settings,
            fullScreenWindows: fullScreen, statuses: statuses, trueOrderForGroupOf: dragged)
    }

    /// Items a…e on this Space, each with one window.
    private var five: [AppGroupItem] {
        ["a", "b", "c", "d", "e"].enumerated().map { item([$1], windowID: WindowID($0 + 1)) }
    }

    // MARK: - Basics

    @Test func nothingGivesAnEmptyStrip() {
        let strip = compose()
        #expect(strip == Strip.empty)
        #expect(strip.isEmpty)
    }

    @Test func anItemOfAllDesktopsIsPassedThrough() {
        var active = item(["a.app"], windowID: 7)
        active.isActive = true
        active.hasMultiWindowLook = true
        let strip = compose(items: [active])
        // Unchanged except for the window count the multi-window look stands for (rule 6a).
        active.multiWindowCount = 2
        #expect(strip.items == [.appGroup(active)])
        #expect(ids(strip.items) == ["app:a.app"])
        #expect(strip.smallItems.isEmpty && strip.hidden.isEmpty && strip.groupStarts.isEmpty)
    }

    @Test func duplicateItemKeysAppearOnce() {
        let first = item(["a.app"], windowID: 1)
        let second = item(["a.app"], windowID: 2)
        let strip = compose(items: [first, second, item(["b.app"])])
        #expect(strip.items == [.appGroup(first), .appGroup(item(["b.app"]))])
    }

    @Test func groupedCurrentItemsBelongToThisDesktop() {
        var single = item(["a.app"], windowID: 7)
        single.hasMultiWindowLook = true
        let shown = compose(items: [single], settings: settings(grouped: true)).items.first
        // Rule 9: an item of this desktop; rule 6: one stage here is no pile, even when the
        // app has windows elsewhere (they have items of their own).
        #expect(shown?.appGroup?.spaceID == Self.currentSpace)
        #expect(shown?.appGroup?.hasMultiWindowLook == false)
        #expect(shown?.id == "app:a.app@1")
    }

    // MARK: - The fixed order (rule 11)

    @Test func itemsStandInTheFixedOrderWhateverWasUsedLast() {
        let fixed = order("c", "e", "a", "d", "b")
        let expected = ["app:c", "app:e", "app:a", "app:d", "app:b"]
        #expect(ids(compose(items: five, order: fixed).items) == expected)
        #expect(ids(compose(items: five, order: fixed, stamps: stamps("b", "d", "a")).items) == expected)
        #expect(ids(compose(items: five.reversed(), order: fixed, stamps: stamps("e")).items) == expected)
    }

    @Test func keysMissingFromTheOrderComeLastByKey() {
        #expect(ids(compose(items: five, order: order("d", "b")).items)
            == ["app:d", "app:b", "app:a", "app:c", "app:e"])
        // A key listed twice counts at its first place; a key without an item is skipped.
        #expect(ids(compose(items: five, order: order("e", "ghost", "a", "e")).items)
            == ["app:e", "app:a", "app:b", "app:c", "app:d"])
    }

    @Test func multiAppItemStandsAtItsOwnKeysPlace() {
        let pair = item(["x", "y"], windowID: 9)
        let strip = compose(items: [item(["x"], windowID: 1), pair, item(["z"], windowID: 2)],
            order: [key("x"), key("x", "y"), key("z")])
        #expect(ids(strip.items) == ["app:x", "app:x+y", "app:z"])
    }

    // MARK: - Large, small, hidden (rule 9a)

    @Test func theMostRecentAreLargeTheNextSmallTheRestHidden() {
        let strip = compose(
            items: five, order: order("a", "b", "c", "d", "e"),
            stamps: stamps("b", "a", "d", "c", "e"), settings: settings(large: 2, small: 2))
        #expect(ids(strip.items) == ["app:a", "app:b", "app:c", "app:d"])
        #expect(strip.smallItems == ["app:c", "app:d"])
        #expect(strip.hidden == ["app:e"])
    }

    @Test func aHiddenItemComesBackAtItsPlace() {
        let fixed = order("a", "b", "c", "d", "e")
        let two = settings(large: 2, small: 0)
        #expect(ids(compose(items: five, order: fixed, stamps: stamps("a", "b"), settings: two).items)
            == ["app:a", "app:b"])
        #expect(ids(compose(items: five, order: fixed, stamps: stamps("e", "a", "b"), settings: two).items)
            == ["app:a", "app:e"])
        #expect(ids(compose(items: five, order: fixed, stamps: stamps("c", "e", "a", "b"), settings: two).items)
            == ["app:c", "app:e"])
    }

    @Test func theActiveItemIsLargeWhateverItsRank() {
        var items = five
        items[4].isActive = true
        let strip = compose(
            items: items, order: order("a", "b", "c", "d", "e"),
            stamps: stamps("a", "b", "c", "d", "e"), settings: settings(large: 1, small: 1))
        // It takes the one large place; the most recent other item is small.
        #expect(ids(strip.items) == ["app:a", "app:e"])
        #expect(strip.smallItems == ["app:a"])
        #expect(strip.hidden == ["app:b", "app:c", "app:d"])
    }

    @Test func aKeepStatusForcesLargeANormalOneDoesNot() {
        let snap = snapshot(windows: (1...5).map { window(WindowID($0), ["a", "b", "c", "d", "e"][$0 - 1], space: Self.currentSpace) })
        func strip(_ prominence: StatusProminence) -> Strip {
            compose(
                snap, items: five, order: order("a", "b", "c", "d", "e"),
                stamps: stamps("a", "b", "c", "d", "e"), settings: settings(large: 1, small: 1),
                statuses: ["e": live("sound", prominence)])
        }
        let kept = strip(.keep)
        #expect(kept.live.isEmpty)
        #expect(ids(kept.items) == ["app:a", "app:e"] && kept.smallItems == ["app:a"])
        let normal = strip(.normal)
        #expect(ids(normal.items) == ["app:a", "app:b"] && normal.smallItems == ["app:b"])
    }

    @Test func aKeptAppKeepsItsMultiAppItemLarge() {
        let pair = item(["x", "y"], windowID: 9)
        let snap = snapshot(windows: [window(9, "x", space: Self.currentSpace), window(8, "y", space: Self.currentSpace)])
        let strip = compose(
            snap, items: five + [pair], stamps: stamps("a", "b"), settings: settings(large: 1, small: 0),
            statuses: ["y": live("sound", .keep)])
        #expect(ids(strip.items) == ["app:x+y"])
    }

    @Test func pinsKeepAnItemInTheStripOrLarge() {
        let fixed = order("a", "b", "c", "d", "e")
        let recent = stamps("a", "b", "c", "d", "e")
        // Pinned small: never hidden, and it uses the small place.
        let small = compose(
            items: five, order: fixed, stamps: recent,
            settings: settings(large: 1, small: 1, pins: [key("e"): .small]))
        #expect(ids(small.items) == ["app:a", "app:e"] && small.smallItems == ["app:e"])
        #expect(small.hidden == ["app:b", "app:c", "app:d"])
        // Pinned large: never small, and it uses the large place.
        let large = compose(
            items: five, order: fixed, stamps: recent,
            settings: settings(large: 1, small: 1, pins: [key("e"): .large]))
        #expect(ids(large.items) == ["app:a", "app:e"] && large.smallItems == ["app:a"])
        // A pin gives a guarantee, no limit: pinned small and used last is large.
        let used = compose(
            items: five, order: fixed, stamps: recent,
            settings: settings(large: 1, small: 1, pins: [key("a"): .small]))
        #expect(ids(used.items) == ["app:a", "app:b"] && used.smallItems == ["app:b"])
        // More pins than places: every pin keeps its guarantee.
        let many = compose(
            items: five, order: fixed, stamps: recent,
            settings: settings(large: 1, small: 0, pins: [key("c"): .large, key("d"): .large, key("e"): .small]))
        #expect(ids(many.items) == ["app:c", "app:d", "app:e"] && many.smallItems == ["app:e"])
    }

    @Test func itemsNeverUsedRankByTheFrontOrderOfTheirApps() {
        let strip = compose(
            snapshot(front: ["d", "c", "b", "a"]), items: Array(five.prefix(4)),
            settings: settings(large: 1, small: 1))
        #expect(ids(strip.items) == ["app:c", "app:d"])
        #expect(strip.smallItems == ["app:c"])
        #expect(strip.hidden == ["app:b", "app:a"])
        // A used item ranks before every unused one.
        let used = compose(
            snapshot(front: ["d", "c", "b", "a"]), items: Array(five.prefix(4)), stamps: stamps("a"),
            settings: settings(large: 1, small: 1))
        #expect(ids(used.items) == ["app:a", "app:d"] && used.smallItems == ["app:d"])
    }

    @Test func aCountOfZeroSmallItemsHidesTheRest() {
        let strip = compose(items: five, stamps: stamps("a", "b"), settings: settings(large: 2, small: 0))
        #expect(ids(strip.items) == ["app:a", "app:b"])
        #expect(strip.smallItems.isEmpty && strip.hidden.count == 3)
    }

    // MARK: - Where the small items stand (rule 9a)

    @Test func smallItemsPairInTheMiddleOfTheLargeOnesBetweenThem() {
        let four = Array(five.prefix(4))
        let fixed = order("a", "b", "c", "d")
        let two = settings(large: 2, small: 2)
        // a and c large, b and d small: the pair stands between a and c.
        let first = compose(items: four, order: fixed, stamps: stamps("a", "c"), settings: two)
        #expect(ids(first.items) == ["app:a", "app:b", "app:d", "app:c"])
        #expect(first.smallItems == ["app:b", "app:d"])
        // b and c large, a and d small: the pair stands between b and c.
        let second = compose(items: four, order: fixed, stamps: stamps("b", "c"), settings: two)
        #expect(ids(second.items) == ["app:b", "app:a", "app:d", "app:c"])
        #expect(second.smallItems == ["app:a", "app:d"])
    }

    @Test func aDraggedItemsGroupIsInItsTrueOrder() {
        let four = Array(five.prefix(4))
        let fixed = order("a", "b", "c", "d")
        let strip = compose(
            items: four, order: fixed, stamps: stamps("a", "c"), settings: settings(large: 2, small: 2),
            dragged: "app:c")
        #expect(ids(strip.items) == ["app:a", "app:b", "app:c", "app:d"])
        #expect(strip.smallItems == ["app:b", "app:d"])
        // An id that is not shown changes nothing.
        let other = compose(
            items: four, order: fixed, stamps: stamps("a", "c"), settings: settings(large: 2, small: 2),
            dragged: "app:ghost")
        #expect(ids(other.items) == ["app:a", "app:b", "app:d", "app:c"])
    }

    // MARK: - One list for all desktops (rule 9)

    /// Desktop 1 (here): a, b, c, d; desktop 2: a, e, f, g.
    private var twoDesktops: (SystemSnapshot, [AppGroupItem]) {
        let snap = snapshot(windows: [
            window(1, "a", space: Self.currentSpace, order: 0),
            window(2, "b", space: Self.currentSpace, order: 1),
            window(3, "c", space: Self.currentSpace, order: 2),
            window(4, "d", space: Self.currentSpace, order: 3),
            away(5, "a", space: 2, index: 2),
            away(6, "e", space: 2, index: 2),
            away(7, "f", space: 2, index: 2),
            away(8, "g", space: 2, index: 2),
        ])
        let here = ["a", "b", "c", "d"].enumerated().map { item([$1], windowID: WindowID($0 + 1)) }
        return (snap, here)
    }

    private func away(_ id: WindowID, _ app: AppID, space: SpaceID, index: Int?) -> WindowInfo {
        WindowInfo(
            id: id, appID: app, appName: app, spaceID: space,
            spaceKind: index == nil ? .fullscreen : .user, order: 0, spaceIndex: index)
    }

    @Test func oneItemPerKeyForAllDesktops() {
        let (snap, here) = twoDesktops
        let strip = compose(snap, items: here, order: order("g", "a", "f", "b", "e", "c", "d"), settings: settings(large: 20))
        #expect(ids(strip.items) == ["app:g", "app:a", "app:f", "app:b", "app:e", "app:c", "app:d"])
        #expect(strip.groupStarts.isEmpty)
        #expect(strip.items.allSatisfy { $0.appGroup?.spaceID == nil })
    }

    @Test func anItemOfAllDesktopsStandsForItsWindowsOnEachOfThem() {
        let snap = snapshot(windows: [
            window(1, "a", space: Self.currentSpace),
            away(2, "a", space: 20, index: 2),
            away(3, "e", space: 30, index: 3),
            away(4, "e", space: 20, index: 2),
            away(5, "one", space: 30, index: 3),
        ])
        var a = item(["a"], windowID: 1)
        a.hasMultiWindowLook = true   // rule 6: the app has a window on another Space
        let groups = compose(snap, items: [a]).items.compactMap(\.appGroup)
        #expect(groups.map(\.key.rawValue) == ["a", "e", "one"])
        // The item with a stage here keeps it.
        #expect(groups[0].stages.count == 1 && groups[0].hasMultiWindowLook && groups[0].multiWindowCount == 2)
        // Windows on two desktops: one item, the windows in the order of the desktops.
        #expect(groups[1].stages.isEmpty && groups[1].elsewhereWindowIDs == [4, 3])
        #expect(groups[1].hasMultiWindowLook && groups[1].multiWindowCount == 2)
        #expect(StripComposer.homeWindow(of: groups[1], snapshot: snap)?.id == 4)
        // One window elsewhere: a click activates it directly.
        #expect(!groups[2].hasMultiWindowLook)
        #expect(ClickResolver.resolve(groups[2], snapshot: snap, mode: .automatic) == .activateWindow(5))
        #expect(StripComposer.homeWindow(of: item(["x.app"], windowID: 9), snapshot: snap) == nil)
    }

    @Test func mixedStagesOnSeveralDesktopsAreOneItem() {
        let snap = snapshot(windows: [
            away(10, "a", space: 20, index: 2), away(11, "b", space: 20, index: 2),
            away(12, "a", space: 30, index: 3), away(13, "b", space: 30, index: 3),
        ])
        let elsewhere = StripComposer.otherSpaceItems(
            snapshot: snap, excluding: [], elsewhereStages: [[10, 11], [12, 13]])
        let flat = StripComposer.flatItems(current: [], elsewhere: elsewhere, snapshot: snap)
        #expect(flat.map(\.key) == [key("a", "b")])
        #expect(flat[0].elsewhereWindowIDs == [10, 11, 12, 13])
        #expect(flat[0].hasMultiWindowLook && flat[0].multiWindowCount == 2 && flat[0].spaceID == nil)
    }

    @Test func recencyOfAnItemOfAllDesktopsIsItsNewestUseAnywhere() {
        let (snap, here) = twoDesktops
        let one = settings(large: 1, small: 1)
        let strip = compose(snap, items: here, stamps: placed([("e", 2, 50), ("b", 1, 10)]), settings: one)
        #expect(ids(strip.items) == ["app:b", "app:e"] && strip.smallItems == ["app:b"])
        // a was used on desktop 2 last: its one item is the most recent.
        let lifted = compose(
            snap, items: here, stamps: placed([("e", 2, 50), ("b", 1, 10), ("a", 2, 99), ("a", 1, 1)]),
            settings: one)
        #expect(ids(lifted.items) == ["app:a", "app:e"] && lifted.smallItems == ["app:e"])
    }

    @Test func fullScreenCurrentSpaceShowsTheSameList() {
        // Rule 13: every app is on another Space.
        let snap = snapshot(fullScreen: true, windows: [
            window(1, "a.app", space: Self.otherSpace), window(2, "b.app", space: Self.otherSpace),
        ])
        let strip = compose(snap, order: order("b.app", "a.app"))
        #expect(keys(strip.items) == ["b.app", "a.app"])
        #expect(strip.items[1].appGroup?.elsewhereWindowIDs == [1])
    }

    // MARK: - One group per desktop (rule 9)

    @Test func groupsFollowTheDesktopsAndEachIsInTheFixedOrder() {
        let snap = snapshot(windows: [
            window(1, "here1.app", space: Self.currentSpace),
            window(2, "here2.app", space: Self.currentSpace),
            away(3, "three.app", space: 30, index: 3),
            away(4, "two-b.app", space: 20, index: 2),
            away(6, "two-a.app", space: 20, index: 2),
        ])
        let here = [item(["here1.app"], windowID: 1), item(["here2.app"], windowID: 2)]
        // The order deliberately mixes the desktops.
        let fixed = order("three.app", "here2.app", "two-b.app", "here1.app", "two-a.app")
        let strip = compose(snap, items: here, order: fixed, settings: settings(grouped: true))
        #expect(keys(strip.items) == [
            "here2.app", "here1.app",   // this desktop
            "two-b.app", "two-a.app",   // Desktop 2
            "three.app",                // Desktop 3
        ])
        #expect(strip.groupStarts == [2, 4])
        #expect(strip.groupRange(containing: 0) == 0..<2)
        #expect(strip.groupRange(containing: 3) == 2..<4)
        #expect(strip.groupRange(containing: 4) == 4..<5)
    }

    @Test func theFirstGroupNeverStartsWithAGap() {
        // Nothing on this Space: the first other desktop is the top of the strip.
        let snap = snapshot(windows: [
            away(3, "three.app", space: 30, index: 3),
            away(4, "two.app", space: 20, index: 2),
        ])
        let strip = compose(snap, order: order("three.app", "two.app"), settings: settings(grouped: true))
        #expect(keys(strip.items) == ["two.app", "three.app"])
        #expect(strip.groupStarts == [1])
    }

    @Test func anAppOnSeveralDesktopsHasAnItemInTheGroupOfEach() {
        let snap = snapshot(windows: [
            away(3, "multi.app", space: 30, index: 3),
            away(4, "multi.app", space: 20, index: 2),
            away(5, "two.app", space: 20, index: 2),
        ])
        let strip = compose(snap, order: order("multi.app", "two.app"), settings: settings(grouped: true))
        let multis = strip.items.compactMap(\.appGroup).filter { $0.key == ItemKey("multi.app") }
        // One item on each desktop, each standing for its window there.
        #expect(multis.map(\.spaceID) == [20, 30])
        #expect(multis.map(\.elsewhereWindowIDs) == [[4], [3]])
        for multi in multis {
            #expect(StripComposer.homeWindow(of: multi, snapshot: snap)?.spaceID == multi.spaceID)
        }
        #expect(ids(strip.items) == ["app:multi.app@20", "app:two.app@20", "app:multi.app@30"])
        #expect(strip.groupStarts == [2])
    }

    @Test func groupsFollowTheSpaceOrderWithTheCurrentSpaceInPlace() {
        // Mission Control order: Desktop 1 (id 20), full screen (99), current (1), Desktop 3 (30).
        let windows = [
            window(1, "here.app", space: Self.currentSpace),
            away(3, "three.app", space: 30, index: 3),
            away(4, "one.app", space: 20, index: 1),
        ]
        let full = away(5, "full.app", space: 99, index: nil)
        let snap = SystemSnapshot(
            currentSpaceID: Self.currentSpace, windows: windows, spaceOrder: [20, 99, 1, 30])
        let strip = compose(
            snap, items: [item(["here.app"], windowID: 1)], settings: settings(grouped: true),
            fullScreen: [full])
        let expected = ["app:one.app@20", "fullscreen:5", "app:here.app@1", "app:three.app@30"]
        #expect(ids(strip.items) == expected)
        #expect(strip.groupStarts == [1, 2, 3])

        // The same Spaces seen from Desktop 3: nothing moves.
        let moved = SystemSnapshot(currentSpaceID: 30, windows: windows, spaceOrder: [20, 99, 1, 30])
        let there = AppGroupItem(
            key: ItemKey("three.app"), appIDs: ["three.app"],
            stages: [StageGroup(windowIDs: [3], isActive: true)], isActive: true,
            hasMultiWindowLook: false)
        let after = compose(moved, items: [there], settings: settings(grouped: true), fullScreen: [full])
        #expect(ids(after.items) == expected)
        #expect(after.groupStarts == strip.groupStarts)
    }

    @Test func theBudgetIsOneForAllGroups() {
        let (snap, here) = twoDesktops
        let two = settings(large: 2, small: 0, grouped: true)
        let both = compose(snap, items: here, stamps: placed([("b", 1, 9), ("g", 2, 8)]), settings: two)
        #expect(ids(both.items) == ["app:b@1", "app:g@2"])
        #expect(both.groupStarts == [1])
        #expect(both.hidden.count == 6)
        // A group whose items are all hidden is not drawn.
        let one = compose(snap, items: here, stamps: placed([("b", 1, 9), ("c", 1, 8)]), settings: two)
        #expect(ids(one.items) == ["app:b@1", "app:c@1"])
        #expect(one.groupStarts.isEmpty)
    }

    @Test func recencyOfADesktopsItemIsItsUseThere() {
        let (snap, here) = twoDesktops
        // Using a on desktop 1 does not lift a on desktop 2.
        let strip = compose(
            snap, items: here, stamps: placed([("a", 1, 100), ("e", 2, 5)]),
            settings: settings(large: 2, small: 0, grouped: true))
        #expect(ids(strip.items) == ["app:a@1", "app:e@2"])
    }

    @Test func eachGroupPlacesItsOwnSmallItems() {
        let (snap, here) = twoDesktops
        // Large: a and c here, f there. Small: b and d here, e and g there.
        let strip = compose(
            snap, items: here, order: order("a", "b", "c", "d", "e", "f", "g"),
            stamps: placed([("a", 1, 9), ("c", 1, 8), ("f", 2, 7), ("b", 1, 6), ("d", 1, 5), ("e", 2, 4), ("g", 2, 3)]),
            settings: settings(large: 3, small: 4, grouped: true))
        #expect(ids(strip.items) == [
            "app:a@1", "app:b@1", "app:d@1", "app:c@1",
            "app:e@2", "app:g@2", "app:f@2",
        ])
        #expect(strip.groupStarts == [4])
        #expect(strip.smallItems == ["app:b@1", "app:d@1", "app:e@2", "app:g@2"])
        #expect(strip.hidden == ["app:a@2"])
        // Rule 11a: only the group of the dragged item is in its true order.
        let dragged = compose(
            snap, items: here, order: order("a", "b", "c", "d", "e", "f", "g"),
            stamps: placed([("a", 1, 9), ("c", 1, 8), ("f", 2, 7), ("b", 1, 6), ("d", 1, 5), ("e", 2, 4), ("g", 2, 3)]),
            settings: settings(large: 3, small: 4, grouped: true), dragged: "app:f@2")
        #expect(ids(dragged.items) == [
            "app:a@1", "app:b@1", "app:d@1", "app:c@1",
            "app:e@2", "app:f@2", "app:g@2",
        ])
    }

    // MARK: - Other-Space items (rule 12)

    @Test func otherSpaceItemRules() {
        let snap = snapshot(windows: [
            window(1, "both.app", space: Self.currentSpace),
            window(2, "both.app", space: Self.otherSpace),
            window(3, "min.app", space: Self.currentSpace, minimized: true),
            window(4, "min.app", space: Self.otherSpace),
            window(5, "two.app", space: Self.otherSpace, order: 0),
            window(6, "two.app", space: Self.otherSpace, order: 1),
            window(7, "", space: Self.otherSpace),
        ])
        let result = StripComposer.otherSpaceItems(snapshot: snap, excluding: [])
        // One item per app and desktop: an app visible here still has its item on the other
        // desktop; a minimized window here gives an item here.
        let ids = { (items: [AppGroupItem]) in items.map { StripItem.appGroup($0).id } }
        #expect(ids(result) == ["app:both.app@2", "app:min.app@1", "app:min.app@2", "app:two.app@2"])
        #expect(result[1].elsewhereWindowIDs == [3])
        #expect(result[2].elsewhereWindowIDs == [4])
        // Several windows on one desktop need the chooser.
        #expect(result[3].hasMultiWindowLook)
        #expect(!result[2].hasMultiWindowLook)
        // `excluding` names keys that already have an item on this desktop.
        #expect(ids(StripComposer.otherSpaceItems(snapshot: snap, excluding: [ItemKey("min.app")]))
            == ["app:both.app@2", "app:min.app@2", "app:two.app@2"])
        #expect(StripComposer.otherSpaceItems(snapshot: snapshot(), excluding: []).isEmpty)
    }

    @Test func mixedStageElsewhereIsOneMultiAppItem() {
        let snap = snapshot(windows: [
            window(10, "a.app", space: Self.otherSpace, order: 1),
            window(11, "b.app", space: Self.otherSpace, order: 0),
            window(12, "c.app", space: Self.otherSpace, order: 2),
            window(13, "a.app", space: Self.otherSpace, order: 3),
        ])
        let result = StripComposer.otherSpaceItems(
            snapshot: snap, excluding: [], elsewhereStages: [[11, 10]])
        #expect(result.map(\.key) == [ItemKey("a.app"), ItemKey(appIDs: ["a.app", "b.app"]), ItemKey("c.app")])
        // The loose window of a grouped app stays its own item.
        #expect(result[0].elsewhereWindowIDs == [13] && !result[0].hasMultiWindowLook)
        #expect(result[1].appIDs == ["b.app", "a.app"])
        #expect(result[1].elsewhereWindowIDs == [11, 10])
        #expect(ClickResolver.resolve(result[1], snapshot: snap, mode: .automatic) == .activateWindow(11))
        // A single-app stage elsewhere is not a group.
        let single = StripComposer.otherSpaceItems(snapshot: snap, excluding: [], elsewhereStages: [[10, 13]])
        #expect(single.map(\.key) == [ItemKey("a.app"), ItemKey("b.app"), ItemKey("c.app")])
    }

    @Test func trackerRemembersStagesAfterSpaceSwitch() {
        var engine = StripEngine()
        let onSpace2 = SystemSnapshot(
            currentSpaceID: Self.otherSpace,
            windows: [
                window(10, "a.app", space: Self.otherSpace, order: 0),
                window(11, "b.app", space: Self.otherSpace, order: 1),
                window(12, "c.app", space: Self.otherSpace, order: 2),
            ],
            axStages: [[12]], activeStage: [10, 11])
        _ = engine.update(snapshot: onSpace2, settings: .default)
        var back = onSpace2
        back.currentSpaceID = Self.currentSpace
        back.axStages = []
        back.activeStage = []
        for grouped in [false, true] {
            let out = engine.update(snapshot: back, settings: settings(grouped: grouped))
            #expect(Set(keys(out.strip.items)) == ["a.app+b.app", "c.app"])
        }
    }

    // MARK: - Recency (rule 8)

    @Test func recencySortedIsTotalAndDeterministic() {
        let items = [item(["d.app"]), item(["c.app"]), item(["b.app"]), item(["a.app"])]
        let stamps: [ItemKey: UInt64] = [key("b.app"): 4]
        let front = ["d.app", "a.app"]
        let first = StripComposer.recencySorted(items, stamp: { stamps[$0.key] }, appFrontOrder: front)
        let second = StripComposer.recencySorted(
            items.reversed(), stamp: { stamps[$0.key] }, appFrontOrder: front)
        #expect(first == second)
        // Used items newest first, then by the front order of the apps, then by key.
        #expect(first.map(\.key.rawValue) == ["b.app", "d.app", "a.app", "c.app"])
        #expect(StripComposer.recencySorted([], stamp: { _ in nil }, appFrontOrder: []).isEmpty)
    }

    @Test func aMultiAppItemRanksByItsFrontmostApp() {
        let multi = item(["c.app", "b.app"])
        let single = item(["a.app"])
        let sorted = StripComposer.recencySorted(
            [single, multi], stamp: { _ in nil }, appFrontOrder: ["z.app", "b.app", "a.app", "c.app"])
        #expect(sorted.map(\.key.rawValue) == ["b.app+c.app", "a.app"])
    }

    // MARK: - Rule 6a and rule 17

    @Test func multiWindowCountIsTheAppsWindowCount() {
        var two = item(["A"], windowID: 1)
        two.hasMultiWindowLook = true
        var three = item(["B"], windowID: 3)
        three.hasMultiWindowLook = true
        let single = item(["C"], windowID: 6)
        let snap = snapshot(windows: [
            window(1, "A", space: Self.currentSpace), window(2, "A", space: Self.otherSpace),
            window(3, "B", space: Self.currentSpace), window(4, "B", space: Self.currentSpace),
            window(5, "B", space: Self.otherSpace), window(6, "C", space: Self.currentSpace),
        ])
        let strip = compose(snap, items: [two, three, single])
        let counts = Dictionary(
            uniqueKeysWithValues: strip.allItems.compactMap(\.appGroup).map { ($0.key.rawValue, $0.multiWindowCount) })
        #expect(counts == ["A": 2, "B": 3, "C": 0])
    }

    @Test func looseWindowsBecomeOneItemPerAppFrontFirst() {
        var snap = SystemSnapshot(currentSpaceID: Self.currentSpace)
        snap.looseWindows = [
            window(10, "menu.one", space: Self.currentSpace, order: 0),
            window(11, "menu.two", space: Self.currentSpace, order: 1),
            window(12, "menu.one", space: Self.currentSpace, order: 2),
            window(13, "menu.two", space: Self.currentSpace, order: 3, minimized: true),
        ]
        let on = compose(snap)
        #expect(on.loose.map(\.appID) == ["menu.one", "menu.two"])
        #expect(on.loose.map(\.windowIDs) == [[10, 12], [11]])
        #expect(on.loose.map(\.id) == ["loose:menu.one", "loose:menu.two"])
        #expect(on.items.isEmpty && !on.isEmpty)

        #expect(compose(snap, settings: SidestageSettings(showLooseWindows: false)).loose.isEmpty)

        snap.currentSpaceIsFullScreen = true
        // Rule 13: a full-screen Space shows them too.
        #expect(compose(snap).loose == on.loose)
    }

    // MARK: - Full-screen windows (rule 18)

    @Test func aFullScreenItemStandsAfterItsAppOrAtItsAppsPlace() {
        let snap = snapshot(windows: [
            window(1, "a", space: Self.currentSpace), window(2, "b", space: Self.currentSpace),
        ])
        let here = [item(["a"], windowID: 1), item(["b"], windowID: 2)]
        let ofA = compose(snap, items: here, order: order("a", "b"), fullScreen: [window(5, "a", space: Self.fullScreenSpace)])
        #expect(ids(ofA.items) == ["app:a", "fullscreen:5", "app:b"])
        // Sized like an app of its own: there is room, so it is large.
        #expect(ofA.smallItems.isEmpty)
        // An app with no other window: where its item would be.
        let full = [window(5, "full", space: Self.fullScreenSpace), window(6, "full", space: 4)]
        #expect(ids(compose(snap, items: here, order: order("a", "full", "b"), fullScreen: full).items)
            == ["app:a", "fullscreen:5", "fullscreen:6", "app:b"])
        // No place yet: last.
        #expect(ids(compose(snap, items: here, order: order("b", "a"), fullScreen: full).items)
            == ["app:b", "app:a", "fullscreen:5", "fullscreen:6"])
    }

    @Test func aFullScreenItemIsSizedLikeAnAppOfItsOwn() {
        let snap = snapshot(windows: (1...3).map { window(WindowID($0), ["a", "b", "c"][$0 - 1], space: Self.currentSpace) })
        let here = [item(["a"], windowID: 1), item(["b"], windowID: 2), item(["c"], windowID: 3)]
        let full = [window(5, "f", space: Self.fullScreenSpace)]
        func strip(_ used: [(AppID, SpaceID, UInt64)]) -> Strip {
            compose(snap, items: here, order: order("a", "b", "c", "f"), stamps: placed(used),
                    settings: settings(large: 1, small: 1), fullScreen: full)
        }
        let cur = Self.currentSpace, fs = Self.fullScreenSpace
        // Used last: it stays large after its Space was left, and takes the large place.
        let last = strip([("f", fs, 9), ("a", cur, 8), ("b", cur, 7)])
        #expect(ids(last.items) == ["app:a", "fullscreen:5"])
        #expect(last.smallItems == ["app:a"])
        // Other items used since, or never used: small, and never hidden. It takes the small
        // place, so b is hidden.
        for used in [[("a", cur, 9), ("f", fs, 8), ("b", cur, 7)], [("a", cur, 9), ("b", cur, 8), ("f", fs, 7)],
                     [("a", cur, UInt64(9)), ("b", cur, 8)]] {
            #expect(strip(used).smallItems == ["fullscreen:5"])
            #expect(strip(used).hidden == ["app:b", "app:c"])
        }
    }

    @Test func aFullScreenItemIsLargeWhileItsSpaceIsShown() {
        let snap = SystemSnapshot(
            currentSpaceID: Self.fullScreenSpace, currentSpaceIsFullScreen: true,
            windows: [window(1, "a", space: Self.currentSpace), window(2, "b", space: Self.currentSpace)])
        let strip = compose(
            snap, stamps: stamps("a", "b"), settings: settings(large: 1, small: 0),
            fullScreen: [window(5, "f", space: Self.fullScreenSpace), window(6, "g", space: 4)])
        // It takes the one large place.
        #expect(ids(strip.items) == ["fullscreen:5", "fullscreen:6"])
        #expect(strip.smallItems == ["fullscreen:6"])
        #expect(strip.hidden == ["app:a", "app:b"])
    }

    /// A video playing in a full-screen window on another Space: the flag makes it large.
    @Test func aFullScreenItemIsLargeWhileItsAppHasAKeepStatus() {
        let snap = snapshot(windows: [window(1, "a", space: Self.currentSpace)])
        let full = [window(5, "f", space: Self.fullScreenSpace), window(6, "g", space: 4)]
        func strip(_ status: AppStatus) -> Strip {
            compose(snap, items: [item(["a"], windowID: 1)], stamps: stamps("a"),
                    settings: settings(large: 1, small: 0), fullScreen: full, statuses: ["f": status])
        }
        #expect(strip(live("sound", .keep)).smallItems == ["fullscreen:6"])
        #expect(strip(live("idle", .normal)).smallItems == ["fullscreen:5", "fullscreen:6"])
    }

    @Test func aSmallFullScreenItemPairsWithASmallItem() {
        let snap = snapshot(windows: (1...3).map { window(WindowID($0), ["a", "x", "b"][$0 - 1], space: Self.currentSpace) })
        let here = [item(["a"], windowID: 1), item(["x"], windowID: 2), item(["b"], windowID: 3)]
        // x is large, a and b's full-screen window small, b hidden.
        let strip = compose(
            snap, items: here, order: order("a", "x", "b"),
            stamps: placed([("x", Self.currentSpace, 9), ("a", Self.currentSpace, 8), ("b", Self.fullScreenSpace, 7)]),
            settings: settings(large: 1, small: 2), fullScreen: [window(5, "b", space: Self.fullScreenSpace)])
        #expect(ids(strip.items) == ["app:a", "fullscreen:5", "app:x"])
        #expect(strip.smallItems == ["app:a", "fullscreen:5"])
        #expect(strip.hidden == ["app:b"])
    }

    @Test func neighbouringFullScreenSpacesShareAGroup() {
        let snap = SystemSnapshot(
            currentSpaceID: Self.currentSpace, windows: [window(1, "a", space: Self.currentSpace)],
            spaceOrder: [1, 98, 99, 30])
        let strip = compose(
            snap, items: [item(["a"], windowID: 1)], settings: settings(grouped: true),
            fullScreen: [away(5, "f", space: 98, index: nil), away(6, "g", space: 99, index: nil)])
        #expect(ids(strip.items) == ["app:a@1", "fullscreen:5", "fullscreen:6"])
        #expect(strip.groupStarts == [1])
    }

    // MARK: - Live section (rules 20-22)

    private func live(
        _ state: String = "call", _ prominence: StatusProminence = .top, start: TimeInterval = 0
    ) -> AppStatus {
        AppStatus(
            state: state, prominence: prominence,
            startedAt: Date(timeIntervalSinceReferenceDate: start))
    }

    private var threeHere: (SystemSnapshot, [AppGroupItem]) {
        let snap = snapshot(windows: [
            window(1, "a.app", space: Self.currentSpace, order: 0),
            window(2, "b.app", space: Self.currentSpace, order: 1),
            window(3, "c.app", space: Self.currentSpace, order: 2),
        ])
        return (snap, [item(["a.app"], windowID: 1), item(["b.app"], windowID: 2), item(["c.app"], windowID: 3)])
    }

    @Test func topStatusMovesAnItemToLive() {
        let (snap, items) = threeHere
        let strip = compose(snap, items: items, statuses: ["a.app": live()])
        #expect(ids(strip.live) == ["app:a.app"])
        #expect(keys(strip.items) == ["b.app", "c.app"])
        #expect(ids(strip.allItems) == ["app:a.app", "app:b.app", "app:c.app"])
        // Normal and keep statuses do not move it.
        for prominence in [StatusProminence.normal, .keep] {
            let still = compose(snap, items: items, statuses: ["a.app": live("call", prominence)])
            #expect(still.live.isEmpty && keys(still.items) == ["a.app", "b.app", "c.app"])
        }
    }

    @Test func liveItemsUseNoPlace() {
        let (snap, items) = threeHere
        let strip = compose(
            snap, items: items, stamps: stamps("a.app", "b.app", "c.app"),
            settings: settings(large: 1, small: 0), statuses: ["a.app": live()])
        #expect(keys(strip.live) == ["a.app"])
        #expect(keys(strip.items) == ["b.app"])
        #expect(strip.hidden == ["app:c.app"])
    }

    @Test func liveItemFromAnotherSpace() {
        let snap = snapshot(windows: [
            window(1, "here.app", space: Self.currentSpace),
            window(2, "away.app", space: Self.otherSpace),
            window(3, "other.app", space: Self.otherSpace),
        ])
        let strip = compose(snap, items: [item(["here.app"], windowID: 1)], statuses: ["away.app": live()])
        let away = strip.live.first?.appGroup
        #expect(strip.live.count == 1)
        #expect(away?.key == key("away.app") && away?.elsewhereWindowIDs == [2] && away?.stages.isEmpty == true)
        #expect(keys(strip.items) == ["here.app", "other.app"])
    }

    @Test func currentSpaceItemIsPreferredOverAnotherSpace() {
        let snap = snapshot(windows: [
            window(1, "a.app", space: Self.currentSpace, order: 1),
            window(2, "a.app", space: Self.otherSpace, order: 0),
            window(3, "b.app", space: Self.currentSpace, order: 0),
        ])
        var a = item(["a.app"], windowID: 1)
        a.hasMultiWindowLook = true
        let strip = compose(
            snap, items: [item(["b.app"], windowID: 3), a], settings: settings(grouped: true),
            statuses: ["a.app": live()])
        #expect(strip.live.first?.appGroup?.stages.first?.windowIDs == [1])
        // The other desktop's window has an item of its own there, so no pile here (rule 6).
        #expect(strip.live.first?.appGroup?.hasMultiWindowLook == false)
        // A live app leaves every desktop group.
        #expect(keys(strip.items) == ["b.app"])
    }

    @Test func itemWithTheAppsFrontWindowGoesLive() {
        // Chrome alone (window 2, further back) and Chrome+Outlook (Chrome's front window 1).
        let snap = snapshot(windows: [
            window(1, "chrome", space: Self.currentSpace, order: 0),
            window(2, "chrome", space: Self.currentSpace, order: 2),
            window(3, "outlook", space: Self.currentSpace, order: 1),
        ])
        let alone = item(["chrome"], windowID: 2)
        let pair = AppGroupItem(
            key: key("chrome", "outlook"), appIDs: ["chrome", "outlook"],
            stages: [StageGroup(windowIDs: [1, 3])], isActive: false, hasMultiWindowLook: false)
        let strip = compose(snap, items: [alone, pair], statuses: ["chrome": live()])
        #expect(keys(strip.live) == ["chrome+outlook"])
        #expect(keys(strip.items) == ["chrome"])
    }

    @Test func appWithoutWindowsGetsAStatusItem() {
        var snap = snapshot(windows: [window(1, "a.app", space: Self.currentSpace)])
        snap.looseWindows = [window(9, "phone.app", space: Self.currentSpace)]
        let strip = compose(
            snap, items: [item(["a.app"], windowID: 1)],
            statuses: [
                "phone.app": live("call", .top, start: 2),
                "ghost.app": live("attention", .keep, start: 1),
                "quiet.app": live("idle", .normal),
                // Keep with windows: no status item.
                "a.app": live("busy", .keep),
            ])
        #expect(strip.live == [
            .status(StatusItem(appID: "ghost.app")),
            .status(StatusItem(appID: "phone.app", appName: "phone.app")),
        ])
        #expect(ids(strip.live) == ["status:ghost.app", "status:phone.app"])
        #expect(strip.live[0].statusItem?.appID == "ghost.app")
        #expect(keys(strip.items) == ["a.app"])

        // Keep with windows only on another Space: its item there, no status item.
        let away = snapshot(windows: [window(2, "b.app", space: Self.otherSpace)])
        let kept = compose(away, statuses: ["b.app": live("busy", .keep)])
        #expect(kept.live.isEmpty && keys(kept.items) == ["b.app"])
    }

    @Test func liveOrderIsStatusStartOldestFirstTiesByAppID() {
        let (snap, items) = threeHere
        let strip = compose(
            snap, items: items,
            statuses: ["a.app": live(start: 30), "c.app": live(start: 10), "b.app": live(start: 10)])
        #expect(keys(strip.live) == ["b.app", "c.app", "a.app"])
        #expect(strip.items.isEmpty)
    }

    @Test func multiAppItemIsLiveOnceAtItsOldestStatus() {
        let snap = snapshot(windows: [
            window(1, "x.app", space: Self.currentSpace, order: 0),
            window(2, "y.app", space: Self.currentSpace, order: 1),
            window(3, "z.app", space: Self.currentSpace, order: 2),
        ])
        let pair = AppGroupItem(
            key: key("x.app", "y.app"), appIDs: ["x.app", "y.app"],
            stages: [StageGroup(windowIDs: [1, 2])], isActive: false, hasMultiWindowLook: false)
        let strip = compose(
            snap, items: [pair, item(["z.app"], windowID: 3)],
            statuses: ["x.app": live(start: 30), "z.app": live(start: 20), "y.app": live(start: 10)])
        #expect(keys(strip.live) == ["x.app+y.app", "z.app"])
        #expect(strip.items.isEmpty)
    }

    @Test func fullScreenSpaceShowsTheLiveSection() {
        let snap = snapshot(fullScreen: true, windows: [window(1, "a.app", space: Self.otherSpace)])
        let statuses = ["a.app": live(), "ghost.app": live("attention", .keep)]
        #expect(ids(compose(snap, statuses: statuses).live) == ["app:a.app", "status:ghost.app"])
        #expect(ids(compose(snap, settings: settings(grouped: true), statuses: statuses).live)
            == ["app:a.app@2", "status:ghost.app"])
    }

    @Test func fullScreenOnlyAppMovesItsFullScreenItemToLive() {
        let full = window(5, "full.app", space: Self.fullScreenSpace)
        let other = WindowInfo(
            id: 6, appID: "other.app", appName: "other.app", spaceID: 4, spaceKind: .fullscreen, order: 0)
        let snap = snapshot(windows: [window(1, "a.app", space: Self.currentSpace)])
        let strip = compose(
            snap, items: [item(["a.app"], windowID: 1)], fullScreen: [full, other],
            statuses: ["full.app": live()])
        #expect(ids(strip.live) == ["fullscreen:5"])
        #expect(ids(strip.items) == ["app:a.app", "fullscreen:6"])
    }

    @Test func aLiveAppLeavesEveryDesktopGroup() {
        let (snap, here) = twoDesktops
        let strip = compose(
            snap, items: here, settings: settings(large: 20, grouped: true), statuses: ["a": live()])
        #expect(ids(strip.live) == ["app:a@1"])
        #expect(!strip.items.contains { $0.appGroup?.key == key("a") })
    }
}

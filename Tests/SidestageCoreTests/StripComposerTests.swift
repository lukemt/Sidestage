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
        maxRecent: Int = SidestageSettings.defaultMaxRecent,
        showOtherSpaces: Bool = false
    ) -> SidestageSettings {
        SidestageSettings(
            maxRecent: maxRecent,
            showOtherSpaces: showOtherSpaces
        )
    }

    private func keys(_ items: [StripItem]) -> [String] {
        items.compactMap { $0.appGroup?.key.rawValue }
    }

    private func key(_ apps: AppID...) -> ItemKey {
        ItemKey(appIDs: apps)
    }

    private func composeKeys(
        items: [AppGroupItem],
        snapshot: SystemSnapshot = SystemSnapshot(currentSpaceID: Self.currentSpace),
        stamps: [ItemKey: UInt64] = [:],
        pinned: [ItemKey] = [],
        settings: SidestageSettings = SidestageSettings(maxRecent: 3)
    ) -> (pinnedItems: [String], tailItems: [String]) {
        let strip = StripComposer.compose(
            items: items,
            snapshot: snapshot,
            recencyStamps: stamps,
            pinnedKeys: pinned,
            settings: settings
        )
        return (keys(strip.pinnedItems), keys(strip.tailItems))
    }

    // MARK: - Basics

    @Test func emptyItemsAndNoPinsGiveEmptyStrip() {
        let strip = StripComposer.compose(
            items: [],
            snapshot: snapshot(),
            recencyStamps: [:],
            pinnedKeys: [],
            settings: .default
        )
        #expect(strip == Strip.empty)
        #expect(strip.isEmpty)
    }


    @Test func itemsArePassedThroughUnchanged() {
        var active = item(["a.app"], windowID: 7)
        active.isActive = true
        active.hasMultiWindowLook = true
        let strip = StripComposer.compose(
            items: [active],
            snapshot: snapshot(),
            recencyStamps: [:],
            pinnedKeys: [],
            settings: SidestageSettings(showOtherSpaces: false)
        )
        // Unchanged except for the window count the multi-window look stands for (rule 6a).
        active.multiWindowCount = 2
        #expect(strip.tailItems == [.appGroup(active)])
        #expect(strip.pinnedItems.isEmpty)
    }

    @Test func duplicateItemKeysAppearOnce() {
        let first = item(["a.app"], windowID: 1)
        let second = item(["a.app"], windowID: 2)
        let result = composeKeys(items: [first, second, item(["b.app"])])
        #expect(result.tailItems == ["a.app", "b.app"])
        let strip = StripComposer.compose(
            items: [first, second],
            snapshot: snapshot(),
            recencyStamps: [:],
            pinnedKeys: [],
            settings: SidestageSettings(showOtherSpaces: false)
        )
        #expect(strip.tailItems == [.appGroup(first)])
    }

    @Test func withOtherSpacesShownCurrentItemsBelongToThisDesktop() {
        var single = item(["a.app"], windowID: 7)
        single.hasMultiWindowLook = true
        let strip = StripComposer.compose(
            items: [single], snapshot: snapshot(), recencyStamps: [:], pinnedKeys: [],
            settings: .default)
        let shown = strip.tailItems.first?.appGroup
        // Rule 9: an item of this desktop; rule 6: one stage here is no pile, even when the
        // app has windows elsewhere (they have items of their own).
        #expect(shown?.spaceID == Self.currentSpace)
        #expect(shown?.hasMultiWindowLook == false)
        #expect(strip.tailItems.first?.id == "app:a.app@1")
    }

    // MARK: - Pinned section (rule 9)

    @Test func pinnedItemsAppearInPinnedOrderAndNotInRecent() {
        let items = [item(["a.app"]), item(["b.app"]), item(["c.app"])]
        let result = composeKeys(
            items: items,
            stamps: [key("a.app"): 1, key("b.app"): 2, key("c.app"): 3],
            pinned: [key("c.app"), key("a.app")]
        )
        #expect(result.pinnedItems == ["c.app", "a.app"])
        #expect(result.tailItems == ["b.app"])
    }

    @Test func pinnedKeyMissingOnThisSpaceIsNotShownAndNotInRecent() {
        let items = [item(["a.app"]), item(["b.app"])]
        let result = composeKeys(
            items: items,
            stamps: [key("a.app"): 1, key("b.app"): 2],
            pinned: [key("ghost.app"), key("a.app")]
        )
        #expect(result.pinnedItems == ["a.app"])
        #expect(result.tailItems == ["b.app"])
    }


    @Test func pinnedItemsDoNotCountTowardCap() {
        let items = [
            item(["p1.app"]), item(["p2.app"]),
            item(["r1.app"]), item(["r2.app"]), item(["r3.app"]),
        ]
        let result = composeKeys(
            items: items,
            stamps: [
                key("r1.app"): 3, key("r2.app"): 2, key("r3.app"): 1,
            ],
            pinned: [key("p1.app"), key("p2.app")],
            settings: settings(maxRecent: 2)
        )
        #expect(result.pinnedItems == ["p1.app", "p2.app"])
        #expect(result.tailItems == ["r1.app", "r2.app"])
    }

    @Test func pinnedSectionIsNotAffectedByRecentCap() {
        let items = [item(["a.app"]), item(["b.app"])]
        let result = composeKeys(
            items: items,
            pinned: [key("a.app"), key("b.app")],
            settings: settings(maxRecent: 0)
        )
        #expect(result.pinnedItems == ["a.app", "b.app"])
        #expect(result.tailItems.isEmpty)
    }

    // MARK: - Recent section cap (rule 10)

    @Test func recentIsCappedAtDefaultTwoWithSevenItems() {
        let items = (1...7).map { item(["app\($0).app"]) }
        let stamps = Dictionary(uniqueKeysWithValues: (1...7).map { (key("app\($0).app"), UInt64($0)) })
        let result = composeKeys(items: items, stamps: stamps, settings: .default)
        #expect(SidestageSettings.defaultMaxRecent == 2)
        #expect(result.tailItems == ["app7.app", "app6.app"])
    }

    @Test func capOfZeroLeavesRecentEmptyAndPinnedShown() {
        let items = [item(["a.app"]), item(["b.app"])]
        let result = composeKeys(
            items: items,
            pinned: [key("a.app")],
            settings: settings(maxRecent: 0)
        )
        #expect(result.tailItems.isEmpty)
        #expect(result.pinnedItems == ["a.app"])
    }

    @Test func negativeMaxRecentBehavesLikeZero() {
        let items = [item(["a.app"]), item(["b.app"])]
        let result = composeKeys(
            items: items,
            pinned: [key("a.app")],
            settings: settings(maxRecent: -3)
        )
        #expect(result.tailItems.isEmpty)
        #expect(result.pinnedItems == ["a.app"])
    }

    @Test func capLargerThanItemCountShowsAll() {
        let items = [item(["a.app"]), item(["b.app"])]
        let result = composeKeys(items: items, settings: settings(maxRecent: 100))
        #expect(result.tailItems == ["a.app", "b.app"])
    }

    // MARK: - Recency ordering (rule 8)

    @Test func stampedItemsAreNewestFirst() {
        let items = [item(["a.app"]), item(["b.app"]), item(["c.app"])]
        let result = composeKeys(
            items: items,
            stamps: [key("a.app"): 10, key("b.app"): 30, key("c.app"): 20]
        )
        #expect(result.tailItems == ["b.app", "c.app", "a.app"])
    }

    @Test func unstampedItemsComeAfterStampedOnesOrderedByFrontOrder() {
        let items = [
            item(["u1.app"]),
            item(["s1.app"]),
            item(["u2.app"]),
        ]
        let snap = snapshot(front: ["u2.app", "s1.app", "u1.app"])
        let result = composeKeys(
            items: items,
            snapshot: snap,
            stamps: [key("s1.app"): 1]
        )
        #expect(result.tailItems == ["s1.app", "u2.app", "u1.app"])
    }

    @Test func multiAppItemUsesBestRankedAppForFrontOrder() {
        // Multi-app item ranks by its best app: "b.app" at index 1 beats "a.app"'s single item at 2.
        let multi = item(["c.app", "b.app"])
        let single = item(["a.app"])
        let snap = snapshot(front: ["z.app", "b.app", "a.app", "c.app"])
        let result = composeKeys(items: [single, multi], snapshot: snap)
        #expect(result.tailItems == ["b.app+c.app", "a.app"])
    }

    @Test func appsAbsentFromFrontOrderSortLast() {
        let absent = item(["gone.app"])
        let present = item(["here.app"])
        let snap = snapshot(front: ["here.app"])
        let result = composeKeys(items: [absent, present], snapshot: snap)
        #expect(result.tailItems == ["here.app", "gone.app"])
    }

    @Test func unstampedTiesOrderedByKey() {
        let items = [item(["b.app"]), item(["a.app"]), item(["c.app"])]
        let result = composeKeys(items: items, snapshot: snapshot(front: []))
        #expect(result.tailItems == ["a.app", "b.app", "c.app"])
    }

    @Test func recencySortedIsTotalAndDeterministic() {
        let items = [
            item(["d.app"]), item(["c.app"]), item(["b.app"]), item(["a.app"]),
        ]
        let stamps: [ItemKey: UInt64] = [key("b.app"): 4]
        let front = ["d.app", "a.app"]
        let first = StripComposer.recencySorted(items, recencyStamps: stamps, appFrontOrder: front)
        let second = StripComposer.recencySorted(
            items.reversed(),
            recencyStamps: stamps,
            appFrontOrder: front
        )
        #expect(first == second)
        #expect(first.map(\.key.rawValue) == ["b.app", "d.app", "a.app", "c.app"])
    }

    @Test func recencySortedOnEmptyIsEmpty() {
        #expect(
            StripComposer.recencySorted([], recencyStamps: [:], appFrontOrder: []).isEmpty
        )
    }

    // MARK: - Other-Space apps (rule 12)













    // MARK: - Section overlap and duplicates

    @Test func duplicatePinnedKeysAppearOnce() {
        let items = [item(["a.app"]), item(["b.app"])]
        let result = composeKeys(
            items: items,
            pinned: [key("a.app"), key("a.app"), key("b.app")]
        )
        #expect(result.pinnedItems == ["a.app", "b.app"])
        #expect(result.tailItems.isEmpty)
    }


    @Test func multiAppItemKeyPinnedAndNotRecent() {
        let multi = item(["x.app", "y.app"])
        let result = composeKeys(
            items: [multi, item(["z.app"])],
            pinned: [key("x.app", "y.app")]
        )
        #expect(result.pinnedItems == ["x.app+y.app"])
        #expect(result.tailItems == ["z.app"])
    }

    // MARK: - Remembered stages on other Spaces

    // MARK: - Spaces

    private func compose(
        _ snap: SystemSnapshot, items: [AppGroupItem] = [], pinned: [ItemKey] = [],
        settings: SidestageSettings = SidestageSettings(showOtherSpaces: false)
    ) -> Strip {
        StripComposer.compose(
            items: items, snapshot: snap, recencyStamps: [:], pinnedKeys: pinned, settings: settings)
    }

    private func itemKeys(_ items: [StripItem]) -> [ItemKey] { items.compactMap(\.appGroup?.key) }

    @Test func fullScreenCurrentSpaceShowsTheOtherSpaces() {
        // Rule 13: every app is on another Space; pinned ones stay pinned.
        let snap = snapshot(fullScreen: true, windows: [
            window(1, "a.app", space: Self.otherSpace), window(2, "b.app", space: Self.otherSpace),
        ])
        let strip = compose(
            snap, items: [], pinned: [ItemKey("a.app")], settings: settings(showOtherSpaces: true))
        #expect(itemKeys(strip.pinnedItems) == [ItemKey("a.app")])
        #expect(itemKeys(strip.tailItems) == [ItemKey("b.app")])
        #expect(strip.pinnedItems[0].appGroup?.elsewhereWindowIDs == [1])
    }

    @Test func otherSpaceAppsAreShownOnlyWhenTheSwitchIsOn() {
        let snap = snapshot(windows: [
            window(1, "here.app", space: Self.currentSpace),
            window(2, "away.app", space: Self.otherSpace),
            window(3, "pin.app", space: Self.otherSpace),
        ])
        let here = item(["here.app"], windowID: 1)
        let off = compose(snap, items: [here], pinned: [ItemKey("pin.app")], settings: settings(showOtherSpaces: false))
        #expect(itemKeys(off.pinnedItems).isEmpty)
        #expect(itemKeys(off.tailItems) == [ItemKey("here.app")])

        let on = compose(snap, items: [here], pinned: [ItemKey("pin.app")], settings: settings(showOtherSpaces: true))
        #expect(itemKeys(on.pinnedItems) == [ItemKey("pin.app")])
        #expect(Set(itemKeys(on.tailItems)) == [ItemKey("here.app"), ItemKey("away.app")])
        // No key in both parts.
        #expect(Set(itemKeys(on.pinnedItems)).isDisjoint(with: itemKeys(on.tailItems)))
        let away = on.tailItems.compactMap(\.appGroup).first { $0.key == ItemKey("away.app") }
        #expect(away?.stages.isEmpty == true && away?.elsewhereWindowIDs == [2])
        // One window elsewhere: a click activates it directly.
        #expect(away?.hasMultiWindowLook == false)
        #expect(away.map { ClickResolver.resolve($0, snapshot: snap, mode: .automatic) } == .activateWindow(2))
    }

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
        // One item per app and desktop (rule 9): an app visible here still has its item on the
        // other desktop; a minimized window here gives an item here.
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
        _ = engine.update(snapshot: onSpace2, settings: settings(showOtherSpaces: true))
        var back = onSpace2
        back.currentSpaceID = Self.currentSpace
        back.axStages = []
        back.activeStage = []
        let out = engine.update(snapshot: back, settings: settings(showOtherSpaces: true))
        #expect(Set(itemKeys(out.strip.tailItems)) == [ItemKey(appIDs: ["a.app", "b.app"]), ItemKey("c.app")])
    }

    // MARK: - Pinned groups (rule 9)

    private func away(_ id: WindowID, _ app: AppID, space: SpaceID, index: Int?) -> WindowInfo {
        WindowInfo(
            id: id, appID: app, appName: app, spaceID: space,
            spaceKind: index == nil ? .fullscreen : .user, order: 0, spaceIndex: index)
    }

    @Test func pinnedPartIsGroupedBySpaceInDesktopOrder() {
        let snap = snapshot(windows: [
            window(1, "here1.app", space: Self.currentSpace),
            window(2, "here2.app", space: Self.currentSpace),
            away(3, "three.app", space: 30, index: 3),
            away(4, "two-b.app", space: 20, index: 2),
            away(5, "full.app", space: 99, index: nil),
            away(6, "two-a.app", space: 20, index: 2),
        ])
        let here = [item(["here1.app"], windowID: 1), item(["here2.app"], windowID: 2)]
        // Pinned order deliberately mixes the Spaces.
        let pins = ["full.app", "three.app", "here2.app", "two-b.app", "here1.app", "two-a.app"]
            .map { ItemKey($0) }
        let strip = compose(snap, items: here, pinned: pins, settings: settings(showOtherSpaces: true))
        #expect(itemKeys(strip.pinnedItems) == [
            "here2.app", "here1.app",   // this Space, pinned order
            "two-b.app", "two-a.app",   // Desktop 2, pinned order
            "three.app",                // Desktop 3
            "full.app",                 // full screen last
        ].map { ItemKey($0) })
        #expect(strip.pinnedGroupStarts == [2, 4, 5])
        #expect(strip.pinnedGroupRange(containing: 0) == 0..<2)
        #expect(strip.pinnedGroupRange(containing: 3) == 2..<4)
        #expect(strip.pinnedGroupRange(containing: 5) == 5..<6)
        #expect(strip.tailItems.isEmpty)

        // Switch off: only this Space, one group.
        let off = compose(snap, items: here, pinned: pins, settings: settings(showOtherSpaces: false))
        #expect(itemKeys(off.pinnedItems) == [ItemKey("here2.app"), ItemKey("here1.app")])
        #expect(off.pinnedGroupStarts.isEmpty)
    }

    @Test func firstPinnedGroupNeverStartsWithAGap() {
        // Nothing pinned on this Space: the first other-Space group is the top of the strip.
        let snap = snapshot(windows: [
            away(3, "three.app", space: 30, index: 3),
            away(4, "two.app", space: 20, index: 2),
        ])
        let pins = [ItemKey("three.app"), ItemKey("two.app")]
        let strip = compose(snap, items: [], pinned: pins, settings: settings(showOtherSpaces: true))
        #expect(itemKeys(strip.pinnedItems) == [ItemKey("two.app"), ItemKey("three.app")])
        #expect(strip.pinnedGroupStarts == [1])
    }

    @Test func itemWithWindowsOnSeveralSpacesIsInTheGroupOfEach() {
        let snap = snapshot(windows: [
            away(3, "multi.app", space: 30, index: 3),
            away(4, "multi.app", space: 20, index: 2),
            away(5, "two.app", space: 20, index: 2),
        ])
        let pins = [ItemKey("multi.app"), ItemKey("two.app")]
        let strip = compose(snap, items: [], pinned: pins, settings: settings(showOtherSpaces: true))
        let multis = strip.pinnedItems.compactMap(\.appGroup).filter { $0.key == ItemKey("multi.app") }
        // One item on each desktop (rule 9), each standing for its window there, pinned in both.
        #expect(multis.map(\.spaceID) == [20, 30])
        #expect(multis.map(\.elsewhereWindowIDs) == [[4], [3]])
        for multi in multis {
            #expect(StripComposer.homeWindow(of: multi, snapshot: snap)?.spaceID == multi.spaceID)
        }
        #expect(itemKeys(strip.pinnedItems) == [ItemKey("multi.app"), ItemKey("two.app"), ItemKey("multi.app")])
        #expect(strip.pinnedGroupStarts == [2])
        #expect(StripComposer.homeWindow(of: item(["x.app"], windowID: 9), snapshot: snap) == nil)
    }

    @Test func pinnedGroupsFollowTheSpaceOrderWithTheCurrentSpaceInPlace() {
        // Mission Control order: Desktop 1 (id 20), full screen (99), current (1), Desktop 3 (30).
        let windows = [
            window(1, "here.app", space: Self.currentSpace),
            away(3, "three.app", space: 30, index: 3),
            away(4, "one.app", space: 20, index: 1),
            away(5, "full.app", space: 99, index: nil),
        ]
        let snap = SystemSnapshot(
            currentSpaceID: Self.currentSpace, windows: windows, spaceOrder: [20, 99, 1, 30])
        let pins = ["here.app", "three.app", "full.app", "one.app"].map { ItemKey($0) }
        let strip = compose(
            snap, items: [item(["here.app"], windowID: 1)], pinned: pins,
            settings: settings(showOtherSpaces: true))
        #expect(itemKeys(strip.pinnedItems) == ["one.app", "full.app", "here.app", "three.app"].map { ItemKey($0) })
        #expect(strip.pinnedGroupStarts == [1, 2, 3])

        // The same Spaces seen from Desktop 3: nothing moves.
        let moved = SystemSnapshot(
            currentSpaceID: 30,
            windows: windows, spaceOrder: [20, 99, 1, 30])
        let there = AppGroupItem(
            key: ItemKey("three.app"), appIDs: ["three.app"],
            stages: [StageGroup(windowIDs: [3], isActive: true)], isActive: true,
            hasMultiWindowLook: false)
        let after = compose(moved, items: [there], pinned: pins, settings: settings(showOtherSpaces: true))
        #expect(itemKeys(after.pinnedItems) == itemKeys(strip.pinnedItems))
        #expect(after.pinnedGroupStarts == strip.pinnedGroupStarts)
    }

    // MARK: - Rule 6a and rule 17

    @Test func multiWindowCountIsTheAppsWindowCount() {
        var two = item(["A"], windowID: 1)
        two.hasMultiWindowLook = true
        var three = item(["B"], windowID: 3)
        three.hasMultiWindowLook = true
        let single = item(["C"], windowID: 6)
        let snapshot = SystemSnapshot(
            currentSpaceID: Self.currentSpace,
            windows: [
                window(1, "A", space: Self.currentSpace), window(2, "A", space: Self.otherSpace),
                window(3, "B", space: Self.currentSpace), window(4, "B", space: Self.currentSpace),
                window(5, "B", space: Self.otherSpace), window(6, "C", space: Self.currentSpace),
            ])
        let strip = StripComposer.compose(
            items: [two, three, single], snapshot: snapshot, recencyStamps: [:],
            pinnedKeys: [ItemKey("A")], settings: SidestageSettings(showOtherSpaces: false))
        let counts = Dictionary(
            uniqueKeysWithValues: strip.allItems.compactMap(\.appGroup).map { ($0.key.rawValue, $0.multiWindowCount) })
        #expect(counts == ["A": 2, "B": 3, "C": 0])
    }

    @Test func looseWindowsBecomeOneItemPerAppFrontFirst() {
        var snapshot = SystemSnapshot(currentSpaceID: Self.currentSpace)
        snapshot.looseWindows = [
            window(10, "menu.one", space: Self.currentSpace, order: 0),
            window(11, "menu.two", space: Self.currentSpace, order: 1),
            window(12, "menu.one", space: Self.currentSpace, order: 2),
            window(13, "menu.two", space: Self.currentSpace, order: 3, minimized: true),
        ]
        let on = StripComposer.compose(
            items: [], snapshot: snapshot, recencyStamps: [:], pinnedKeys: [],
            settings: SidestageSettings())
        #expect(on.loose.map(\.appID) == ["menu.one", "menu.two"])
        #expect(on.loose.map(\.windowIDs) == [[10, 12], [11]])
        #expect(on.loose.map(\.id) == ["loose:menu.one", "loose:menu.two"])
        #expect(on.pinnedItems.isEmpty && on.tailItems.isEmpty && !on.isEmpty)

        let off = StripComposer.compose(
            items: [], snapshot: snapshot, recencyStamps: [:], pinnedKeys: [],
            settings: SidestageSettings(showLooseWindows: false))
        #expect(off.loose.isEmpty)

        snapshot.currentSpaceIsFullScreen = true
        // Rule 13: a full-screen Space shows them too.
        let fullScreen = StripComposer.compose(
            items: [], snapshot: snapshot, recencyStamps: [:], pinnedKeys: [],
            settings: SidestageSettings())
        #expect(fullScreen.loose == on.loose)
    }

    // MARK: - Live section (rules 20-22)

    private func live(
        _ state: String = "call", _ prominence: StatusProminence = .top, start: TimeInterval = 0
    ) -> AppStatus {
        AppStatus(
            state: state, prominence: prominence,
            startedAt: Date(timeIntervalSinceReferenceDate: start))
    }

    private func compose(
        _ snap: SystemSnapshot, items: [AppGroupItem], stamps: [ItemKey: UInt64] = [:],
        pinned: [ItemKey] = [], settings: SidestageSettings = SidestageSettings(showOtherSpaces: false),
        fullScreen: [WindowInfo] = [], statuses: [AppID: AppStatus]
    ) -> Strip {
        StripComposer.compose(
            items: items, snapshot: snap, recencyStamps: stamps, pinnedKeys: pinned,
            settings: settings, fullScreenWindows: fullScreen, statuses: statuses)
    }

    private var threeHere: (SystemSnapshot, [AppGroupItem]) {
        let snap = snapshot(windows: [
            window(1, "a.app", space: Self.currentSpace, order: 0),
            window(2, "b.app", space: Self.currentSpace, order: 1),
            window(3, "c.app", space: Self.currentSpace, order: 2),
        ])
        return (snap, [item(["a.app"], windowID: 1), item(["b.app"], windowID: 2), item(["c.app"], windowID: 3)])
    }

    @Test func topStatusMovesAPinnedItemToLive() {
        let (snap, items) = threeHere
        let strip = compose(snap, items: items, pinned: [key("a.app")], statuses: ["a.app": live()])
        #expect(strip.live.map(\.id) == ["app:a.app"])
        #expect(strip.pinnedItems.isEmpty)
        #expect(keys(strip.tailItems) == ["b.app", "c.app"])
        #expect(strip.allItems.map(\.id) == ["app:a.app", "app:b.app", "app:c.app"])
        // Normal and keep statuses do not move it.
        for prominence in [StatusProminence.normal, .keep] {
            let still = compose(
                snap, items: items, pinned: [key("a.app")], statuses: ["a.app": live("call", prominence)])
            #expect(still.live.isEmpty && keys(still.pinnedItems) == ["a.app"])
        }
    }

    @Test func liveItemsLeaveRecentAndDoNotCountTowardTheCap() {
        let (snap, items) = threeHere
        let stamps: [ItemKey: UInt64] = [key("a.app"): 3, key("b.app"): 2, key("c.app"): 1]
        let strip = compose(
            snap, items: items, stamps: stamps, settings: settings(maxRecent: 1),
            statuses: ["a.app": live()])
        #expect(keys(strip.live) == ["a.app"])
        #expect(keys(strip.tailItems) == ["b.app"])
    }

    @Test func liveItemFromAnotherSpaceEvenWithOtherSpacesOff() {
        let snap = snapshot(windows: [
            window(1, "here.app", space: Self.currentSpace),
            window(2, "away.app", space: Self.otherSpace),
            window(3, "other.app", space: Self.otherSpace),
        ])
        let strip = compose(
            snap, items: [item(["here.app"], windowID: 1)], pinned: [key("other.app")],
            statuses: ["away.app": live()])
        let away = strip.live.first?.appGroup
        #expect(strip.live.count == 1)
        #expect(away?.key == key("away.app") && away?.elsewhereWindowIDs == [2] && away?.stages.isEmpty == true)
        // No other other-Space item leaks into the strip.
        #expect(strip.pinnedItems.isEmpty)
        #expect(keys(strip.tailItems) == ["here.app"])
        // With the switch on, the same item is live and nowhere else.
        let on = compose(
            snap, items: [item(["here.app"], windowID: 1)], pinned: [key("other.app")],
            settings: settings(showOtherSpaces: true), statuses: ["away.app": live()])
        #expect(keys(on.live) == ["away.app"] && keys(on.pinnedItems) == ["other.app"])
        #expect(keys(on.tailItems) == ["here.app"])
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
            snap, items: [item(["b.app"], windowID: 3), a], settings: settings(showOtherSpaces: true),
            statuses: ["a.app": live()])
        #expect(strip.live.first?.appGroup?.stages.first?.windowIDs == [1])
        // The other desktop's window has an item of its own there, so no pile here (rule 6).
        #expect(strip.live.first?.appGroup?.hasMultiWindowLook == false)
        // A live app leaves every desktop group.
        #expect(!keys(strip.pinned).contains("a.app"))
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
        #expect(keys(strip.tailItems) == ["chrome"])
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
        #expect(strip.live.map(\.id) == ["status:ghost.app", "status:phone.app"])
        #expect(strip.live[0].statusItem?.appID == "ghost.app")
        #expect(keys(strip.tailItems) == ["a.app"])

        // Keep with windows only elsewhere and other Spaces off: no item at all.
        let away = snapshot(windows: [window(2, "b.app", space: Self.otherSpace)])
        #expect(compose(away, items: [], statuses: ["b.app": live("busy", .keep)]).isEmpty)
    }

    @Test func keptItemsAreNeverCutAndDoNotCount() {
        let (snap, items) = threeHere
        let stamps: [ItemKey: UInt64] = [key("a.app"): 3, key("b.app"): 2, key("c.app"): 1]
        let strip = compose(
            snap, items: items, stamps: stamps, settings: settings(maxRecent: 1),
            statuses: ["c.app": live("busy", .keep)])
        #expect(keys(strip.tailItems) == ["a.app", "c.app"])
        #expect(strip.live.isEmpty)
        // Cap 0: only the kept item.
        let none = compose(
            snap, items: items, stamps: stamps, settings: settings(maxRecent: 0),
            statuses: ["c.app": live("busy", .keep)])
        #expect(keys(none.tailItems) == ["c.app"])
        // A pinned kept item stays pinned.
        let pinned = compose(
            snap, items: items, stamps: stamps, pinned: [key("c.app")], settings: settings(maxRecent: 1),
            statuses: ["c.app": live("busy", .keep)])
        #expect(keys(pinned.pinnedItems) == ["c.app"] && keys(pinned.tailItems) == ["a.app"])
    }

    @Test func liveOrderIsStatusStartOldestFirstTiesByAppID() {
        let (snap, items) = threeHere
        let strip = compose(
            snap, items: items,
            statuses: ["a.app": live(start: 30), "c.app": live(start: 10), "b.app": live(start: 10)])
        #expect(keys(strip.live) == ["b.app", "c.app", "a.app"])
        #expect(strip.tailItems.isEmpty)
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
        #expect(strip.pinnedItems.isEmpty && strip.tailItems.isEmpty)
    }

    @Test func fullScreenSpaceShowsTheLiveSection() {
        let snap = snapshot(fullScreen: true, windows: [window(1, "a.app", space: Self.otherSpace)])
        let strip = compose(
            snap, items: [], statuses: ["a.app": live(), "ghost.app": live("attention", .keep)])
        #expect(strip.live.map(\.id) == ["app:a.app@2", "status:ghost.app"])
    }

    @Test func fullScreenOnlyAppMovesItsFullScreenItemToLive() {
        let full = window(5, "full.app", space: Self.fullScreenSpace)
        let other = WindowInfo(
            id: 6, appID: "other.app", appName: "other.app", spaceID: 4, spaceKind: .fullscreen, order: 0)
        let snap = snapshot(windows: [window(1, "a.app", space: Self.currentSpace)])
        let strip = compose(
            snap, items: [item(["a.app"], windowID: 1)], fullScreen: [full, other],
            statuses: ["full.app": live()])
        #expect(strip.live.map(\.id) == ["fullscreen:5"])
        #expect(strip.pinnedItems.map(\.id) == ["fullscreen:6"])
        #expect(keys(strip.tailItems) == ["a.app"])
    }

    // MARK: - Idle pins (rule 9a)

    private func shrinking(idleRank: Int = 2, fullSize: [ItemKey] = []) -> SidestageSettings {
        SidestageSettings(
            showOtherSpaces: false, shrinkIdlePins: true, idleRank: idleRank, fullSizePins: fullSize)
    }

    /// Items a…e with ranks a=0 … e=4 (stamps newest first).
    private var ranked: (items: [AppGroupItem], stamps: [ItemKey: UInt64]) {
        let apps: [AppID] = ["a", "b", "c", "d", "e"]
        let items = apps.enumerated().map { item([$1], windowID: WindowID($0 + 1)) }
        var stamps: [ItemKey: UInt64] = [:]
        for (index, app) in apps.enumerated() { stamps[key(app)] = UInt64(10 - index) }
        return (items, stamps)
    }

    private func small(
        pinned: [ItemKey], settings: SidestageSettings, statuses: [AppID: AppStatus] = [:]
    ) -> Set<String> {
        StripComposer.compose(
            items: ranked.items, snapshot: snapshot(), recencyStamps: ranked.stamps,
            pinnedKeys: pinned, settings: settings, statuses: statuses
        ).smallItems
    }

    @Test func idlePinsStayFullSizeWhenTheSettingIsOff() {
        var off = shrinking()
        off.shrinkIdlePins = false
        #expect(small(pinned: [key("c"), key("d")], settings: off).isEmpty)
    }

    @Test func neighbouringIdlePinsShrink() {
        #expect(small(pinned: [key("a"), key("c"), key("d")], settings: shrinking()) == ["app:c", "app:d"])
    }

    @Test func aLoneIdlePinStaysFullSize() {
        #expect(small(pinned: [key("c"), key("a"), key("d")], settings: shrinking()).isEmpty)
    }

    @Test func idleRankIsTheFirstIdlePlace() {
        let result = small(pinned: [key("b"), key("c"), key("d"), key("e")], settings: shrinking(idleRank: 3))
        #expect(result == ["app:d", "app:e"])
    }

    @Test func fullSizePinsBreakTheRun() {
        let pins = [key("c"), key("d"), key("e")]
        #expect(small(pinned: pins, settings: shrinking(fullSize: [key("c")])) == ["app:d", "app:e"])
        #expect(small(pinned: pins, settings: shrinking(fullSize: [key("d")])).isEmpty)
    }

    @Test func anAppWithAStatusIsNotIdle() {
        let statuses = ["d": live("attention", .normal)]
        #expect(small(pinned: [key("c"), key("d"), key("e")], settings: shrinking(), statuses: statuses).isEmpty)
    }

    @Test func unstampedItemsRankByFrontOrder() {
        let items = ["a", "b", "c", "d"].enumerated().map { item([$1], windowID: WindowID($0 + 1)) }
        let strip = StripComposer.compose(
            items: items, snapshot: snapshot(front: ["a", "b", "c", "d"]), recencyStamps: [:],
            pinnedKeys: [key("a"), key("c"), key("d")], settings: shrinking())
        #expect(strip.smallItems == ["app:c", "app:d"])
    }

    @Test func runsDoNotCrossSpaceGroupsAndSkipActiveItems() {
        var active = item(["c"])
        active.isActive = true
        let rankOf = ["app:c": 7, "app:d": 8, "app:e": 9]
        let split = StripComposer.smallItemIDs(
            items: [.appGroup(item(["d"])), .appGroup(item(["e"]))], breaks: [1],
            rankOf: rankOf, settings: shrinking())
        #expect(split.isEmpty)
        let withActive = StripComposer.smallItemIDs(
            items: [.appGroup(item(["d"])), .appGroup(active), .appGroup(item(["e"]))],
            breaks: [], rankOf: rankOf, settings: shrinking())
        #expect(withActive.isEmpty)
    }

    // MARK: - Per-desktop groups (rules 9, 10)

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

    private func placed(_ stamps: [(AppID, SpaceID, UInt64)]) -> [PlacedKey: UInt64] {
        Dictionary(uniqueKeysWithValues: stamps.map { (PlacedKey(key: key($0.0), space: $0.1), $0.2) })
    }

    @Test func eachDesktopGroupIsItsPinsThenItsRecentItemsCapped() {
        let (snap, here) = twoDesktops
        let stamps = placed([
            ("a", 1, 9), ("b", 1, 8), ("c", 1, 7), ("d", 1, 6),
            ("g", 2, 5), ("f", 2, 4), ("e", 2, 3),
        ])
        let strip = StripComposer.compose(
            items: here, snapshot: snap, recencyStamps: [:], pinnedKeys: [key("a")],
            settings: SidestageSettings(maxRecent: 2, showOtherSpaces: true), placedStamps: stamps)
        #expect(strip.pinned.map(\.id) == [
            "app:a@1", "app:b@1", "app:c@1",   // desktop 1: pin a, then b and c (cap 2)
            "app:a@2", "app:g@2", "app:f@2",   // desktop 2: pin a too, then g and f
        ])
        #expect(strip.pinnedGroupStarts == [3])
        #expect(strip.unpinned == ["app:b@1", "app:c@1", "app:g@2", "app:f@2"])
        #expect(strip.recent.isEmpty)
        #expect(strip.pinnedItems.map(\.id) == ["app:a@1", "app:a@2"])
    }

    @Test func recencyIsPerDesktop() {
        let (snap, here) = twoDesktops
        // e was used last on desktop 2, but g on desktop 1 does not count there (it has none).
        let stamps = placed([("e", 2, 5), ("f", 2, 4), ("g", 2, 3), ("b", 1, 99)])
        let strip = StripComposer.compose(
            items: here, snapshot: snap, recencyStamps: [:], pinnedKeys: [],
            settings: SidestageSettings(maxRecent: 3, showOtherSpaces: true), placedStamps: stamps)
        let desktop2 = strip.pinned.compactMap(\.appGroup).filter { $0.spaceID == 2 }.map(\.key.rawValue)
        #expect(desktop2 == ["e", "f", "g"])
        // Using a on desktop 1 does not lift a on desktop 2.
        let lifted = StripComposer.compose(
            items: here, snapshot: snap, recencyStamps: [:], pinnedKeys: [],
            settings: SidestageSettings(maxRecent: 4, showOtherSpaces: true),
            placedStamps: stamps.merging(placed([("a", 1, 100)])) { $1 })
        let liftedDesktop2 = lifted.pinned.compactMap(\.appGroup).filter { $0.spaceID == 2 }.map(\.key.rawValue)
        #expect(liftedDesktop2 == ["e", "f", "g", "a"])
    }

    @Test func aLiveAppLeavesEveryDesktopGroup() {
        let (snap, here) = twoDesktops
        let strip = StripComposer.compose(
            items: here, snapshot: snap, recencyStamps: [:], pinnedKeys: [key("a")],
            settings: SidestageSettings(maxRecent: 5, showOtherSpaces: true),
            statuses: ["a": live()], placedStamps: [:])
        #expect(strip.live.map(\.id) == ["app:a@1"])
        #expect(!strip.pinned.contains { $0.appGroup?.key == key("a") })
    }

    @Test func shrinkRunsStopAtTheTail() {
        let (snap, here) = twoDesktops
        let only1 = snapshot(windows: Array(snap.windows.prefix(4)))
        // Ranks on desktop 1: d 0, c 1, b 2, a 3; idle from rank 2 on.
        let stamps = placed([("d", 1, 9), ("c", 1, 8), ("b", 1, 7), ("a", 1, 6)])
        let settings = SidestageSettings(
            maxRecent: 5, showOtherSpaces: true, shrinkIdlePins: true, idleRank: 2)
        func compose(pins: [AppID]) -> Strip {
            StripComposer.compose(
                items: here, snapshot: only1, recencyStamps: [:], pinnedKeys: pins.map { key($0) },
                settings: settings, placedStamps: stamps)
        }
        // The tail's two idle items share a line.
        let pair = compose(pins: ["d", "c"])
        #expect(pair.pinned.map(\.id) == ["app:d@1", "app:c@1", "app:b@1", "app:a@1"])
        #expect(pair.smallItems == ["app:b@1", "app:a@1"])
        // An idle last pin and an idle first tail item are no run.
        let split = compose(pins: ["d", "c", "b"])
        #expect(split.pinned.map(\.id) == ["app:d@1", "app:c@1", "app:b@1", "app:a@1"])
        #expect(split.smallItems.isEmpty)
    }
}

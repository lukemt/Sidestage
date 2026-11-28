import Testing
@testable import SidestageCore

private let chrome = "com.google.Chrome"
private let outlook = "com.microsoft.Outlook"
private let other = "com.other.App"
private let currentSpace: SpaceID = 1
private let otherUserSpace: SpaceID = 2
private let fullScreenSpace: SpaceID = 3

private func win(
    _ id: WindowID,
    _ app: String,
    space: SpaceID = currentSpace,
    kind: SpaceKind = .user,
    order: Int,
    minimized: Bool = false
) -> WindowInfo {
    WindowInfo(
        id: id,
        appID: app,
        appName: app,
        spaceID: space,
        spaceKind: kind,
        order: order,
        isMinimized: minimized
    )
}

private func snap(
    _ windows: [WindowInfo],
    front: [AppID] = [],
    active: [WindowID] = []
) -> SystemSnapshot {
    SystemSnapshot(
        currentSpaceID: currentSpace,
        windows: windows,
        activeStage: active,
        appFrontOrder: front
    )
}

private func item(_ items: [AppGroupItem], key: String) -> AppGroupItem? {
    items.first { $0.key.rawValue == key }
}

@Suite struct ItemBuilderTests {
    @Test func emptyStagesGiveNoItems() {
        let items = ItemBuilder.build(stages: [], snapshot: snap([win(1, chrome, order: 0)]))
        #expect(items.isEmpty)
    }

    @Test func emptySnapshotGivesNoItems() {
        let items = ItemBuilder.build(stages: [StageGroup(windowIDs: [1])], snapshot: snap([]))
        #expect(items.isEmpty)
    }

    @Test func twoChromeOnlyStagesMergeIntoOneItem() {
        let windows = [
            win(1, chrome, order: 0),
            win(2, chrome, order: 1),
        ]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: [1]), StageGroup(windowIDs: [2])],
            snapshot: snap(windows)
        )
        #expect(items.count == 1)
        #expect(items[0].key.rawValue == chrome)
        #expect(items[0].appIDs == [chrome])
        #expect(items[0].stages.map(\.windowIDs) == [[1], [2]])
    }

    @Test func chromeOutlookStageIsSeparateItem() {
        let windows = [
            win(1, chrome, order: 0),
            win(2, chrome, order: 1),
            win(3, outlook, order: 2),
        ]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: [1]), StageGroup(windowIDs: [2, 3])],
            snapshot: snap(windows)
        )
        #expect(items.count == 2)
        let pair = item(items, key: "com.google.Chrome+com.microsoft.Outlook")
        #expect(pair != nil)
        #expect(pair?.appIDs == [chrome, outlook])
        #expect(pair?.stages.map(\.windowIDs) == [[2, 3]])
        #expect(item(items, key: chrome)?.stages.map(\.windowIDs) == [[1]])
    }

    @Test func duplicateAppSetsMergeEvenWithDifferentWindowCounts() {
        let windows = [
            win(1, chrome, order: 0),
            win(2, chrome, order: 1),
            win(3, chrome, order: 2),
            win(4, chrome, order: 3),
        ]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: [1, 2, 3]), StageGroup(windowIDs: [4])],
            snapshot: snap(windows)
        )
        #expect(items.count == 1)
        #expect(items[0].stages.count == 2)
        #expect(items[0].stages.map(\.windowIDs) == [[1, 2, 3], [4]])
    }

    @Test func itemKeyIsOrderIndependent() {
        // Input order of app ids inside the stages must not change the key or the merge.
        let windows = [
            win(1, outlook, order: 0),
            win(2, chrome, order: 1),
            win(3, chrome, order: 2),
            win(4, outlook, order: 3),
        ]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: [1, 2]), StageGroup(windowIDs: [3, 4])],
            snapshot: snap(windows)
        )
        #expect(items.count == 1)
        #expect(items[0].key == ItemKey(appIDs: [outlook, chrome]))
        #expect(items[0].key.rawValue == "com.google.Chrome+com.microsoft.Outlook")
        #expect(items[0].stages.count == 2)
    }

    @Test func appIDsOrderedByBestWindowOrder() {
        // Chrome is in front of Outlook in the stage's own windows, but Outlook has the
        // lowest order overall, so it comes first.
        let windows = [
            win(1, chrome, order: 3),
            win(2, outlook, order: 0),
        ]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: [1, 2])],
            snapshot: snap(windows)
        )
        #expect(items.count == 1)
        #expect(items[0].appIDs == [outlook, chrome])
    }

    @Test func appIDsUseBestWindowOrderAcrossMergedStages() {
        let windows = [
            win(1, chrome, order: 5),
            win(2, outlook, order: 2),
            win(3, chrome, order: 1),
            win(4, outlook, order: 6),
        ]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: [1, 2]), StageGroup(windowIDs: [3, 4])],
            snapshot: snap(windows)
        )
        #expect(items.count == 1)
        // Chrome's best order is 1, Outlook's is 2.
        #expect(items[0].appIDs == [chrome, outlook])
    }

    @Test func appIDTiesBrokenByAppIDAscending() {
        let zeta = "com.zeta.App"
        let alpha = "com.alpha.App"
        let windows = [
            win(1, zeta, order: 0),
            win(2, alpha, order: 0),
        ]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: [1, 2])],
            snapshot: snap(windows)
        )
        #expect(items.count == 1)
        #expect(items[0].appIDs == [alpha, zeta])
        #expect(items[0].key.rawValue == "com.alpha.App+com.zeta.App")
    }

    @Test func multiStageItemHasMultiWindowLook() {
        let windows = [
            win(1, chrome, order: 0),
            win(2, chrome, order: 1),
        ]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: [1]), StageGroup(windowIDs: [2])],
            snapshot: snap(windows)
        )
        #expect(items.count == 1)
        #expect(items[0].hasMultiWindowLook)
    }

    @Test func singleStageSameAppWindowsAreNotMulti() {
        let windows = [
            win(1, chrome, order: 0),
            win(2, chrome, order: 1),
            win(3, chrome, order: 2),
        ]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: [1, 2, 3])],
            snapshot: snap(windows)
        )
        #expect(items.count == 1)
        #expect(items[0].stages.count == 1)
        #expect(!items[0].hasMultiWindowLook)
    }

    @Test func singleAppWithWindowOnOtherUserSpaceIsMulti() {
        let windows = [
            win(1, chrome, order: 0),
            win(2, chrome, space: otherUserSpace, order: 0),
        ]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: [1])],
            snapshot: snap(windows)
        )
        #expect(items.count == 1)
        #expect(items[0].hasMultiWindowLook)
    }

    @Test func singleAppWithWindowOnFullScreenSpaceIsMulti() {
        let windows = [
            win(1, chrome, order: 0),
            win(2, chrome, space: fullScreenSpace, kind: .fullscreen, order: 0),
        ]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: [1])],
            snapshot: snap(windows)
        )
        #expect(items.count == 1)
        #expect(items[0].hasMultiWindowLook)
    }

    @Test func singleAppWithMinimizedOtherSpaceWindowIsMulti() {
        let windows = [
            win(1, chrome, order: 0),
            win(2, chrome, space: otherUserSpace, order: 0, minimized: true),
        ]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: [1])],
            snapshot: snap(windows)
        )
        #expect(items[0].hasMultiWindowLook)
    }

    @Test func otherSpaceWindowOfDifferentAppDoesNotMakeItemMulti() {
        let windows = [
            win(1, chrome, order: 0),
            win(2, outlook, space: otherUserSpace, order: 0),
        ]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: [1])],
            snapshot: snap(windows)
        )
        #expect(!items[0].hasMultiWindowLook)
    }

    @Test func multiAppSingleStageIsNeverMulti() {
        let windows = [
            win(1, chrome, order: 0),
            win(2, outlook, order: 1),
            win(3, chrome, space: otherUserSpace, order: 0),
            win(4, outlook, space: fullScreenSpace, kind: .fullscreen, order: 0),
        ]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: [1, 2])],
            snapshot: snap(windows)
        )
        #expect(items.count == 1)
        #expect(!items[0].hasMultiWindowLook)
    }

    @Test func itemContainingActiveStageIsActive() {
        let windows = [
            win(1, chrome, order: 0),
            win(2, outlook, order: 1),
        ]
        let items = ItemBuilder.build(
            stages: [
                StageGroup(windowIDs: [1], isActive: false),
                StageGroup(windowIDs: [2], isActive: true),
            ],
            snapshot: snap(windows, active: [2])
        )
        #expect(items.count == 2)
        #expect(item(items, key: chrome)?.isActive == false)
        #expect(item(items, key: outlook)?.isActive == true)
    }

    @Test func noActiveStageMeansNoItemActiveRegardlessOfFrontApp() {
        let helper = "com.raycast.macos"
        let windows = [
            win(1, chrome, order: 0),
            win(2, outlook, order: 1),
        ]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: [1]), StageGroup(windowIDs: [2])],
            snapshot: snap(windows, front: [helper, chrome, outlook])
        )
        #expect(items.count == 2)
        #expect(items.allSatisfy { !$0.isActive })
    }

    @Test func activeStageInsideMergedItemMakesItemActive() {
        let windows = [
            win(1, chrome, order: 0),
            win(2, chrome, order: 1),
        ]
        let items = ItemBuilder.build(
            stages: [
                StageGroup(windowIDs: [1], isActive: false),
                StageGroup(windowIDs: [2], isActive: true),
            ],
            snapshot: snap(windows, active: [2])
        )
        #expect(items.count == 1)
        #expect(items[0].isActive)
        #expect(items[0].stages.map(\.isActive) == [false, true])
    }

    @Test func multipleActiveStagesKeepOnlyTheFirst() {
        let windows = [
            win(1, chrome, order: 0),
            win(2, outlook, order: 1),
        ]
        let items = ItemBuilder.build(
            stages: [
                StageGroup(windowIDs: [1], isActive: true),
                StageGroup(windowIDs: [2], isActive: true),
            ],
            snapshot: snap(windows)
        )
        #expect(items.count == 2)
        #expect(item(items, key: chrome)?.isActive == true)
        #expect(item(items, key: outlook)?.isActive == false)
    }

    @Test func vanishedStageIdsAreDropped() {
        let windows = [win(1, chrome, order: 0)]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: [99, 1])],
            snapshot: snap(windows)
        )
        #expect(items.count == 1)
        #expect(items[0].stages == [StageGroup(windowIDs: [1])])
    }

    @Test func fullyVanishedStageYieldsNoItem() {
        let windows = [win(1, chrome, order: 0)]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: [98, 99]), StageGroup(windowIDs: [1])],
            snapshot: snap(windows)
        )
        #expect(items.count == 1)
        #expect(items[0].key.rawValue == chrome)
    }

    @Test func emptyStageWindowListIsDropped() {
        let windows = [win(1, chrome, order: 0)]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: []), StageGroup(windowIDs: [1])],
            snapshot: snap(windows)
        )
        #expect(items.count == 1)
        #expect(items[0].stages.count == 1)
    }

    @Test func minimizedWindowsInsideStageAreIgnoredForAppSet() {
        let windows = [
            win(1, chrome, order: 0),
            win(2, outlook, order: 1, minimized: true),
        ]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: [1, 2])],
            snapshot: snap(windows)
        )
        #expect(items.count == 1)
        #expect(items[0].key.rawValue == chrome)
        #expect(items[0].stages == [StageGroup(windowIDs: [1])])
    }

    @Test func otherSpaceWindowsInsideStageAreIgnoredForAppSet() {
        let windows = [
            win(1, chrome, order: 0),
            win(2, outlook, space: otherUserSpace, order: 0),
            win(3, other, space: fullScreenSpace, kind: .fullscreen, order: 0),
        ]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: [1, 2, 3])],
            snapshot: snap(windows)
        )
        #expect(items.count == 1)
        #expect(items[0].key.rawValue == chrome)
        #expect(items[0].appIDs == [chrome])
        #expect(items[0].stages == [StageGroup(windowIDs: [1])])
        #expect(!items[0].hasMultiWindowLook)
    }

    @Test func stageOfOnlyIgnoredWindowsYieldsNoItem() {
        let windows = [
            win(1, outlook, order: 0, minimized: true),
            win(2, chrome, space: otherUserSpace, order: 0),
        ]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: [1, 2])],
            snapshot: snap(windows)
        )
        #expect(items.isEmpty)
    }

    @Test func windowIDInTwoStagesIsKeptOnlyInFirst() {
        let windows = [
            win(1, chrome, order: 0),
            win(2, outlook, order: 1),
        ]
        let items = ItemBuilder.build(
            stages: [
                StageGroup(windowIDs: [1]),
                StageGroup(windowIDs: [1, 2]),
            ],
            snapshot: snap(windows)
        )
        #expect(items.count == 2)
        #expect(item(items, key: chrome)?.stages == [StageGroup(windowIDs: [1])])
        #expect(item(items, key: outlook)?.stages == [StageGroup(windowIDs: [2])])
    }

    @Test func duplicateIDWithinOneStageIsDeduplicated() {
        let windows = [win(1, chrome, order: 0)]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: [1, 1])],
            snapshot: snap(windows)
        )
        #expect(items.count == 1)
        #expect(items[0].stages == [StageGroup(windowIDs: [1])])
    }

    @Test func stageWindowIDsSortedFrontToBack() {
        let windows = [
            win(5, chrome, order: 4),
            win(6, chrome, order: 1),
            win(7, chrome, order: 1),
        ]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: [5, 7, 6])],
            snapshot: snap(windows)
        )
        #expect(items[0].stages == [StageGroup(windowIDs: [6, 7, 5])])
    }

    @Test func itemStagesAndOutputItemsAreMostRecentFirst() {
        // Input order is deliberately the reverse of recency.
        let windows = [
            win(1, chrome, order: 5),
            win(2, chrome, order: 2),
            win(3, outlook, order: 0),
            win(4, other, order: 3),
        ]
        let items = ItemBuilder.build(
            stages: [
                StageGroup(windowIDs: [1]),
                StageGroup(windowIDs: [2]),
                StageGroup(windowIDs: [4]),
                StageGroup(windowIDs: [3]),
            ],
            snapshot: snap(windows)
        )
        // Output: Outlook (lead order 0), Chrome (lead order 2), other (lead order 3).
        #expect(items.map(\.key.rawValue) == [outlook, chrome, other])
        // Chrome stages: stage holding window 2 (order 2) before stage holding window 1 (order 5).
        #expect(items[1].stages.map(\.windowIDs) == [[2], [1]])
    }

    @Test func outputOrderFollowsFirstStageLeadWindow() {
        // Chrome has a stage whose lead window is order 0, so Chrome leads even though
        // Outlook's window has order 1 in an earlier-listed stage.
        let windows = [
            win(1, outlook, order: 1),
            win(2, chrome, order: 0),
            win(3, chrome, order: 4),
        ]
        let items = ItemBuilder.build(
            stages: [
                StageGroup(windowIDs: [1]),
                StageGroup(windowIDs: [3]),
                StageGroup(windowIDs: [2]),
            ],
            snapshot: snap(windows)
        )
        #expect(items.map(\.key.rawValue) == [chrome, outlook])
        #expect(items[0].stages.map(\.windowIDs) == [[2], [3]])
    }

    @Test func unknownWindowIDsAndDuplicateSnapshotWindowsDoNotCrash() {
        // Duplicate id in the snapshot: the first occurrence (Chrome) wins.
        let windows = [
            win(1, chrome, order: 0),
            win(1, outlook, order: 0),
        ]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: [1, 1000, 1001])],
            snapshot: snap(windows)
        )
        #expect(items.count == 1)
        #expect(items[0].key.rawValue == chrome)
        #expect(items[0].stages == [StageGroup(windowIDs: [1])])
    }

    @Test func windowWithEmptyAppIDIsIgnored() {
        let windows = [
            win(1, "", order: 0),
            win(2, chrome, order: 1),
        ]
        let items = ItemBuilder.build(
            stages: [StageGroup(windowIDs: [1, 2])],
            snapshot: snap(windows)
        )
        #expect(items.count == 1)
        #expect(items[0].appIDs == [chrome])
        #expect(items[0].stages == [StageGroup(windowIDs: [2])])
    }

    @Test func itemInvariantsHoldForMixedInput() {
        let windows = [
            win(1, chrome, order: 0),
            win(2, outlook, order: 1),
            win(3, chrome, order: 2),
            win(4, other, order: 3),
            win(5, chrome, space: otherUserSpace, order: 0),
        ]
        let items = ItemBuilder.build(
            stages: [
                StageGroup(windowIDs: [3, 1], isActive: true),
                StageGroup(windowIDs: [2, 5]),
                StageGroup(windowIDs: [4]),
            ],
            snapshot: snap(windows, active: [1, 3])
        )
        for item in items {
            #expect(item.key == ItemKey(appIDs: item.appIDs))
            #expect(!item.stages.isEmpty)
            #expect(item.isActive == item.stages.contains { $0.isActive })
        }
        let activeCount = items.filter(\.isActive).count
        #expect(activeCount == 1)
        #expect(items.count == 3)
    }
}

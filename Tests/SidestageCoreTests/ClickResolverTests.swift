import Testing
@testable import SidestageCore

@Suite struct ClickResolverTests {
    // Current Space is 1 unless a test says otherwise.

    fileprivate static func win(
        _ id: WindowID,
        app: AppID = "com.a",
        space: SpaceID = 1,
        kind: SpaceKind = .user,
        order: Int = 0,
        minimized: Bool = false
    ) -> WindowInfo {
        WindowInfo(
            id: id, appID: app, appName: app, spaceID: space, spaceKind: kind,
            order: order, isMinimized: minimized)
    }

    fileprivate static func snap(
        _ windows: [WindowInfo], current: SpaceID = 1
    ) -> SystemSnapshot {
        SystemSnapshot(currentSpaceID: current, windows: windows)
    }

    fileprivate static func item(
        apps: [AppID],
        stages: [[WindowID]],
        active: Bool = false,
        multi: Bool = false
    ) -> AppGroupItem {
        AppGroupItem(
            key: ItemKey(appIDs: apps),
            appIDs: apps,
            stages: stages.enumerated().map { index, ids in
                StageGroup(windowIDs: ids, isActive: active && index == 0)
            },
            isActive: active,
            hasMultiWindowLook: multi)
    }

    // MARK: Rule 14

    @Test func rule14InactiveSingleStageActivatesFrontWindow() {
        let s = Self.snap([Self.win(3, order: 0), Self.win(1, order: 1)])
        let i = Self.item(apps: ["com.a"], stages: [[3, 1]])
        for mode in MultiWindowClick.allCases {
            #expect(ClickResolver.resolve(i, snapshot: s, mode: mode) == .activateWindow(3))
        }
    }

    @Test func rule14ActiveItemWithoutMultiLookIsNoneForEveryMode() {
        let s = Self.snap([Self.win(3), Self.win(1, order: 1)])
        let i = Self.item(apps: ["com.a"], stages: [[3, 1]], active: true)
        for mode in MultiWindowClick.allCases {
            #expect(ClickResolver.resolve(i, snapshot: s, mode: mode) == .none)
        }
    }

    @Test func rule14FrontWindowGoneUsesNextLiveWindow() {
        let s = Self.snap([Self.win(1, order: 1), Self.win(2, order: 2)])
        let i = Self.item(apps: ["com.a"], stages: [[9, 1, 2]])
        #expect(ClickResolver.resolve(i, snapshot: s, mode: .automatic) == .activateWindow(1))
    }

    @Test func rule14AllWindowsGoneIsNone() {
        let s = Self.snap([Self.win(5, app: "com.b")])
        let i = Self.item(apps: ["com.a"], stages: [[9, 8]])
        #expect(ClickResolver.resolve(i, snapshot: s, mode: .automatic) == .none)
    }

    @Test func rule14MinimizedFrontWindowIsSkipped() {
        let s = Self.snap([Self.win(3, minimized: true), Self.win(4, order: 1)])
        let i = Self.item(apps: ["com.a"], stages: [[3, 4]])
        #expect(ClickResolver.resolve(i, snapshot: s, mode: .windowList) == .activateWindow(4))
    }

    @Test func rule14ItemWithNoStagesAndNoWindowsIsNone() {
        let s = Self.snap([])
        let i = Self.item(apps: ["com.a"], stages: [])
        #expect(ClickResolver.resolve(i, snapshot: s, mode: .automatic) == .none)
    }

    @Test func rule14StagesWithUnknownIDsAreSkipped() {
        let s = Self.snap([Self.win(7, order: 0)])
        let i = Self.item(apps: ["com.a"], stages: [[1, 2], [7]])
        #expect(ClickResolver.resolve(i, snapshot: s, mode: .automatic) == .activateWindow(7))
    }

    // MARK: Rule 15

    @Test func rule15AutomaticMultiLookGivesNativeExpose() {
        let s = Self.snap([Self.win(1), Self.win(2, order: 1)])
        let i = Self.item(apps: ["com.a"], stages: [[1], [2]], multi: true)
        #expect(ClickResolver.resolve(i, snapshot: s, mode: .automatic) == .nativeExpose("com.a"))
    }

    @Test func rule15AutomaticMultiLookWhenActiveGivesNativeExpose() {
        let s = Self.snap([Self.win(1), Self.win(2, order: 1)])
        let i = Self.item(apps: ["com.a"], stages: [[1], [2]], active: true, multi: true)
        #expect(ClickResolver.resolve(i, snapshot: s, mode: .automatic) == .nativeExpose("com.a"))
    }

    @Test func rule15AutomaticWithFullScreenWindowGivesWindowList() {
        let fs = Self.win(9, space: 7, kind: .fullscreen)
        let s = Self.snap([Self.win(1), fs])
        let i = Self.item(apps: ["com.a"], stages: [[1]], multi: true)
        let expected = ClickResolver.chooserWindows(for: "com.a", snapshot: s)
        #expect(ClickResolver.resolve(i, snapshot: s, mode: .automatic)
            == .windowList(appID: "com.a", windows: expected))
        #expect(expected.contains(fs))
    }

    @Test func rule15WindowListModeListsAllWindowsInChooserOrder() {
        let s = Self.snap([
            Self.win(10, space: 1, order: 1),
            Self.win(11, space: 1, order: 0, minimized: true),
            Self.win(12, space: 1, order: 2),
            Self.win(20, space: 2, order: 0),
            Self.win(30, space: 7, kind: .fullscreen, order: 0),
            Self.win(40, app: "com.b", space: 1, order: 0),
        ])
        let i = Self.item(apps: ["com.a"], stages: [[10]], multi: true)
        let expectedIDs: [WindowID] = [10, 12, 11, 20, 30]
        guard case .windowList(let app, let windows) = ClickResolver.resolve(i, snapshot: s, mode: .windowList) else {
            Issue.record("expected .windowList")
            return
        }
        #expect(app == "com.a")
        #expect(windows.map(\.id) == expectedIDs)
    }

    @Test func rule15WindowListModeAlwaysWindowListEvenWhenActive() {
        let s = Self.snap([Self.win(1)])
        let i = Self.item(apps: ["com.a"], stages: [[1]], active: true, multi: true)
        if case .windowList(_, let windows) = ClickResolver.resolve(i, snapshot: s, mode: .windowList) {
            #expect(windows.map(\.id) == [1])
        } else {
            Issue.record("expected .windowList")
        }
    }

    @Test func rule15ActivateThenChooseInactiveActivatesMostRecentStage() {
        let s = Self.snap([
            Self.win(1, order: 0),
            Self.win(2, order: 1),
            Self.win(3, order: 2),
        ])
        // stages[0] is the most recent stage; its front window is 2 (stage order wins over id).
        let i = Self.item(apps: ["com.a"], stages: [[2], [1, 3]], multi: true)
        #expect(ClickResolver.resolve(i, snapshot: s, mode: .activateThenChoose) == .activateWindow(2))
    }

    @Test func rule15ActivateThenChooseActiveOpensChooser() {
        let s = Self.snap([Self.win(1), Self.win(2, order: 1)])
        let i = Self.item(apps: ["com.a"], stages: [[1], [2]], active: true, multi: true)
        if case .windowList(let app, let windows) = ClickResolver.resolve(i, snapshot: s, mode: .activateThenChoose) {
            #expect(app == "com.a")
            #expect(windows.map(\.id) == [1, 2])
        } else {
            Issue.record("expected .windowList")
        }
    }

    @Test func activateThenChooseSkipsMinimizedFrontWindow() {
        let s = Self.snap([Self.win(1, minimized: true), Self.win(2, order: 1)])
        let i = Self.item(apps: ["com.a"], stages: [[1, 2]], multi: true)
        #expect(ClickResolver.resolve(i, snapshot: s, mode: .activateThenChoose) == .activateWindow(2))
    }

    @Test func activateThenChooseWithOnlyMinimizedWindowsOpensChooser() {
        let s = Self.snap([Self.win(1, minimized: true)])
        let i = Self.item(apps: ["com.a"], stages: [[1]], multi: true)
        if case .windowList(_, let windows) = ClickResolver.resolve(i, snapshot: s, mode: .activateThenChoose) {
            #expect(windows.map(\.id) == [1])
        } else {
            Issue.record("expected .windowList")
        }
    }

    // MARK: Rule 16

    @Test func rule16MultiAppItemUsesFirstAppWindowsOnly() {
        let s = Self.snap([
            Self.win(1, app: "com.a", order: 0),
            Self.win(2, app: "com.b", order: 1),
            Self.win(3, app: "com.a", order: 2),
            Self.win(4, app: "com.b", order: 3),
        ])
        // Two stages, multi-app item; appIDs sorted by recency: com.a first.
        let i = AppGroupItem(
            key: ItemKey(appIDs: ["com.a", "com.b"]),
            appIDs: ["com.a", "com.b"],
            stages: [StageGroup(windowIDs: [1, 2]), StageGroup(windowIDs: [4, 3])],
            isActive: false,
            hasMultiWindowLook: true)
        #expect(ClickResolver.resolve(i, snapshot: s, mode: .automatic) == .nativeExpose("com.a"))
        #expect(ClickResolver.resolve(i, snapshot: s, mode: .windowList)
            == .windowList(appID: "com.a", windows: [
                Self.win(1, app: "com.a", order: 0),
                Self.win(3, app: "com.a", order: 2),
            ]))
        // activateThenChoose inactive still activates the front window of the most recent stage,
        // which here is a com.a window (1).
        #expect(ClickResolver.resolve(i, snapshot: s, mode: .activateThenChoose) == .activateWindow(1))
    }

    @Test func multiAppItemWithNoFirstAppWindowsIsNone() {
        // com.a has no windows left; com.b does. The chooser and Exposé use com.a only.
        let s = Self.snap([Self.win(2, app: "com.b")])
        let i = AppGroupItem(
            key: ItemKey(appIDs: ["com.a", "com.b"]),
            appIDs: ["com.a", "com.b"],
            stages: [StageGroup(windowIDs: [2]), StageGroup(windowIDs: [9])],
            isActive: false,
            hasMultiWindowLook: true)
        #expect(ClickResolver.resolve(i, snapshot: s, mode: .automatic) == .none)
        #expect(ClickResolver.resolve(i, snapshot: s, mode: .windowList) == .none)
    }

    @Test func multiLookWithNoAppWindowsIsNoneForEveryMode() {
        let s = Self.snap([Self.win(1, app: "com.b")])
        let i = Self.item(apps: ["com.a"], stages: [[9]], multi: true)
        for mode in MultiWindowClick.allCases {
            #expect(ClickResolver.resolve(i, snapshot: s, mode: mode) == .none)
        }
    }

    @Test func emptyAppIDsIsNone() {
        let s = Self.snap([Self.win(1)])
        let i = AppGroupItem(
            key: ItemKey(appIDs: [String]()), appIDs: [], stages: [StageGroup(windowIDs: [1])],
            isActive: false, hasMultiWindowLook: true)
        #expect(ClickResolver.resolve(i, snapshot: s, mode: .windowList) == .none)
    }

    // MARK: chooserWindows

    @Test func chooserOrderCurrentSpaceFirstThenSpaceIDThenMinimizedThenOrderThenID() {
        let s = Self.snap([
            Self.win(50, space: 5, order: 0),
            Self.win(60, space: 1, order: 0, minimized: true),
            Self.win(61, space: 1, order: 3),
            Self.win(62, space: 1, order: 1),
            Self.win(63, space: 1, order: 1),
            Self.win(70, space: 2, order: 0),
            Self.win(80, space: 1, order: 0, minimized: true),
        ], current: 1)
        #expect(ClickResolver.chooserWindows(for: "com.a", snapshot: s).map(\.id)
            == [62, 63, 61, 60, 80, 70, 50])
    }

    @Test func chooserCurrentSpaceNotLowestIDStillFirst() {
        // Current Space is 9; it must come before lower-numbered Spaces.
        let s = Self.snap([
            Self.win(1, space: 2, order: 0),
            Self.win(2, space: 9, order: 0),
        ], current: 9)
        #expect(ClickResolver.chooserWindows(for: "com.a", snapshot: s).map(\.id) == [2, 1])
    }

    @Test func chooserFiltersByAppAndDropsDuplicatesFirstWins() {
        let s = Self.snap([
            Self.win(1, app: "com.a", order: 0),
            Self.win(2, app: "com.b", order: 0),
            Self.win(1, app: "com.a", order: 5),
            Self.win(3, app: "com.a", order: 1),
        ])
        let result = ClickResolver.chooserWindows(for: "com.a", snapshot: s)
        #expect(result.map(\.id) == [1, 3])
        #expect(result.first?.order == 0)
    }

    @Test func chooserForUnknownAppIsEmpty() {
        let s = Self.snap([Self.win(1)])
        #expect(ClickResolver.chooserWindows(for: "com.zzz", snapshot: s).isEmpty)
    }

    @Test func chooserIncludesMinimizedWindows() {
        let s = Self.snap([Self.win(1, minimized: true)])
        #expect(ClickResolver.chooserWindows(for: "com.a", snapshot: s).map(\.id) == [1])
    }

    @Test func itemWithNoStagesActivatesTheAppsFrontWindowElsewhere() {
        let windows = [
            WindowInfo(id: 5, appID: "com.a", appName: "A", spaceID: 3, order: 1),
            WindowInfo(id: 6, appID: "com.a", appName: "A", spaceID: 3, order: 0, isMinimized: true),
        ]
        let snap = SystemSnapshot(currentSpaceID: 1, windows: windows)
        let item = AppGroupItem(
            key: ItemKey("com.a"), appIDs: ["com.a"], stages: [], isActive: false,
            hasMultiWindowLook: false)
        #expect(ClickResolver.resolve(item, snapshot: snap, mode: .automatic) == .activateWindow(5))
    }

    @Test func itemOfADesktopChoosesAmongItsWindowsThereOnly() {
        // com.a: one window here, two on desktop 3, one on desktop 4.
        let windows = [
            Self.win(1, space: 1), Self.win(5, space: 3, order: 0), Self.win(6, space: 3, order: 1),
            Self.win(7, space: 4),
        ]
        let snap = Self.snap(windows)
        let onThree = AppGroupItem(
            key: ItemKey("com.a"), appIDs: ["com.a"], stages: [], isActive: false,
            hasMultiWindowLook: true, elsewhereWindowIDs: [5, 6], spaceID: 3)
        #expect(ClickResolver.resolve(onThree, snapshot: snap, mode: .windowList)
            == .windowList(appID: "com.a", windows: [windows[1], windows[2]]))
        let onFour = AppGroupItem(
            key: ItemKey("com.a"), appIDs: ["com.a"], stages: [], isActive: false,
            hasMultiWindowLook: false, elsewhereWindowIDs: [7], spaceID: 4)
        for mode in MultiWindowClick.allCases {
            #expect(ClickResolver.resolve(onFour, snapshot: snap, mode: mode) == .activateWindow(7))
        }
    }
}

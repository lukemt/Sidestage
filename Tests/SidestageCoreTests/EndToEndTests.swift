import Testing
@testable import SidestageCore

private let space: SpaceID = 1
private let chrome = "com.google.Chrome"
private let outlook = "com.microsoft.Outlook"
private let notes = "com.apple.Notes"
private let xcode = "com.apple.dt.Xcode"

private func win(_ id: WindowID, _ app: String, order: Int, space: SpaceID = 1,
                 kind: SpaceKind = .user, minimized: Bool = false) -> WindowInfo {
    WindowInfo(id: id, appID: app, appName: app, spaceID: space, spaceKind: kind,
               order: order, isMinimized: minimized)
}

private struct Pipeline {
    var engine = StripEngine()
    var settings = SidestageSettings()
    var ranks: RankStore {
        get { RankStore(ranks: settings.pinnedRanks) }
        set { settings.pinnedRanks = newValue.ranks }
    }
    var recency: RecencyTracker { engine.recency }

    mutating func run(_ s: SystemSnapshot) -> (items: [AppGroupItem], strip: Strip) {
        let o = engine.update(snapshot: s, settings: settings)
        return (o.items, o.strip)
    }
}

private func keys(_ section: [StripItem]) -> [ItemKey] { section.compactMap { $0.appGroup?.key } }

@Suite struct EndToEndTests {
    @Test func twoChromeStagesMergeIntoOneMultiWindowItem() {
        var p = Pipeline()
        let s = SystemSnapshot(
            currentSpaceID: space,
            windows: [win(1, chrome, order: 0), win(2, chrome, order: 1), win(3, notes, order: 2)],
            axStages: [[2]], activeStage: [1], appFrontOrder: [chrome, notes])
        let r = p.run(s)
        let item = r.strip.recent.compactMap(\.appGroup).first { $0.key == ItemKey(chrome) }
        #expect(item?.stages.count == 2)
        #expect(item?.hasMultiWindowLook == true)
        #expect(item?.isActive == true)
        #expect(ClickResolver.resolve(item!, snapshot: s, mode: .automatic) == .nativeExpose(chrome))
        #expect(ClickResolver.resolve(item!, snapshot: s, mode: .activateThenChoose)
                == .windowList(appID: chrome, windows: ClickResolver.chooserWindows(for: chrome, snapshot: s)))
    }

    @Test func chromeOutlookStageIsSeparateTwoIconItem() {
        var p = Pipeline()
        let s = SystemSnapshot(
            currentSpaceID: space,
            windows: [win(1, chrome, order: 0), win(2, chrome, order: 1), win(3, outlook, order: 2)],
            axStages: [[2, 3]], activeStage: [1], appFrontOrder: [chrome, outlook])
        let r = p.run(s)
        let k = ItemKey(appIDs: [chrome, outlook])
        let two = r.items.first { $0.key == k }
        #expect(two?.appIDs.count == 2)
        #expect(two?.hasMultiWindowLook == false)
        #expect(r.items.contains { $0.key == ItemKey(chrome) })
        #expect(two.map { ClickResolver.resolve($0, snapshot: s, mode: .automatic) } == .activateWindow(2))
    }

    @Test func overflowStageIsRememberedAfterLeavingAXList() {
        var p = Pipeline()
        let w = [win(1, chrome, order: 0), win(2, notes, order: 1), win(3, outlook, order: 2), win(4, xcode, order: 3)]
        let s1 = SystemSnapshot(currentSpaceID: space, windows: w,
                                axStages: [[2], [3, 4]], activeStage: [1])
        let r1 = p.run(s1)
        #expect(r1.items.contains { $0.key == ItemKey(appIDs: [outlook, xcode]) })
        // Stage [3,4] overflowed out of AX.
        let s2 = SystemSnapshot(currentSpaceID: space, windows: w,
                                axStages: [[2]], activeStage: [1])
        let r2 = p.run(s2)
        #expect(r2.items.contains { $0.key == ItemKey(appIDs: [outlook, xcode]) })
        #expect(r2.items.count == 3)
    }

    @Test func activeHighlightIgnoresFrontAppOrder() {
        var p = Pipeline()
        let s = SystemSnapshot(
            currentSpaceID: space,
            windows: [win(1, chrome, order: 0), win(2, notes, order: 1)],
            axStages: [[2]], activeStage: [1], appFrontOrder: [notes, chrome])
        let r = p.run(s)
        let active = r.items.filter(\.isActive).map(\.key)
        #expect(active == [ItemKey(chrome)])
    }


    @Test func capAppliesToRecentOnly() {
        var p = Pipeline()
        p.settings.maxRecent = 2
        p.ranks.pin(ItemKey(notes), at: nil)
        let apps = [chrome, notes, outlook, xcode, "com.apple.Mail"]
        let w = apps.enumerated().map { win(WindowID($0.offset + 1), $0.element, order: $0.offset) }
        let s = SystemSnapshot(currentSpaceID: space, windows: w,
                               axStages: [[2], [3], [4], [5]], activeStage: [1])
        let r = p.run(s)
        #expect(r.strip.pinned.count == 1)
        #expect(r.strip.recent.count == 2)
        #expect(!keys(r.strip.recent).contains(ItemKey(notes)))
    }


    @Test func activatedUnstampedItemIsFirstInSamePass() {
        var p = Pipeline()
        let w = [win(1, chrome, order: 0), win(2, notes, order: 1)]
        _ = p.run(SystemSnapshot(currentSpaceID: space, windows: w, axStages: [[2]], activeStage: [1],
                                 appFrontOrder: [chrome, notes]))
        let r = p.run(SystemSnapshot(currentSpaceID: space, windows: w, axStages: [[1]], activeStage: [2],
                                     appFrontOrder: [chrome, notes]))
        #expect(keys(r.strip.recent) == [ItemKey(notes), ItemKey(chrome)])
        let r2 = p.run(SystemSnapshot(currentSpaceID: space, windows: w, axStages: [[2]], activeStage: [1],
                                      appFrontOrder: [notes, chrome]))
        #expect(keys(r2.strip.recent) == [ItemKey(chrome), ItemKey(notes)])
    }

    @Test func switchingBetweenStagesOfSameItemIssuesNoStamp() {
        var p = Pipeline()
        let w = [win(1, chrome, order: 0), win(2, chrome, order: 1), win(3, notes, order: 2)]
        _ = p.run(SystemSnapshot(currentSpaceID: space, windows: w, axStages: [[2], [3]], activeStage: [1]))
        let counter = p.recency.counter
        let r = p.run(SystemSnapshot(currentSpaceID: space, windows: w, axStages: [[1], [3]], activeStage: [2]))
        #expect(p.recency.counter == counter)
        #expect(keys(r.strip.recent).first == ItemKey(chrome))
    }

    @Test func stampsOfDeadAppsArePrunedAndRelaunchIsUnstamped() {
        var p = Pipeline()
        let w = [win(1, chrome, order: 0), win(2, notes, order: 1)]
        _ = p.run(SystemSnapshot(currentSpaceID: space, windows: w, axStages: [[2]], activeStage: [2]))
        #expect(p.recency.stamp(for: ItemKey(notes)) != nil)
        // Notes quits, Chrome active.
        _ = p.run(SystemSnapshot(currentSpaceID: space, windows: [w[0]], activeStage: [1]))
        #expect(p.recency.stamps.keys.contains(ItemKey(notes)) == false)
        // Notes relaunches in the background, but is frontmost in appFrontOrder: unstamped, so after stamped Chrome.
        let r = p.run(SystemSnapshot(currentSpaceID: space, windows: w, axStages: [[2]], activeStage: [1],
                                     appFrontOrder: [notes, chrome]))
        #expect(keys(r.strip.recent) == [ItemKey(chrome), ItemKey(notes)])
    }
}

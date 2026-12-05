import Foundation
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
    // Not the defaults: three recent items and calls at the top, as these tests were written for.
    var settings = SidestageSettings(maxRecent: 3, callsAtTop: true)
    var ranks: RankStore {
        get { RankStore(ranks: settings.pinnedRanks) }
        set { settings.pinnedRanks = newValue.ranks }
    }
    var recency: RecencyTracker { engine.recency }

    mutating func run(
        _ s: SystemSnapshot, statuses: [AppID: AppStatus] = [:]
    ) -> (items: [AppGroupItem], strip: Strip) {
        let o = engine.update(snapshot: s, settings: settings, statuses: statuses)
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
        let item = r.strip.tailItems.compactMap(\.appGroup).first { $0.key == ItemKey(chrome) }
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
        #expect(r.strip.pinnedItems.count == 1)
        #expect(r.strip.tailItems.count == 2)
        #expect(!keys(r.strip.tailItems).contains(ItemKey(notes)))
    }


    @Test func activatedUnstampedItemIsFirstInSamePass() {
        var p = Pipeline()
        let w = [win(1, chrome, order: 0), win(2, notes, order: 1)]
        _ = p.run(SystemSnapshot(currentSpaceID: space, windows: w, axStages: [[2]], activeStage: [1],
                                 appFrontOrder: [chrome, notes]))
        let r = p.run(SystemSnapshot(currentSpaceID: space, windows: w, axStages: [[1]], activeStage: [2],
                                     appFrontOrder: [chrome, notes]))
        #expect(keys(r.strip.tailItems) == [ItemKey(notes), ItemKey(chrome)])
        let r2 = p.run(SystemSnapshot(currentSpaceID: space, windows: w, axStages: [[2]], activeStage: [1],
                                      appFrontOrder: [notes, chrome]))
        #expect(keys(r2.strip.tailItems) == [ItemKey(chrome), ItemKey(notes)])
    }

    @Test func switchingBetweenStagesOfSameItemIssuesNoStamp() {
        var p = Pipeline()
        let w = [win(1, chrome, order: 0), win(2, chrome, order: 1), win(3, notes, order: 2)]
        _ = p.run(SystemSnapshot(currentSpaceID: space, windows: w, axStages: [[2], [3]], activeStage: [1]))
        let counter = p.recency.counter
        let r = p.run(SystemSnapshot(currentSpaceID: space, windows: w, axStages: [[1], [3]], activeStage: [2]))
        #expect(p.recency.counter == counter)
        #expect(keys(r.strip.tailItems).first == ItemKey(chrome))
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
        #expect(keys(r.strip.tailItems) == [ItemKey(chrome), ItemKey(notes)])
    }

    // Rule 18.
    @Test func fullScreenWindowsAreItemsBetweenTheSpaceGroups() {
        var p = Pipeline()
        p.ranks.pin(ItemKey(chrome))
        p.ranks.pin(ItemKey(notes))
        // Mission Control: desktop 1, Xcode full screen (5), Outlook full screen (6), desktop 2.
        let s = SystemSnapshot(
            currentSpaceID: space,
            windows: [
                win(1, chrome, order: 0), win(2, notes, order: 0, space: 2),
                win(3, xcode, order: 0, space: 5, kind: .fullscreen),
                win(4, outlook, order: 0, space: 6, kind: .fullscreen),
                win(5, chrome, order: 0, space: 7, kind: .fullscreen),
            ],
            activeStage: [1], spaceOrder: [1, 5, 6, 2, 7])
        let r = p.run(s)
        #expect(r.strip.pinnedItems.map(\.id) == [
            "app:\(chrome)@1", "fullscreen:3", "fullscreen:4", "app:\(notes)@2", "fullscreen:5",
        ])
        // Neighbouring full-screen windows share a group.
        #expect(r.strip.pinnedGroupStarts == [1, 3, 4])
        #expect(r.strip.tailItems.isEmpty)

        // Chrome's full-screen window is no window of the Chrome item: no pile, a plain click.
        let item = r.strip.pinnedItems[0].appGroup!
        #expect(!item.hasMultiWindowLook)
        let seen = p.engine.update(snapshot: s, settings: p.settings).itemSnapshot
        #expect(seen.windows.map(\.id) == [1, 2])
        #expect(ClickResolver.resolve(item, snapshot: seen, mode: .automatic) == .none)
    }

    @Test func fullScreenWindowsNeedNoPinnedItemsAndNoOtherSpaces() {
        var p = Pipeline()
        p.settings.showOtherSpaces = false
        let s = SystemSnapshot(
            currentSpaceID: space,
            windows: [win(1, chrome, order: 0), win(3, xcode, order: 0, space: 5, kind: .fullscreen)],
            activeStage: [1], spaceOrder: [1, 5])
        let r = p.run(s)
        // Desktop 1's group (Chrome in its recency tail), then the full-screen window.
        #expect(r.strip.pinned.map(\.id) == ["app:" + chrome, "fullscreen:3"])
        #expect(r.strip.pinnedGroupStarts == [1])
        #expect(keys(r.strip.tailItems) == [ItemKey(chrome)])
        // An app that is full screen only has no dimmed item besides.
        p.settings.showOtherSpaces = true
        #expect(keys(p.run(s).strip.tailItems) == [ItemKey(chrome)])

        // On the full-screen Space itself (rule 13): its own item, the desktop's apps dimmed.
        var there = s
        there.currentSpaceID = 5
        there.currentSpaceIsFullScreen = true
        let fs = p.run(there).strip
        #expect(fs.pinnedItems.map(\.id) == ["fullscreen:3"])
        #expect(keys(fs.tailItems) == [ItemKey(chrome)])
        #expect(fs.tailItems[0].appGroup?.elsewhereWindowIDs == [1])
        // Nothing is stamped while there.
        #expect(p.recency.stamps[ItemKey(xcode)] == nil)
    }

    @Test func fullScreenSettingOffKeepsTheOldRules() {
        var p = Pipeline()
        p.settings.showFullScreenWindows = false
        let s = SystemSnapshot(
            currentSpaceID: space,
            windows: [
                win(1, chrome, order: 0), win(5, chrome, order: 0, space: 7, kind: .fullscreen),
                win(3, xcode, order: 0, space: 5, kind: .fullscreen),
            ],
            activeStage: [1], spaceOrder: [1, 5, 7])
        let r = p.run(s)
        #expect(r.strip.pinnedItems.isEmpty)
        // A full-screen window is a window of its Space like any other: Chrome here, Xcode on
        // Space 5 and Chrome again on Space 7, each in its desktop's group (rule 9).
        #expect(r.strip.tailItems.map(\.id) == [
            "app:\(chrome)@1", "app:\(xcode)@5", "app:\(chrome)@7",
        ])
        let here = r.strip.tailItems[0].appGroup!
        #expect(!here.hasMultiWindowLook)
        let there = r.strip.tailItems[2].appGroup!
        #expect(ClickResolver.resolve(there, snapshot: s, mode: .automatic) == .activateWindow(5))
    }

    // Rules 19-22.
    private func call(start: TimeInterval = 0, _ prominence: StatusProminence = .top) -> AppStatus {
        AppStatus(state: "call", prominence: prominence, startedAt: Date(timeIntervalSinceReferenceDate: start))
    }

    @Test func statusOnlyRerunKeepsRecencyAndStageMemory() {
        var p = Pipeline()
        let w = [win(1, chrome, order: 0), win(2, notes, order: 1), win(3, outlook, order: 2), win(4, xcode, order: 3)]
        // Outlook+Xcode overflowed out of AX after the first reading; only memory keeps them together.
        _ = p.run(SystemSnapshot(currentSpaceID: space, windows: w, axStages: [[2], [3, 4]], activeStage: [3, 4]))
        let s = SystemSnapshot(currentSpaceID: space, windows: w, axStages: [[2]], activeStage: [1])
        let before = p.run(s)
        let recency = p.recency
        let stages = p.engine.tracker.rememberedStages(for: s)

        var book = StatusBook()
        book.set(call(), for: outlook, source: .mic)
        let during = p.run(s, statuses: book.resolved())
        #expect(keys(during.strip.live) == [ItemKey(appIDs: [outlook, xcode])])
        #expect(!keys(during.strip.tailItems).contains(ItemKey(appIDs: [outlook, xcode])))
        #expect(during.items == before.items)
        #expect(p.recency == recency)

        book.clear(app: outlook, source: .mic)
        let after = p.run(s, statuses: book.resolved())
        #expect(after.strip == before.strip)
        #expect(after.items == before.items)
        #expect(p.recency == recency)
        #expect(p.engine.tracker.rememberedStages(for: s)?.active == stages?.active)
        #expect(p.engine.tracker.rememberedStages(for: s)?.parked == stages?.parked)
        #expect(keys(after.strip.tailItems) == [ItemKey(chrome), ItemKey(appIDs: [outlook, xcode]), ItemKey(notes)])
    }

    @Test func callsAtTopOffKeepsACallInPlaceAndInTheList() {
        var p = Pipeline()
        p.settings.maxRecent = 1
        p.settings.callsAtTop = false
        let w = [win(1, chrome, order: 0), win(2, notes, order: 1), win(3, outlook, order: 2)]
        let s = SystemSnapshot(currentSpaceID: space, windows: w, axStages: [[2], [3]], activeStage: [1])
        let before = p.run(s)
        #expect(!keys(before.strip.tailItems).contains(ItemKey(outlook)))

        // Whoever asks for the top with a call (the detector, a helper) is kept in place instead.
        let during = p.run(s, statuses: [outlook: call()])
        #expect(during.strip.live.isEmpty)
        #expect(keys(during.strip.tailItems).contains(ItemKey(outlook)))
        // Another state asking for the top still gets the live section.
        var other = call()
        other.state = "recording"
        #expect(keys(p.run(s, statuses: [outlook: other]).strip.live) == [ItemKey(outlook)])

        p.settings.callsAtTop = true
        #expect(keys(p.run(s, statuses: [outlook: call()]).strip.live) == [ItemKey(outlook)])
    }

    @Test func callOnAnotherDesktopIsLiveWithOtherSpacesOff() {
        var p = Pipeline()
        p.settings.showOtherSpaces = false
        p.settings.maxRecent = 1
        let discord = "com.hnc.Discord"
        let s = SystemSnapshot(
            currentSpaceID: space,
            windows: [win(1, chrome, order: 0), win(2, notes, order: 1), win(3, discord, order: 0, space: 2)],
            axStages: [[2]], activeStage: [1])
        let r = p.run(s, statuses: [discord: call(), "com.tlphn.Telephone": call(start: 5)])
        // The live item stands for Discord's windows on desktop 2 (rule 9).
        #expect(r.strip.live.map(\.id) == ["app:\(discord)@2", "status:com.tlphn.Telephone"])
        let item = r.strip.live[0].appGroup!
        #expect(item.stages.isEmpty)
        #expect(ClickResolver.resolve(item, snapshot: s, mode: .automatic) == .activateWindow(3))
        #expect(keys(r.strip.tailItems) == [ItemKey(chrome)])

        // On a full-screen Space the call stays live (rule 13).
        var there = s
        there.currentSpaceID = 9
        there.currentSpaceIsFullScreen = true
        #expect(p.run(there, statuses: [discord: call()]).strip.live.map(\.id) == ["app:\(discord)@2"])
    }
}

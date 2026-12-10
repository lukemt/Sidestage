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
    // Not the default: calls at the top, as these tests were written for.
    var settings = SidestageSettings(callsAtTop: true)
    var recency: PlacedRecency { engine.recency }

    /// Like the app: the order the engine reports is stored (rule 11).
    mutating func run(
        _ s: SystemSnapshot, statuses: [AppID: AppStatus] = [:]
    ) -> (items: [AppGroupItem], strip: Strip) {
        let o = engine.update(snapshot: s, settings: settings, statuses: statuses)
        if let order = o.order { settings.order = order }
        return (o.items, o.strip)
    }
}

private func keys(_ section: [StripItem]) -> [ItemKey] { section.compactMap { $0.appGroup?.key } }
private func ids(_ section: [StripItem]) -> [String] { section.map(\.id) }

@Suite struct EndToEndTests {
    @Test func twoChromeStagesMergeIntoOneMultiWindowItem() {
        var p = Pipeline()
        let s = SystemSnapshot(
            currentSpaceID: space,
            windows: [win(1, chrome, order: 0), win(2, chrome, order: 1), win(3, notes, order: 2)],
            axStages: [[2]], activeStage: [1], appFrontOrder: [chrome, notes])
        let r = p.run(s)
        let item = r.strip.items.compactMap(\.appGroup).first { $0.key == ItemKey(chrome) }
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


    @Test func newKeysGetTheirPlaceOnceAndKnownOnesNeverMove() {
        var engine = StripEngine()
        var settings = SidestageSettings(order: [ItemKey(notes)])
        let w = [win(1, chrome, order: 0), win(2, notes, order: 1), win(3, xcode, order: 2)]
        let s = SystemSnapshot(
            currentSpaceID: space, windows: w, axStages: [[2], [3]], activeStage: [1],
            appFrontOrder: [xcode, chrome, notes])
        // New keys go to the end, the frontmost app first; the strip uses the order at once.
        let first = engine.update(snapshot: s, settings: settings)
        #expect(first.order == [ItemKey(notes), ItemKey(xcode), ItemKey(chrome)])
        #expect(ids(first.strip.items) == ["app:" + notes, "app:" + xcode, "app:" + chrome])
        // Stored: nothing more to report, also when only a status changed.
        settings.order = first.order ?? []
        #expect(engine.update(snapshot: s, settings: settings).order == nil)
        let call = AppStatus(state: "call", prominence: .keep, startedAt: Date())
        #expect(engine.update(snapshot: s, settings: settings, statuses: [notes: call]).order == nil)
        // A key that goes away keeps its place for when it comes back.
        let fewer = SystemSnapshot(currentSpaceID: space, windows: [w[0]], activeStage: [1])
        #expect(engine.update(snapshot: fewer, settings: settings).order == nil)
        // Rule 11a: an order being dragged is used and not reported.
        let dragged = engine.update(
            snapshot: s, settings: settings, order: [ItemKey(chrome), ItemKey(notes), ItemKey(xcode)],
            dragged: "app:" + chrome)
        #expect(dragged.order == nil)
        #expect(ids(dragged.strip.items) == ["app:" + chrome, "app:" + notes, "app:" + xcode])
    }

    @Test func aStageOfTwoAppsStandsNextToOneOfThem() {
        var p = Pipeline()
        p.settings.order = [ItemKey(chrome), ItemKey(notes), ItemKey(outlook)]
        let w = [win(1, chrome, order: 0), win(2, notes, order: 1), win(3, outlook, order: 2), win(4, chrome, order: 3)]
        let r = p.run(SystemSnapshot(currentSpaceID: space, windows: w, axStages: [[2], [3, 4]], activeStage: [1]))
        let pair = ItemKey(appIDs: [chrome, outlook])
        #expect(keys(r.strip.items) == [ItemKey(chrome), pair, ItemKey(notes)])
        #expect(p.settings.order == [ItemKey(chrome), pair, ItemKey(notes), ItemKey(outlook)])
    }

    @Test func budgetAndPinsThroughTheEngine() {
        var p = Pipeline()
        p.settings.largeCount = 1
        p.settings.smallCount = 1
        p.settings.pins = [ItemKey(notes): .small]
        let apps = [chrome, notes, outlook, xcode, "com.apple.Mail"]
        let w = apps.enumerated().map { win(WindowID($0.offset + 1), $0.element, order: $0.offset) }
        let s = SystemSnapshot(currentSpaceID: space, windows: w,
                               axStages: [[2], [3], [4], [5]], activeStage: [1], appFrontOrder: apps)
        let r = p.run(s)
        // Chrome is active, Notes pinned; the three others have no place left.
        #expect(ids(r.strip.items) == ["app:" + chrome, "app:" + notes])
        #expect(r.strip.smallItems == ["app:" + notes])
        #expect(r.strip.hidden == ["app:" + outlook, "app:" + xcode, "app:com.apple.Mail"])
    }

    @Test func activatedItemIsLargeInTheSamePassAndNothingMoves() {
        var p = Pipeline()
        p.settings.largeCount = 1
        p.settings.smallCount = 1
        let w = [win(1, chrome, order: 0), win(2, notes, order: 1)]
        let both = ["app:" + chrome, "app:" + notes]
        let r0 = p.run(SystemSnapshot(currentSpaceID: space, windows: w, axStages: [[2]], activeStage: [1],
                                      appFrontOrder: [chrome, notes]))
        #expect(ids(r0.strip.items) == both && r0.strip.smallItems == ["app:" + notes])
        let r = p.run(SystemSnapshot(currentSpaceID: space, windows: w, axStages: [[1]], activeStage: [2],
                                     appFrontOrder: [chrome, notes]))
        #expect(ids(r.strip.items) == both && r.strip.smallItems == ["app:" + chrome])
        let r2 = p.run(SystemSnapshot(currentSpaceID: space, windows: w, axStages: [[2]], activeStage: [1],
                                      appFrontOrder: [notes, chrome]))
        #expect(ids(r2.strip.items) == both && r2.strip.smallItems == ["app:" + notes])
    }

    @Test func switchingBetweenStagesOfSameItemIssuesNoStamp() {
        var p = Pipeline()
        let w = [win(1, chrome, order: 0), win(2, chrome, order: 1), win(3, notes, order: 2)]
        _ = p.run(SystemSnapshot(currentSpaceID: space, windows: w, axStages: [[2], [3]], activeStage: [1]))
        let counter = p.recency.counter
        _ = p.run(SystemSnapshot(currentSpaceID: space, windows: w, axStages: [[1], [3]], activeStage: [2]))
        #expect(p.recency.counter == counter)
    }

    @Test func stampsOfDeadAppsArePrunedAndRelaunchIsUnstamped() {
        var p = Pipeline()
        p.settings.largeCount = 1
        p.settings.smallCount = 1
        let w = [win(1, chrome, order: 0), win(2, notes, order: 1), win(3, xcode, order: 2)]
        _ = p.run(SystemSnapshot(currentSpaceID: space, windows: w, axStages: [[1], [3]], activeStage: [2]))
        #expect(p.recency.stamps[PlacedKey(key: ItemKey(notes), space: space)] != nil)
        // Notes quits, Chrome active, then Xcode.
        _ = p.run(SystemSnapshot(currentSpaceID: space, windows: [w[0], w[2]], axStages: [[3]], activeStage: [1]))
        #expect(!p.recency.stamps.keys.contains { $0.key == ItemKey(notes) })
        // Notes relaunches in the background, frontmost in appFrontOrder: never used, so it
        // ranks after Chrome, which was.
        let r = p.run(SystemSnapshot(currentSpaceID: space, windows: w, axStages: [[1], [2]], activeStage: [3],
                                     appFrontOrder: [notes, chrome, xcode]))
        #expect(r.strip.smallItems == ["app:" + chrome])
        #expect(r.strip.hidden == ["app:" + notes])
    }

    // Rule 18.
    @Test func fullScreenWindowsAreItemsBetweenTheDesktopGroups() {
        var p = Pipeline()
        p.settings.groupByDesktop = true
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
        #expect(ids(r.strip.items) == [
            "app:\(chrome)@1", "fullscreen:3", "fullscreen:4", "app:\(notes)@2", "fullscreen:5",
        ])
        // Every Space is a group, a full-screen one too.
        #expect(r.strip.groupStarts == [1, 2, 3, 4])
        // Sized like apps of their own (rule 18): there is room, so they are large.
        #expect(r.strip.smallItems.isEmpty)

        // Chrome's full-screen window is no window of the Chrome item: no pile, a plain click.
        let item = r.strip.items[0].appGroup!
        #expect(!item.hasMultiWindowLook)
        let seen = p.engine.update(snapshot: s, settings: p.settings).itemSnapshot
        #expect(seen.windows.map(\.id) == [1, 2])
        #expect(ClickResolver.resolve(item, snapshot: seen, mode: .automatic) == .none)

        // One list: each full-screen window directly after its app, or where the app would be
        // (Xcode's, Chrome, Chrome's, Notes, Outlook's).
        p.settings.groupByDesktop = false
        p.settings.order = [ItemKey(xcode), ItemKey(chrome), ItemKey(notes), ItemKey(outlook)]
        let flat = p.run(s).strip
        #expect(ids(flat.items) == ["fullscreen:3", "app:" + chrome, "fullscreen:5", "app:" + notes, "fullscreen:4"])
        #expect(flat.groupStarts.isEmpty)
        // With two large places the never used full-screen windows are small and share a line
        // like any small item, so Xcode's and Chrome's stand together above Chrome (rule 9a).
        p.settings.largeCount = 2
        #expect(ids(p.run(s).strip.items) == ["fullscreen:3", "fullscreen:5", "app:" + chrome, "app:" + notes, "fullscreen:4"])
        // The order as it is, while an item is dragged (rule 11a).
        let lifted = p.engine.update(snapshot: s, settings: p.settings, order: p.settings.order, dragged: "app:" + notes)
        #expect(ids(lifted.strip.items) == ["fullscreen:3", "app:" + chrome, "fullscreen:5", "app:" + notes, "fullscreen:4"])
    }

    @Test func aWindowThatFollowsTheUserCountsOnItsAppsDesktop() {
        var p = Pipeline()
        p.settings.groupByDesktop = true
        // Notes' main window is on desktop 2; its call window came along to desktop 1.
        var call = win(3, notes, order: 0)
        call.followsActiveSpace = true
        var s = SystemSnapshot(
            currentSpaceID: space,
            windows: [win(1, chrome, order: 1), call, win(2, notes, order: 0, space: 2)],
            activeStage: [3], spaceOrder: [1, 2])
        var r = p.run(s)
        #expect(ids(r.strip.items) == ["app:\(chrome)@1", "app:\(notes)@2"])
        #expect(r.strip.items[1].appGroup?.elsewhereWindowIDs == [2, 3])

        // On Notes' own desktop nothing is changed.
        s.windows[1].spaceID = 2
        s.windows[1].order = 1
        s.currentSpaceID = 2
        r = p.run(s)
        #expect(ids(r.strip.items) == ["app:\(chrome)@1", "app:\(notes)@2"])

        // Without another window it counts where it is; so it does in the one list.
        s = SystemSnapshot(currentSpaceID: space, windows: [call], activeStage: [3], spaceOrder: [1, 2])
        #expect(ids(p.run(s).strip.items) == ["app:\(notes)@1"])
        p.settings.groupByDesktop = false
        s.windows.append(win(2, notes, order: 0, space: 2))
        let flat = p.engine.update(snapshot: s, settings: p.settings)
        #expect(ids(flat.strip.items) == ["app:" + notes])
        #expect(flat.itemSnapshot.window(3)?.spaceID == 1)
    }

    @Test func withoutStageManagerTwoWindowsOfAnAppAreAPile() {
        var p = Pipeline()
        var s = SystemSnapshot(
            currentSpaceID: space,
            windows: [win(1, notes, order: 0), win(2, notes, order: 1), win(3, chrome, order: 2)],
            activeStage: [1], stageManagerEnabled: false)
        for grouped in [false, true] {
            p.settings.groupByDesktop = grouped
            let o = p.engine.update(snapshot: s, settings: p.settings)
            let item = o.strip.items.compactMap(\.appGroup).first { $0.key == ItemKey(notes) }!
            #expect(item.hasMultiWindowLook)
            #expect(item.multiWindowCount == 2)
            #expect(ClickResolver.resolve(item, snapshot: o.itemSnapshot, mode: .automatic) == .nativeExpose(notes))
            #expect(o.strip.items.compactMap(\.appGroup).first { $0.key == ItemKey(chrome) }?.hasMultiWindowLook == false)
        }
        // With Stage Manager the stage shows both windows together: no pile (rule 6).
        s.stageManagerEnabled = true
        s.activeStage = [1, 2]
        let item = p.run(s).strip.items.compactMap(\.appGroup).first { $0.key == ItemKey(notes) }
        #expect(item?.hasMultiWindowLook == false)
    }

    @Test func fullScreenSpaceShowsTheSameStrip() {
        var p = Pipeline()
        p.settings.order = [ItemKey(chrome), ItemKey(xcode)]
        let s = SystemSnapshot(
            currentSpaceID: space,
            windows: [win(1, chrome, order: 0), win(3, xcode, order: 0, space: 5, kind: .fullscreen)],
            activeStage: [1], spaceOrder: [1, 5])
        let r = p.run(s)
        // An app that is full screen only has no item besides.
        #expect(ids(r.strip.items) == ["app:" + chrome, "fullscreen:3"])

        // On the full-screen Space itself (rule 13): the same places, its own item large.
        var there = s
        there.currentSpaceID = 5
        there.currentSpaceIsFullScreen = true
        let fs = p.run(there).strip
        #expect(ids(fs.items) == ["app:" + chrome, "fullscreen:3"])
        #expect(fs.smallItems.isEmpty)
        #expect(fs.items[0].appGroup?.elsewhereWindowIDs == [1])
        // Being there is using it: it stays large after leaving, until it falls out (rule 18).
        #expect(p.recency.stamps[PlacedKey(key: ItemKey(xcode), space: 5)] != nil)
        p.settings.largeCount = 1
        #expect(p.run(s).strip.smallItems == ["fullscreen:3"])
    }

    @Test func fullScreenSettingOffKeepsTheOldRules() {
        var p = Pipeline()
        p.settings.showFullScreenWindows = false
        p.settings.groupByDesktop = true
        let s = SystemSnapshot(
            currentSpaceID: space,
            windows: [
                win(1, chrome, order: 0), win(5, chrome, order: 0, space: 7, kind: .fullscreen),
                win(3, xcode, order: 0, space: 5, kind: .fullscreen),
            ],
            activeStage: [1], spaceOrder: [1, 5, 7])
        let r = p.run(s)
        // A full-screen window is a window of its Space like any other: Chrome here, Xcode on
        // Space 5 and Chrome again on Space 7, each in its desktop's group (rule 9).
        #expect(ids(r.strip.items) == ["app:\(chrome)@1", "app:\(xcode)@5", "app:\(chrome)@7"])
        #expect(r.strip.groupStarts == [1, 2])
        let here = r.strip.items[0].appGroup!
        #expect(!here.hasMultiWindowLook)
        let there = r.strip.items[2].appGroup!
        #expect(ClickResolver.resolve(there, snapshot: s, mode: .automatic) == .activateWindow(5))

        // One list: one Chrome item for both windows.
        p.settings.groupByDesktop = false
        let flat = p.run(s).strip
        #expect(Set(ids(flat.items)) == ["app:" + chrome, "app:" + xcode])
        #expect(flat.items.compactMap(\.appGroup).first { $0.key == ItemKey(chrome) }?.hasMultiWindowLook == true)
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
        #expect(!keys(during.strip.items).contains(ItemKey(appIDs: [outlook, xcode])))
        #expect(during.items == before.items)
        #expect(p.recency == recency)

        book.clear(app: outlook, source: .mic)
        let after = p.run(s, statuses: book.resolved())
        #expect(after.strip == before.strip)
        #expect(after.items == before.items)
        #expect(p.recency == recency)
        #expect(p.engine.tracker.rememberedStages(for: s)?.active == stages?.active)
        #expect(p.engine.tracker.rememberedStages(for: s)?.parked == stages?.parked)
        #expect(keys(after.strip.items) == [ItemKey(notes), ItemKey(chrome), ItemKey(appIDs: [outlook, xcode])])
    }

    @Test func callsAtTopOffKeepsACallInPlaceAndInTheList() {
        var p = Pipeline()
        p.settings.largeCount = 1
        p.settings.smallCount = 0
        p.settings.callsAtTop = false
        let w = [win(1, chrome, order: 0), win(2, notes, order: 1), win(3, outlook, order: 2)]
        let s = SystemSnapshot(currentSpaceID: space, windows: w, axStages: [[2], [3]], activeStage: [1])
        let before = p.run(s)
        #expect(keys(before.strip.items) == [ItemKey(chrome)])

        // Whoever asks for the top with a call (the detector, a helper) is kept in place
        // instead, large (rule 21).
        let during = p.run(s, statuses: [outlook: call()])
        #expect(during.strip.live.isEmpty)
        #expect(keys(during.strip.items).contains(ItemKey(outlook)))
        #expect(during.strip.smallItems.isEmpty)
        // Another state asking for the top still gets the live section.
        var other = call()
        other.state = "recording"
        #expect(keys(p.run(s, statuses: [outlook: other]).strip.live) == [ItemKey(outlook)])

        p.settings.callsAtTop = true
        #expect(keys(p.run(s, statuses: [outlook: call()]).strip.live) == [ItemKey(outlook)])
    }

    @Test func callOnAnotherDesktopIsLive() {
        var p = Pipeline()
        p.settings.groupByDesktop = true
        p.settings.largeCount = 1
        p.settings.smallCount = 0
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
        #expect(keys(r.strip.items) == [ItemKey(chrome)])

        // On a full-screen Space the call stays live (rule 13).
        var there = s
        there.currentSpaceID = 9
        there.currentSpaceIsFullScreen = true
        #expect(p.run(there, statuses: [discord: call()]).strip.live.map(\.id) == ["app:\(discord)@2"])
        // One list: the item of all desktops is the live one.
        p.settings.groupByDesktop = false
        #expect(p.run(s, statuses: [discord: call()]).strip.live.map(\.id) == ["app:" + discord])
    }
}

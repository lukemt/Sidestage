import AppKit
import Foundation
import SidestageCore
import SidestageSystem
import Testing

@testable import Sidestage

@MainActor private final class FakeInventory: WindowInventoryProvider {
    var space: SpaceInfo? = SpaceInfo(id: 1, kind: .user)
    var windows: [WindowInfo] = []
    func currentSpace() -> SpaceInfo? { space }
    func allWindows() -> [WindowInfo] { windows }
    var order: [SpaceID] = []
    func spaceOrder() -> [SpaceID] { order }
    var loose: [WindowInfo] = []
    func looseWindows() -> [WindowInfo] { loose }
}

@MainActor private final class FakeStageReader: StageReader {
    var parked: [[WindowID]] = []
    var active: [WindowID] = []
    var calls = 0
    func parkedStages() -> [[WindowID]] { calls += 1; return parked }
    func activeStage(currentSpaceWindows: [WindowInfo], parked: [[WindowID]]) -> [WindowID] { active }
}

@MainActor private final class FakeFront: FrontOrderSource {
    var order: [AppID] = []
    func frontToBackAppIDs() -> [AppID] { order }
}

@MainActor private final class FakeActivator: WindowActivator {
    var activated: [(WindowID, AppID)] = []
    func activate(windowID: WindowID, appID: AppID) async -> Bool {
        activated.append((windowID, appID))
        return true
    }
}

@MainActor private final class FakeExpose: ExposeTrigger {
    var result = true
    var apps: [AppID] = []
    func showExpose(for appID: AppID) -> Bool { apps.append(appID); return result }
}

@MainActor private final class FakeEvents: WorkspaceEventSource {
    var handler: (@MainActor (WorkspaceEvent) -> Void)?
    func start(_ handler: @escaping @MainActor (WorkspaceEvent) -> Void) { self.handler = handler }
    func stop() { handler = nil }
}

@MainActor private final class FakeIcons: IconProviding {
    let image = NSImage(size: NSSize(width: 8, height: 8))
    func icon(for appID: AppID, size: CGFloat) -> NSImage { image }
}

@MainActor private struct Rig {
    let inventory = FakeInventory()
    let reader = FakeStageReader()
    let front = FakeFront()
    let activator = FakeActivator()
    let expose = FakeExpose()
    let events = FakeEvents()
    let settings: SettingsStore
    let model: StripModel
    let changes = Counter()

    final class Counter { var n = 0 }

    init(mode: MultiWindowClick = .automatic) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        settings = SettingsStore(fileURL: dir.appendingPathComponent("settings.json"))
        settings.settings.multiWindowClick = mode
        let services = StripServices(
            inventory: inventory, stageReader: reader, frontOrder: front,
            activator: activator, expose: expose, events: events)
        model = StripModel(
            services: services, settings: settings, icons: FakeIcons(),
            log: Log(fileURL: dir.appendingPathComponent("log.txt")))
        // Never consult the real screen: Mission Control may be open while tests run.
        model.overviewIsShowing = { false }
        let counter = changes
        model.onContentChange = { counter.n += 1 }
    }

    func win(_ id: WindowID, _ app: AppID, order: Int, space: SpaceID = 1) -> WindowInfo {
        WindowInfo(id: id, appID: app, appName: app, spaceID: space, order: order)
    }

    /// Active stage [1] (A); parked stages [2] (B) and optionally more.
    func twoStages() {
        inventory.windows = [win(1, "A", order: 0), win(2, "B", order: 1)]
        reader.active = [1]
        reader.parked = [[2]]
        front.order = ["A", "B"]
    }
}

@MainActor
@Suite("StripModel")
struct StripModelTests {
    @Test func refreshPublishesTwoItems() {
        let rig = Rig()
        rig.twoStages()
        rig.model.refresh()
        let all = rig.model.state.pinned + rig.model.state.recent
        #expect(all.count == 2)
        #expect(all.filter(\.isActive).map(\.key) == [ItemKey("A")])
        #expect(rig.changes.n >= 1)
    }

    @Test func unchangedSnapshotDoesNotNotify() {
        let rig = Rig()
        rig.twoStages()
        rig.model.refresh()
        let n = rig.changes.n
        rig.model.refresh()
        #expect(rig.changes.n == n)
    }

    @Test func clickInactiveSingleWindowActivates() async {
        let rig = Rig()
        rig.twoStages()
        rig.model.refresh()
        rig.model.click(itemID: "app:B", anchor: .zero)
        await rig.model.lastActionTask?.value
        #expect(rig.activator.activated.count == 1)
        #expect(rig.activator.activated.first?.0 == 2)
        #expect(rig.activator.activated.first?.1 == "B")
        rig.model.stop()
    }

    @Test func multiWindowAutomaticUsesExposeThenFallsBack() {
        let rig = Rig()
        rig.inventory.windows = [
            rig.win(1, "C", order: 0), rig.win(2, "A", order: 1), rig.win(3, "A", order: 2),
        ]
        rig.reader.active = [1]
        rig.reader.parked = [[2], [3]]
        rig.front.order = ["C", "A"]
        var presented: [(AppID, [WindowInfo])] = []
        rig.model.chooserPresenter = { app, windows, _ in presented.append((app, windows)) }
        rig.model.refresh()
        rig.model.click(itemID: "app:A", anchor: .zero)
        #expect(rig.expose.apps == ["A"])
        #expect(presented.isEmpty)
        rig.expose.result = false
        rig.model.click(itemID: "app:A", anchor: .zero)
        #expect(presented.count == 1)
        #expect(Set(presented[0].1.map(\.id)) == [2, 3])
        rig.model.stop()
    }

    @Test func windowListModePresentsChooser() {
        let rig = Rig(mode: .windowList)
        rig.inventory.windows = [
            rig.win(1, "C", order: 0), rig.win(2, "A", order: 1), rig.win(3, "A", order: 2),
        ]
        rig.reader.active = [1]
        rig.reader.parked = [[2], [3]]
        rig.front.order = ["C", "A"]
        var presented: [[WindowInfo]] = []
        rig.model.chooserPresenter = { _, windows, _ in presented.append(windows) }
        rig.model.refresh()
        rig.model.click(itemID: "app:A", anchor: .zero)
        let expected = ClickResolver.chooserWindows(for: "A", snapshot: rig.model.snapshot!)
        #expect(presented == [expected])
        #expect(rig.expose.apps.isEmpty)
        rig.model.stop()
    }

    @Test func pinAndReorder() {
        let rig = Rig()
        rig.twoStages()
        rig.model.refresh()
        rig.model.togglePin(itemID: "app:A")
        #expect(rig.settings.pinnedKeys == [ItemKey("A")])
        rig.model.refresh(force: true)
        #expect(rig.model.state.pinned.map(\.key) == [ItemKey("A")])
        rig.model.togglePin(itemID: "app:B")
        rig.model.refresh(force: true)
        #expect(rig.settings.pinnedKeys == [ItemKey("A"), ItemKey("B")])
        rig.model.moveUp(itemID: "app:B")
        #expect(rig.settings.pinnedKeys == [ItemKey("B"), ItemKey("A")])
        rig.model.refresh(force: true)
        rig.model.moveDown(itemID: "app:B")
        #expect(rig.settings.pinnedKeys == [ItemKey("A"), ItemKey("B")])
        rig.model.stop()
    }

    @Test func eventTriggersRefresh() async throws {
        let rig = Rig()
        rig.model.start()
        #expect(rig.model.state.isEmpty)
        rig.twoStages()
        rig.events.handler?(.windowsChanged)
        // Published only once two samples 150 ms apart agree (see StripModel "Settling").
        try await Task.sleep(for: .milliseconds(700))
        #expect((rig.model.state.pinned + rig.model.state.recent).count == 2)
        rig.model.stop()
    }

    @Test func activationIsPredictedFromKnownStages() {
        func win(_ id: WindowID, _ app: String, order: Int) -> WindowInfo {
            WindowInfo(id: id, appID: app, appName: app, spaceID: 1, order: order)
        }
        let windows = [win(1, "A", order: 0), win(2, "B", order: 1), win(3, "B", order: 2), win(4, "C", order: 3)]
        let snap = SystemSnapshot(currentSpaceID: 1, windows: windows, axStages: [[2], [3, 4]], activeStage: [1])
        let stages = [StageGroup(windowIDs: [1], isActive: true), StageGroup(windowIDs: [2]), StageGroup(windowIDs: [3, 4])]
        // The app's front-most window decides which of its stages becomes active.
        let viaApp = StripModel.predicted(from: snap, stages: stages, appID: "B", windowID: nil)
        #expect(viaApp?.activeStage == [2])
        #expect(viaApp?.axStages == [[1], [3, 4]])
        // An explicit window (a click on the strip) wins over the front-most one.
        let viaWindow = StripModel.predicted(from: snap, stages: stages, appID: "B", windowID: 3)
        #expect(viaWindow?.activeStage == [3, 4])
        // Already active, or unknown on this Space: no prediction.
        #expect(StripModel.predicted(from: snap, stages: stages, appID: "A", windowID: nil) == nil)
        #expect(StripModel.predicted(from: snap, stages: stages, appID: "Z", windowID: nil) == nil)
    }

    @Test func singleAppPilesSplitButMixedStagesStay() {
        let appOf: [WindowID: AppID] = [1: "A", 2: "A", 3: "A", 4: "B", 5: "C", 6: "D"]
        let split = SnapshotBuilder.splittingAppPiles([[1, 2, 3], [4, 5], [6]], appOf: appOf)
        #expect(split == [[1], [2], [3], [4, 5], [6]])
    }

    @Test func nothingIsReadWhileAnOverviewIsShowing() {
        let rig = Rig()
        rig.model.overviewIsShowing = { true }
        rig.twoStages()
        rig.model.refresh()
        #expect(rig.model.state.isEmpty)
        rig.model.overviewIsShowing = { false }
        rig.model.refresh()
        #expect((rig.model.state.pinned + rig.model.state.recent).count == 2)
        rig.model.stop()
    }

    @Test func midSwapUsesTrackedStagesForOverflowWindows() {
        func win(_ id: WindowID, _ app: String) -> WindowInfo {
            WindowInfo(id: id, appID: app, appName: app, spaceID: 1, order: Int(id))
        }
        let windows = [win(1, "A"), win(2, "B"), win(3, "C")]
        // Window 3 is in an overflow stage: tracked, but absent from the AX list.
        let settled = SystemSnapshot(currentSpaceID: 1, windows: windows, axStages: [[2]], activeStage: [1])
        let known = [StageGroup(windowIDs: [1], isActive: true), StageGroup(windowIDs: [2]), StageGroup(windowIDs: [3])]
        let mixed = SystemSnapshot(currentSpaceID: 1, windows: windows, axStages: [[2]], activeStage: [1, 3])
        #expect(!StripModel.looksMidSwap(mixed, previous: settled))
        #expect(StripModel.looksMidSwap(mixed, previous: settled, knownStages: known))
    }

    @Test func midSwapStatesAreRecognised() {
        func win(_ id: WindowID, _ app: String) -> WindowInfo {
            WindowInfo(id: id, appID: app, appName: app, spaceID: 1, order: Int(id))
        }
        let windows = [win(1, "A"), win(2, "B"), win(3, "C")]
        let settled = SystemSnapshot(currentSpaceID: 1, windows: windows, axStages: [[2], [3]], activeStage: [1])
        // Stage Manager reports no parked stages during the animation: everything looks active.
        let noStages = SystemSnapshot(currentSpaceID: 1, windows: windows, axStages: [], activeStage: [1, 2, 3])
        #expect(StripModel.looksMidSwap(noStages, previous: settled))
        // Stale parked stages while the incoming and outgoing windows are both on screen.
        let mixed = SystemSnapshot(currentSpaceID: 1, windows: windows, axStages: [[3]], activeStage: [1, 2])
        #expect(StripModel.looksMidSwap(mixed, previous: settled))
        // A completed swap is not mistaken for one in progress.
        let swapped = SystemSnapshot(currentSpaceID: 1, windows: windows, axStages: [[1], [3]], activeStage: [2])
        #expect(!StripModel.looksMidSwap(swapped, previous: settled))
        #expect(!StripModel.looksMidSwap(settled, previous: nil))
    }

    @Test func spaceSwitchShowsRememberedStagesNotTheAnimationBlob() async throws {
        let rig = Rig()
        rig.settings.settings.showOtherSpaces = false
        // Space 2 holds a mixed stage [3,4] and a single stage [5]; Space 1 holds [1].
        let windows = [
            rig.win(1, "A", order: 0, space: 1),
            rig.win(3, "C", order: 0, space: 2), rig.win(4, "D", order: 1, space: 2),
            rig.win(5, "E", order: 2, space: 2),
        ]
        rig.inventory.windows = windows
        rig.inventory.space = SpaceInfo(id: 2, kind: .user)
        rig.reader.active = [3, 4]
        rig.reader.parked = [[5]]
        rig.model.start()
        rig.inventory.space = SpaceInfo(id: 1, kind: .user)
        rig.reader.active = [1]
        rig.reader.parked = []
        rig.model.refresh()
        #expect(rig.model.state.recent.map(\.key.rawValue) == ["A"])

        // Back to Space 2 while Stage Manager animates: no parked stages, everything on screen.
        rig.inventory.space = SpaceInfo(id: 2, kind: .user)
        rig.reader.active = [3, 4, 5]
        rig.reader.parked = []
        rig.events.handler?(.activeSpaceChanged)
        let remembered = ["C+D", "E"]
        #expect(rig.model.state.recent.map(\.key.rawValue).sorted() == remembered)
        #expect(rig.model.state.recent.first { $0.isActive }?.key.rawValue == "C+D")
        try await Task.sleep(for: .milliseconds(500))
        #expect(rig.model.state.recent.map(\.key.rawValue).sorted() == remembered)

        // The animation ends with stage [5] active: the real reading replaces the remembered one.
        rig.reader.active = [5]
        rig.reader.parked = [[3, 4]]
        rig.events.handler?(.windowsChanged)
        try await Task.sleep(for: .milliseconds(500))
        #expect(rig.model.state.recent.first { $0.isActive }?.key.rawValue == "E")
        rig.model.stop()
    }

    @Test func fullScreenYieldsEmptyState() {
        let rig = Rig()
        rig.twoStages()
        rig.inventory.space = SpaceInfo(id: 9, kind: .fullscreen)
        rig.model.refresh()
        #expect(rig.model.state.isEmpty)
    }

    @Test func builderSkipsStageReaderOnFullScreen() {
        let rig = Rig()
        rig.twoStages()
        rig.inventory.space = SpaceInfo(id: 9, kind: .fullscreen)
        let snap = SnapshotBuilder(inventory: rig.inventory, stageReader: rig.reader, frontOrder: rig.front).build()
        #expect(rig.reader.calls == 0)
        #expect(snap.currentSpaceIsFullScreen)
        #expect(snap.axStages.isEmpty)
    }

    @Test func pinnedItemsAreGroupedBySpaceAndMoveWithinTheirGroup() {
        let rig = Rig()
        rig.inventory.windows = [
            rig.win(1, "A", order: 0, space: 1), rig.win(2, "B", order: 1, space: 1),
            rig.win(3, "C", order: 0, space: 2), rig.win(4, "D", order: 1, space: 2),
        ]
        rig.inventory.space = SpaceInfo(id: 1, kind: .user)
        rig.reader.active = [1]
        rig.reader.parked = [[2]]
        rig.model.refresh()
        for id in ["app:C", "app:A", "app:D", "app:B"] {
            rig.model.togglePin(itemID: id)
            rig.model.refresh(force: true)
        }
        #expect(rig.settings.pinnedKeys.map(\.rawValue) == ["C", "A", "D", "B"])
        let pinned = rig.model.state.pinned
        #expect(pinned.map(\.key.rawValue) == ["A", "B", "C", "D"])
        #expect(pinned.map(\.startsGroup) == [false, false, true, false])
        #expect(pinned.map(\.canMoveUp) == [false, true, false, true])
        #expect(pinned.map(\.canMoveDown) == [true, false, true, false])

        // Across a group border nothing moves.
        rig.model.moveUp(itemID: "app:C")
        rig.model.moveDown(itemID: "app:B")
        #expect(rig.settings.pinnedKeys.map(\.rawValue) == ["C", "A", "D", "B"])

        rig.model.moveUp(itemID: "app:D")
        rig.model.refresh(force: true)
        #expect(rig.model.state.pinned.map(\.key.rawValue) == ["A", "B", "D", "C"])
        rig.model.moveDown(itemID: "app:A")
        rig.model.refresh(force: true)
        #expect(rig.model.state.pinned.map(\.key.rawValue) == ["B", "A", "D", "C"])
        #expect(rig.model.state.pinned.map(\.startsGroup) == [false, false, true, false])
        rig.model.stop()
    }

    @Test func sectionGapSettingsReachTheViewState() {
        let rig = Rig()
        rig.model.start()
        rig.settings.settings.sectionSpacing = 20
        rig.settings.settings.showSectionDivider = true
        #expect(rig.model.state.sectionSpacing == 20)
        #expect(rig.model.state.showsSectionDivider)
        rig.settings.settings.sectionSpacing = 400
        #expect(rig.model.state.sectionSpacing == 32)
        rig.settings.settings.otherSpaceOpacity = 0.9
        rig.settings.settings.showSpaceNumbers = false
        #expect(rig.model.state.otherSpaceOpacity == 0.9)
        #expect(!rig.model.state.showsSpaceNumbers)
        rig.model.stop()
    }

    @Test func pileHasTwoLayersForExactlyTwoWindows() {
        let rig = Rig()
        // A: two stages, two windows. B: two stages, three windows.
        rig.inventory.windows = [
            rig.win(1, "A", order: 0), rig.win(2, "A", order: 1),
            rig.win(3, "B", order: 2), rig.win(4, "B", order: 3), rig.win(5, "B", order: 4),
        ]
        rig.reader.active = [1]
        rig.reader.parked = [[2], [3], [4, 5]]
        rig.front.order = ["A", "B"]
        rig.model.refresh()
        let all = rig.model.state.pinned + rig.model.state.recent
        let layers = Dictionary(uniqueKeysWithValues: all.map { ($0.key.rawValue, $0.pileLayers) })
        #expect(all.map(\.hasMultiWindowLook) == [true, true])
        #expect(layers == ["A": 2, "B": 3])
    }

    @Test func looseWindowsArePublishedAndClickActivatesTheFrontOne() async {
        let rig = Rig()
        rig.twoStages()
        rig.inventory.loose = [rig.win(50, "menu.app", order: 0), rig.win(51, "menu.app", order: 1)]
        rig.model.refresh()
        #expect(rig.model.state.loose.map(\.id) == ["loose:menu.app"])
        #expect(rig.model.state.loose.first?.windowCount == 2)
        #expect((rig.model.state.pinned + rig.model.state.recent).count == 2)

        rig.model.clickLoose(itemID: "loose:menu.app")
        await rig.model.lastActionTask?.value
        #expect(rig.activator.activated.map(\.0) == [50])

        // Sidestage's own window: the settings handler, not the activator.
        var opened = 0
        rig.model.openSettingsHandler = { opened += 1 }
        rig.model.ownAppID = "menu.app"
        rig.model.clickLoose(itemID: "loose:menu.app")
        #expect(opened == 1)
        #expect(rig.activator.activated.count == 1)

        rig.settings.settings.looseWindowsPosition = .top
        rig.settings.settings.showLooseWindows = false
        rig.model.refresh(force: true)
        #expect(rig.model.state.looseAtTop)
        #expect(rig.model.state.loose.isEmpty)
    }

    @Test func looseWindowOnAnotherDesktopIsReachedThroughANormalWindowThere() async {
        let rig = Rig()
        rig.twoStages()
        // Desktop 7 holds a window of B (front) and one of the caller app C; C's call panel is loose.
        rig.inventory.windows += [rig.win(70, "B2", order: 0, space: 7), rig.win(71, "C", order: 1, space: 7)]
        let panel = rig.win(72, "C", order: 0, space: 7)
        rig.inventory.loose = [panel]
        rig.model.refresh()
        let snapshot = rig.model.snapshot!
        #expect(StripModel.doorWindow(to: panel, in: snapshot)?.id == 71)
        var other = panel
        other.appID = "Z"
        #expect(StripModel.doorWindow(to: other, in: snapshot)?.id == 70)
        other.spaceID = 99
        #expect(StripModel.doorWindow(to: other, in: snapshot) == nil)

        rig.model.clickLoose(itemID: "loose:C")
        await rig.model.lastActionTask?.value
        #expect(rig.activator.activated.map(\.0) == [71, 72])
    }

    @Test func fullScreenWindowIsItsOwnItemAndAClickGoesThere() async {
        let rig = Rig()
        rig.twoStages()
        // A also has a full-screen window; Mission Control: desktop 1, A full screen, desktop 2.
        rig.inventory.windows += [
            WindowInfo(id: 9, appID: "A", appName: "A", spaceID: 5, spaceKind: .fullscreen, order: 0, title: "Film"),
            rig.win(3, "C", order: 0, space: 2),
        ]
        rig.inventory.order = [1, 5, 2]
        rig.model.refresh()
        for id in ["app:A", "app:C"] {
            rig.model.togglePin(itemID: id)
            rig.model.refresh(force: true)
        }
        let pinned = rig.model.state.pinned
        #expect(pinned.map(\.id) == ["app:A", "fullscreen:9", "app:C"])
        #expect(pinned.map(\.startsGroup) == [false, true, true])
        #expect(pinned.map(\.fullScreenTitle) == [nil, "Film", nil])
        #expect(pinned.map(\.hasMultiWindowLook) == [false, false, false])
        #expect(pinned.allSatisfy { !$0.canMoveUp && !$0.canMoveDown })

        // It cannot be pinned or moved, and does not disturb moving its neighbours.
        rig.model.togglePin(itemID: "fullscreen:9")
        rig.model.moveDown(itemID: "app:A")
        rig.model.moveUp(itemID: "app:C")
        #expect(rig.settings.pinnedKeys.map(\.rawValue) == ["A", "C"])

        rig.model.click(itemID: "fullscreen:9", anchor: .zero)
        await rig.model.lastActionTask?.value
        #expect(rig.activator.activated.map(\.0) == [9])

        rig.settings.settings.showFullScreenWindows = false
        rig.model.refresh(force: true)
        #expect(rig.model.state.pinned.map(\.id) == ["app:A", "app:C"])
        #expect(rig.model.state.pinned.first?.hasMultiWindowLook == true)
        rig.model.stop()
    }
}

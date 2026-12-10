import AppKit
import Foundation
import SidestageCore
import SidestageSystem
import SwiftUI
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
    var isStageManagerEnabled: Bool? = true
    func parkedStages() -> [[WindowID]] { calls += 1; return parked }
    func activeStage(
        currentSpaceWindows: [WindowInfo], parked: [[WindowID]], stageManagerEnabled: Bool
    ) -> [WindowID] { active }
}

@MainActor private final class FakeDock: DockPlacementSource {
    var placement = DockPlacement()
    func dockPlacement() -> DockPlacement { placement }
}

@MainActor private final class FakeFront: FrontOrderSource {
    var order: [AppID] = []
    func frontToBackAppIDs() -> [AppID] { order }
}

@MainActor private final class FakeActivator: WindowActivator {
    var activated: [(WindowID, AppID)] = []
    var onActivate: (WindowID) -> Void = { _ in }
    func activate(windowID: WindowID, appID: AppID) async -> Bool {
        activated.append((windowID, appID))
        onActivate(windowID)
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
    let dock = FakeDock()
    let settings: SettingsStore
    let model: StripModel
    let changes = Counter()

    final class Counter { var n = 0 }

    init(mode: MultiWindowClick = .automatic, statusCenter: StatusCenter? = nil) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        settings = SettingsStore(fileURL: dir.appendingPathComponent("settings.json"))
        settings.settings.multiWindowClick = mode
        // Not the defaults: one group per desktop, room for every item and calls at the top, as
        // these tests were written for.
        settings.settings.groupByDesktop = true
        settings.settings.largeCount = 20
        settings.settings.callsAtTop = true
        let services = StripServices(
            inventory: inventory, stageReader: reader, frontOrder: front,
            activator: activator, expose: expose, events: events, dock: dock)
        // Statuses never see the user's Looks folder.
        model = StripModel(
            services: services, settings: settings, icons: FakeIcons(),
            log: Log(fileURL: dir.appendingPathComponent("log.txt")),
            statusCenter: statusCenter,
            looks: StatusLookResolver(overridesRoot: dir.appendingPathComponent("Looks")))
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
        let all = rig.model.state.items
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
        rig.model.click(itemID: "app:B@1", anchor: .zero)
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
        rig.model.click(itemID: "app:A@1", anchor: .zero)
        #expect(rig.expose.apps == ["A"])
        #expect(presented.isEmpty)
        rig.expose.result = false
        rig.model.click(itemID: "app:A@1", anchor: .zero)
        #expect(presented.count == 1)
        #expect(Set(presented[0].1.map(\.id)) == [2, 3])
        rig.model.stop()
    }

    @Test func exposeFromAFullScreenSpaceGoesToTheAppsDesktopFirst() async {
        let rig = Rig()
        rig.inventory.windows = [
            WindowInfo(id: 9, appID: "C", appName: "C", spaceID: 5, spaceKind: .fullscreen, order: 0),
            rig.win(2, "A", order: 0), rig.win(3, "A", order: 1),
        ]
        rig.inventory.space = SpaceInfo(id: 5, kind: .fullscreen)
        rig.inventory.order = [1, 5]
        rig.model.refresh()
        let inventory = rig.inventory
        rig.activator.onActivate = { _ in inventory.space = SpaceInfo(id: 1, kind: .user) }
        rig.model.click(itemID: "app:A@1", anchor: .zero)
        #expect(rig.expose.apps.isEmpty)
        await rig.model.lastActionTask?.value
        #expect(rig.activator.activated.map(\.0) == [2])
        #expect(rig.expose.apps == ["A"])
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
        rig.model.click(itemID: "app:A@1", anchor: .zero)
        let expected = ClickResolver.chooserWindows(for: "A", snapshot: rig.model.snapshot!)
        #expect(presented == [expected])
        #expect(rig.expose.apps.isEmpty)
        rig.model.stop()
    }

    @Test func pinLevelsFromTheMenu() {
        let rig = Rig()
        rig.twoStages()
        rig.model.refresh()
        rig.model.setPin(itemID: "app:A@1", level: .small)
        #expect(rig.settings.settings.pins == [ItemKey("A"): .small])
        rig.model.refresh(force: true)
        // A pin changes nothing about the places.
        #expect(rig.model.state.items.map(\.key) == [ItemKey("A"), ItemKey("B")])
        #expect(rig.model.state.items.map(\.pin) == [.small, nil])
        rig.model.setPin(itemID: "app:A@1", level: .large)
        rig.model.setPin(itemID: "app:B@1", level: .small)
        rig.model.refresh(force: true)
        #expect(rig.model.state.items.map(\.pin) == [.large, .small])
        rig.model.setPin(itemID: "app:A@1", level: nil)
        #expect(rig.settings.settings.pins == [ItemKey("B"): .small])
        // An id that is no app item of the strip does nothing.
        rig.model.setPin(itemID: "app:Z@1", level: .large)
        #expect(rig.settings.settings.pins == [ItemKey("B"): .small])
        rig.model.stop()
    }

    @Test func newKeysAreSavedWithoutASettingsChange() {
        let rig = Rig()
        var settingsChanges = 0
        rig.settings.addObserver { _ in settingsChanges += 1 }
        rig.twoStages()
        rig.front.order = ["B", "A"]
        rig.model.refresh()
        // Rule 11: the frontmost app first; from then on the places are fixed.
        #expect(rig.settings.settings.order == [ItemKey("B"), ItemKey("A")])
        #expect(settingsChanges == 0)
        #expect(rig.model.state.items.map(\.id) == ["app:B@1", "app:A@1"])
        rig.front.order = ["A", "B"]
        rig.inventory.windows.append(rig.win(3, "C", order: 2))
        rig.reader.parked = [[2], [3]]
        rig.model.refresh()
        #expect(rig.settings.settings.order == [ItemKey("B"), ItemKey("A"), ItemKey("C")])
        #expect(rig.model.state.items.map(\.id) == ["app:B@1", "app:A@1", "app:C@1"])
        #expect(settingsChanges == 0)
        rig.model.stop()
    }

    @Test func sizesFollowRecencyAndPlacesStay() {
        let rig = Rig()
        rig.settings.settings.largeCount = 1
        rig.settings.settings.smallCount = 1
        rig.inventory.windows = [rig.win(1, "A", order: 0), rig.win(2, "B", order: 1), rig.win(3, "C", order: 2)]
        rig.reader.active = [1]
        rig.reader.parked = [[2], [3]]
        rig.front.order = ["A", "B", "C"]
        rig.model.refresh()
        // A is active: large. B is the next in front: small. C has no place.
        #expect(rig.model.state.items.map(\.id) == ["app:A@1", "app:B@1"])
        #expect(rig.model.state.items.map(\.isSmall) == [false, true])
        // C becomes active: it appears at its place, A is the next most recent.
        rig.reader.active = [3]
        rig.reader.parked = [[1], [2]]
        rig.model.refresh()
        #expect(rig.model.state.items.map(\.id) == ["app:A@1", "app:C@1"])
        #expect(rig.model.state.items.map(\.isSmall) == [true, false])
        rig.model.stop()
    }

    @Test func flatModeShowsOneItemPerApp() async {
        let rig = Rig()
        rig.settings.settings.groupByDesktop = false
        rig.twoStages()
        rig.inventory.windows += [
            rig.win(5, "A", order: 0, space: 2), rig.win(6, "C", order: 1, space: 2),
            rig.win(7, "D", order: 0, space: 2), rig.win(8, "D", order: 0, space: 3),
        ]
        rig.front.order = ["A", "B", "C", "D"]
        rig.model.refresh()
        let all = rig.model.state.items
        #expect(all.map(\.id) == ["app:A", "app:B", "app:C", "app:D"])
        // One list for all desktops: one section, and none is the current one.
        #expect(all.allSatisfy { $0.section == StripSection.list })
        #expect(rig.model.state.currentSection == nil)
        // A has a stage here and a window elsewhere: one item, a pile.
        #expect(all.map(\.hasMultiWindowLook) == [true, false, false, true])
        // Items without a stage here show where they are: one desktop, or several.
        #expect(all[0].elsewhereBadge == nil && all[1].elsewhereBadge == nil)
        #expect(all[2].elsewhereBadge != nil && all[3].elsewhereBadge == "↗")
        rig.model.click(itemID: "app:C", anchor: .zero)
        await rig.model.lastActionTask?.value
        #expect(rig.activator.activated.map(\.0) == [6])
        rig.model.stop()
    }

    @Test func eventTriggersRefresh() async throws {
        let rig = Rig()
        rig.model.start()
        #expect(rig.model.state.isEmpty)
        rig.twoStages()
        rig.events.handler?(.windowsChanged)
        // Published only once two samples 150 ms apart agree (see StripModel "Settling").
        // Waits for the result instead of a fixed time: under load the main actor runs late.
        for _ in 0..<60 where rig.model.state.items.count != 2 {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(rig.model.state.items.count == 2)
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
        #expect(rig.model.state.items.count == 2)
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
        /// The items with a stage on the current Space.
        let here = { rig.model.state.items.filter { $0.elsewhereBadge == nil }.map(\.key.rawValue).sorted() }
        #expect(here() == ["A"])

        // Back to Space 2 while Stage Manager animates: no parked stages, everything on screen.
        rig.inventory.space = SpaceInfo(id: 2, kind: .user)
        rig.reader.active = [3, 4, 5]
        rig.reader.parked = []
        rig.events.handler?(.activeSpaceChanged)
        let remembered = ["C+D", "E"]
        #expect(here() == remembered)
        #expect(rig.model.state.items.first { $0.isActive }?.key.rawValue == "C+D")
        try await Task.sleep(for: .milliseconds(500))
        #expect(here() == remembered)

        // The animation ends with stage [5] active: the real reading replaces the remembered one.
        rig.reader.active = [5]
        rig.reader.parked = [[3, 4]]
        rig.events.handler?(.windowsChanged)
        try await Task.sleep(for: .milliseconds(500))
        #expect(rig.model.state.items.first { $0.isActive }?.key.rawValue == "E")
        rig.model.stop()
    }

    @Test func withoutStageManagerEachAppIsAnItemAtOnce() async throws {
        let rig = Rig()
        // Stage Manager on: stage A+B active, A's second window and C parked.
        rig.inventory.windows = [
            rig.win(1, "A", order: 0), rig.win(2, "B", order: 1),
            rig.win(3, "C", order: 2), rig.win(4, "A", order: 3),
        ]
        rig.reader.active = [1, 2]
        rig.reader.parked = [[3], [4]]
        rig.model.start()
        /// The items with a stage on the current Space.
        let keys = { rig.model.state.items.filter { $0.elsewhereBadge == nil }.map(\.key.rawValue).sorted() }
        #expect(keys() == ["A", "A+B", "C"])

        // Off: no parked stages read, every app one item, the frontmost app's item active —
        // published without waiting for the settle timeout although A's windows were in two stages.
        rig.reader.isStageManagerEnabled = false
        rig.reader.active = [1, 4]
        let calls = rig.reader.calls
        let started = Date()
        rig.events.handler?(.windowsChanged)
        for _ in 0..<40 where keys() != ["A", "B", "C"] {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(keys() == ["A", "B", "C"])
        #expect(Date().timeIntervalSince(started) < 2)
        #expect(rig.model.state.items.first { $0.isActive }?.key.rawValue == "A")
        #expect(rig.reader.calls == calls)

        // A Space switch while off shows the fresh reading, not remembered stages.
        rig.inventory.windows += [rig.win(7, "D", order: 0, space: 2), rig.win(8, "E", order: 1, space: 2)]
        rig.inventory.space = SpaceInfo(id: 2, kind: .user)
        rig.reader.active = [7]
        rig.events.handler?(.activeSpaceChanged)
        #expect(keys() == ["D", "E"])
        rig.model.stop()
    }

    @Test func hidingIsPerDesktop() {
        let rig = Rig()
        rig.twoStages()
        rig.inventory.windows.append(rig.win(7, "C", order: 0, space: 2))
        rig.model.refresh()
        #expect(!rig.model.state.isCollapsed)
        rig.model.toggleHidden()
        #expect(rig.model.state.isCollapsed)

        // Another desktop: the strip is there.
        rig.inventory.space = SpaceInfo(id: 2, kind: .user)
        rig.reader.active = [7]
        rig.reader.parked = []
        rig.model.refresh()
        #expect(!rig.model.state.isCollapsed)

        // Back: still hidden there, until the tab is clicked.
        rig.twoStages()
        rig.inventory.windows.append(rig.win(7, "C", order: 0, space: 2))
        rig.inventory.space = SpaceInfo(id: 1, kind: .user)
        rig.model.refresh()
        #expect(rig.model.state.isCollapsed)
        #expect(rig.model.state.showsEdgeTab)
        rig.model.toggleHidden()
        #expect(!rig.model.state.isCollapsed)
    }

    @Test func fullScreenSpacesStartHidden() {
        let rig = Rig()
        rig.twoStages()
        rig.inventory.windows.append(
            WindowInfo(id: 9, appID: "F", appName: "F", spaceID: 9, spaceKind: .fullscreen, order: 0))
        rig.model.refresh()
        #expect(!rig.model.state.isCollapsed)

        // Hidden there, and without a tab over the full-screen window.
        rig.inventory.space = SpaceInfo(id: 9, kind: .fullscreen)
        rig.model.refresh()
        #expect(rig.model.state.isCollapsed)
        #expect(!rig.model.state.showsEdgeTab)

        // The handle shows it on that Space, and that is remembered.
        rig.model.toggleHidden()
        #expect(!rig.model.state.isCollapsed)
        rig.inventory.space = SpaceInfo(id: 1, kind: .user)
        rig.model.refresh()
        #expect(!rig.model.state.isCollapsed)
        rig.inventory.space = SpaceInfo(id: 9, kind: .fullscreen)
        rig.model.refresh()
        #expect(!rig.model.state.isCollapsed)
        rig.model.toggleHidden()
        #expect(rig.model.state.isCollapsed)

        // The setting off: a full-screen Space is like a desktop.
        let plain = Rig()
        plain.settings.settings.hideInFullScreen = false
        plain.twoStages()
        plain.inventory.space = SpaceInfo(id: 9, kind: .fullscreen)
        plain.model.refresh()
        #expect(!plain.model.state.isCollapsed)
    }

    @Test func theHandleKeepsAPeekingStripShown() {
        let rig = Rig()
        var pointer = (onEdge: false, inBand: false)
        let peek = EdgePeekTracker(probe: { pointer }, monitorsPointer: false)
        rig.model.peek = peek
        rig.twoStages()
        rig.model.refresh()
        rig.model.toggleHidden()
        #expect(rig.model.state.isCollapsed && !rig.model.state.isPeeking)

        // The pointer touches the edge: the strip is out, and no longer collapsed.
        pointer = (true, true)
        peek.pointerMoved()
        #expect(rig.model.state.isPeeking && !rig.model.state.isCollapsed)

        // Its handle keeps it: shown, and the edge is no longer watched.
        rig.model.toggleHidden()
        #expect(!rig.model.state.isPeeking && !rig.model.state.isCollapsed)
        pointer = (false, false)
        peek.pointerMoved()
        #expect(!rig.model.state.isCollapsed)
        #expect(!peek.isRevealed)
    }

    @Test func automaticPositionFollowsStageManagerAndTheDock() {
        // Stage Manager on, the Dock at the bottom: Stage Manager's strip has the left side.
        let rig = Rig()
        rig.twoStages()
        rig.model.refresh()
        #expect(rig.model.state.edge == .right)

        // Stage Manager off: the left side is free.
        rig.reader.isStageManagerEnabled = false
        rig.model.refresh()
        #expect(rig.model.state.edge == .left)

        // A Dock that is always there on the left takes it; one that hides does not.
        rig.dock.placement = DockPlacement(side: .left, autohides: false)
        rig.model.refresh()
        #expect(rig.model.state.edge == .right)
        rig.dock.placement = DockPlacement(side: .left, autohides: true)
        rig.model.refresh()
        #expect(rig.model.state.edge == .left)

        // Both sides taken (Stage Manager's strip is right of a Dock on the left): the bottom.
        rig.reader.isStageManagerEnabled = true
        rig.dock.placement = DockPlacement(side: .left, autohides: false)
        rig.model.refresh()
        #expect(rig.model.state.edge == .bottom)

        // A set position is taken as it is.
        rig.settings.settings.stripPosition = .top
        rig.model.refresh(force: true)
        #expect(rig.model.state.edge == .top)
    }

    @Test func aShownSpaceIsNotArmed() {
        let rig = Rig()
        let peek = EdgePeekTracker(probe: { (true, true) }, monitorsPointer: false)
        rig.model.peek = peek
        rig.twoStages()
        rig.model.refresh()
        peek.pointerMoved()
        #expect(!peek.isRevealed)
        #expect(!rig.model.state.isPeeking)
    }

    @Test func fullScreenShowsItsWindowActiveAndTheDesktopDimmed() {
        let rig = Rig()
        rig.twoStages()
        rig.inventory.windows.append(
            WindowInfo(id: 9, appID: "F", appName: "F", spaceID: 9, spaceKind: .fullscreen, order: 0))
        rig.inventory.space = SpaceInfo(id: 9, kind: .fullscreen)
        rig.model.refresh()
        let all = rig.model.state.items
        #expect(all.filter(\.isActive).map(\.id) == ["fullscreen:9"])
        let desktop = all.filter { $0.id.hasPrefix("app:") }
        #expect(Set(desktop.map(\.key)) == [ItemKey("A"), ItemKey("B")])
        #expect(desktop.allSatisfy { !$0.isActive && $0.elsewhereBadge != nil })
        // Rule 10a: the section of the full-screen window is the current one.
        #expect(rig.model.state.currentSection == "space.9")
        #expect(all.first { $0.isActive }?.section == "space.9")
        #expect(desktop.allSatisfy { $0.section == "space.1" })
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

    @Test func eachDesktopGroupIsInTheStoredOrder() {
        let rig = Rig()
        rig.inventory.windows = [
            rig.win(1, "A", order: 0, space: 1), rig.win(2, "B", order: 1, space: 1),
            rig.win(3, "C", order: 0, space: 2), rig.win(4, "D", order: 1, space: 2),
        ]
        rig.inventory.space = SpaceInfo(id: 1, kind: .user)
        rig.reader.active = [1]
        rig.reader.parked = [[2]]
        rig.settings.saveOrder(["D", "B", "C", "A"].map { ItemKey($0) })
        rig.model.refresh()
        let shown = rig.model.state.items
        #expect(shown.map(\.id) == ["app:B@1", "app:A@1", "app:D@2", "app:C@2"])
        #expect(shown.map(\.section) == ["space.1", "space.1", "space.2", "space.2"])
        #expect(rig.model.state.currentSection == "space.1")
        // Nothing new: the stored order is left alone.
        #expect(rig.settings.settings.order.map(\.rawValue) == ["D", "B", "C", "A"])
        rig.model.stop()
    }

    @Test func otherSpaceLookSettingsReachTheViewState() {
        let rig = Rig()
        rig.model.start()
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
        let all = rig.model.state.items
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
        #expect(rig.model.state.items.count == 2)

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
        let shown = rig.model.state.items
        // Desktop 1: A and B; A full screen; desktop 2: C.
        #expect(shown.map(\.id) == ["app:A@1", "app:B@1", "fullscreen:9", "app:C@2"])
        #expect(shown.map(\.section) == ["space.1", "space.1", "space.5", "space.2"])
        #expect(shown.map(\.fullScreenTitle) == [nil, nil, "Film", nil])
        #expect(shown.map(\.hasMultiWindowLook) == [false, false, false, false])
        // Sized like an app of its own (rule 18): there is room, so it is large.
        #expect(shown.map(\.isSmall) == [false, false, false, false])

        // It cannot be pinned.
        rig.model.setPin(itemID: "fullscreen:9", level: .large)
        #expect(rig.settings.settings.pins.isEmpty)

        // One list for all desktops: directly after its app.
        rig.settings.settings.groupByDesktop = false
        rig.model.refresh(force: true)
        #expect(rig.model.state.items.map(\.id) == ["app:A", "fullscreen:9", "app:B", "app:C"])
        rig.settings.settings.groupByDesktop = true
        rig.model.refresh(force: true)

        rig.model.click(itemID: "fullscreen:9", anchor: .zero)
        await rig.model.lastActionTask?.value
        #expect(rig.activator.activated.map(\.0) == [9])

        rig.settings.settings.showFullScreenWindows = false
        rig.model.refresh(force: true)
        // The full-screen window is a window of its Space: A has an item there too (rule 9).
        #expect(rig.model.state.items.map(\.id) == ["app:A@1", "app:B@1", "app:A@5", "app:C@2"])
        #expect(rig.model.state.items.first?.hasMultiWindowLook == false)
        rig.model.stop()
    }

    // MARK: Drag (rule 11a)

    /// Desktop 1: A (active), B, C; desktop 2: D. The fixed order is A, B, C, D.
    private func dragRig() -> Rig {
        let rig = Rig()
        rig.inventory.windows = [
            rig.win(1, "A", order: 0), rig.win(2, "B", order: 1), rig.win(3, "C", order: 2),
            rig.win(4, "D", order: 0, space: 2),
        ]
        rig.reader.active = [1]
        rig.reader.parked = [[2], [3]]
        rig.front.order = ["A", "B", "C", "D"]
        rig.model.refresh()
        return rig
    }

    /// Lays the ids out as one column of 50 pt lines, as the views would report it.
    private func layOut(_ rig: Rig, _ ids: [String]) {
        var frames: [String: CGRect] = [:]
        for (index, id) in ids.enumerated() {
            frames[id] = CGRect(x: 0, y: CGFloat(index) * 50, width: 64, height: 50)
        }
        rig.model.state.itemFrames = frames
    }

    private func ids(_ rig: Rig) -> [String] { rig.model.state.items.map(\.id) }

    @Test func draggingAnItemChangesTheOrderAndSavesItOnce() {
        let rig = dragRig()
        let start = ["app:A@1", "app:B@1", "app:C@1", "app:D@2"]
        #expect(ids(rig) == start)
        #expect(rig.model.state.items.map(\.isDraggable) == [true, true, true, true])
        layOut(rig, start)
        var settingsChanges = 0
        rig.settings.addObserver { _ in settingsChanges += 1 }

        // Lifted: nothing moves yet.
        rig.model.drag(itemID: "app:A@1", from: CGPoint(x: 30, y: 25), to: CGPoint(x: 30, y: 30))
        #expect(rig.model.state.draggedID == "app:A@1")
        #expect(rig.model.state.dragOrigin == CGRect(x: 0, y: 0, width: 64, height: 50))
        #expect(rig.model.state.dragTranslation == CGSize(width: 0, height: 5))
        #expect(ids(rig) == start)
        // Past the centre of B: A goes after it.
        rig.model.drag(itemID: "app:A@1", from: CGPoint(x: 30, y: 25), to: CGPoint(x: 30, y: 80))
        #expect(ids(rig) == ["app:B@1", "app:A@1", "app:C@1", "app:D@2"])
        // The views have not laid the new order out yet: their frames are not used.
        rig.model.drag(itemID: "app:A@1", from: CGPoint(x: 30, y: 25), to: CGPoint(x: 30, y: 140))
        #expect(ids(rig) == ["app:B@1", "app:A@1", "app:C@1", "app:D@2"])
        layOut(rig, ids(rig))
        rig.model.drag(itemID: "app:A@1", from: CGPoint(x: 30, y: 25), to: CGPoint(x: 30, y: 140))
        #expect(ids(rig) == ["app:B@1", "app:C@1", "app:A@1", "app:D@2"])
        // The drag stays in its desktop's group: D on desktop 2 is no neighbour to pass.
        layOut(rig, ids(rig))
        rig.model.drag(itemID: "app:A@1", from: CGPoint(x: 30, y: 25), to: CGPoint(x: 30, y: 190))
        #expect(ids(rig) == ["app:B@1", "app:C@1", "app:A@1", "app:D@2"])
        // Nothing is stored before the item is let go.
        #expect(rig.settings.settings.order.map(\.rawValue) == ["A", "B", "C", "D"])

        rig.model.endDrag()
        #expect(rig.model.state.draggedID == nil)
        #expect(rig.settings.settings.order.map(\.rawValue) == ["B", "C", "A", "D"])
        #expect(settingsChanges == 0)
        #expect(ids(rig) == ["app:B@1", "app:C@1", "app:A@1", "app:D@2"])
        rig.model.stop()
    }

    @Test func draggingInAHorizontalStripReorders() {
        let rig = dragRig()
        rig.settings.settings.stripPosition = .bottom
        rig.model.refresh(force: true)
        #expect(rig.model.state.edge == .bottom)
        // One row of 50 pt cells, 64 high.
        func layOutRow(_ ids: [String]) {
            var frames: [String: CGRect] = [:]
            for (index, id) in ids.enumerated() {
                frames[id] = CGRect(x: CGFloat(index) * 50, y: 0, width: 50, height: 64)
            }
            rig.model.state.itemFrames = frames
        }
        layOutRow(ids(rig))
        // Moving down changes nothing: the row runs left to right.
        rig.model.drag(itemID: "app:A@1", from: CGPoint(x: 25, y: 30), to: CGPoint(x: 25, y: 60))
        #expect(ids(rig) == ["app:A@1", "app:B@1", "app:C@1", "app:D@2"])
        // Right of the centre of B: A goes after it.
        rig.model.drag(itemID: "app:A@1", from: CGPoint(x: 25, y: 30), to: CGPoint(x: 80, y: 30))
        #expect(ids(rig) == ["app:B@1", "app:A@1", "app:C@1", "app:D@2"])
        layOutRow(ids(rig))
        rig.model.drag(itemID: "app:A@1", from: CGPoint(x: 25, y: 30), to: CGPoint(x: 140, y: 30))
        #expect(ids(rig) == ["app:B@1", "app:C@1", "app:A@1", "app:D@2"])
        rig.model.endDrag()
        #expect(rig.settings.settings.order.map(\.rawValue) == ["B", "C", "A", "D"])
        rig.model.stop()
    }

    @Test func aDragIsNoClickAndTheSystemWaits() async {
        let rig = dragRig()
        layOut(rig, ids(rig))
        rig.model.drag(itemID: "app:B@1", from: CGPoint(x: 30, y: 75), to: CGPoint(x: 30, y: 80))
        // A window opens meanwhile: the strip stands still under the pointer.
        rig.inventory.windows.append(rig.win(5, "E", order: 3))
        rig.reader.parked = [[2], [3], [5]]
        rig.model.refresh()
        #expect(ids(rig) == ["app:A@1", "app:B@1", "app:C@1", "app:D@2"])
        // No click while dragging, and none from letting go.
        rig.model.click(itemID: "app:B@1", anchor: .zero)
        rig.model.endDrag()
        rig.model.click(itemID: "app:B@1", anchor: .zero)
        await rig.model.lastActionTask?.value
        #expect(rig.activator.activated.isEmpty)
        // Let go where it was: nothing to store, and the system is read again.
        #expect(rig.settings.settings.order.map(\.rawValue) == ["A", "B", "C", "D"])
        rig.model.refresh()
        #expect(ids(rig) == ["app:A@1", "app:B@1", "app:C@1", "app:E@1", "app:D@2"])
        rig.model.stop()
    }

    @Test func aLiftedItemsGroupShowsItsTrueOrder() {
        let rig = Rig()
        rig.settings.settings.largeCount = 2
        rig.settings.settings.smallCount = 2
        rig.settings.saveOrder(["A", "B", "C", "D"].map { ItemKey($0) })
        rig.inventory.windows = (1...4).map { rig.win(WindowID($0), ["A", "B", "C", "D"][$0 - 1], order: $0) }
        rig.reader.active = [1]
        rig.reader.parked = [[2], [3], [4]]
        rig.front.order = ["A", "C", "B", "D"]
        rig.model.refresh()
        // A and C are large; B and D share a line between them.
        let compact = ["app:A@1", "app:B@1", "app:D@1", "app:C@1"]
        #expect(ids(rig) == compact)
        #expect(rig.model.state.items.map(\.isSmall) == [false, true, true, false])
        rig.model.drag(itemID: "app:C@1", from: CGPoint(x: 30, y: 100), to: CGPoint(x: 30, y: 105))
        #expect(ids(rig) == ["app:A@1", "app:B@1", "app:C@1", "app:D@1"])
        // Sizes do not change while dragging.
        #expect(rig.model.state.items.map(\.isSmall) == [false, true, false, true])
        rig.model.endDrag()
        #expect(ids(rig) == compact)
        #expect(rig.settings.settings.order.map(\.rawValue) == ["A", "B", "C", "D"])
        rig.model.stop()
    }

    @Test func liveAndFullScreenItemsCannotBeDragged() {
        let rig = dragRig()
        rig.inventory.windows.append(
            WindowInfo(id: 9, appID: "A", appName: "A", spaceID: 5, spaceKind: .fullscreen, order: 0))
        rig.model.refresh()
        rig.model.statusCenter.set(call(.top), for: "B", source: .mic)
        layOut(rig, (rig.model.state.live + rig.model.state.items).map(\.id))
        let flags = Dictionary(uniqueKeysWithValues: (rig.model.state.live + rig.model.state.items).map { ($0.id, $0.isDraggable) })
        #expect(flags == ["app:B@1": false, "app:A@1": true, "app:C@1": true, "fullscreen:9": false, "app:D@2": true])
        for id in ["app:B@1", "fullscreen:9", "app:Z@1"] {
            rig.model.drag(itemID: id, from: .zero, to: CGPoint(x: 0, y: 300))
            #expect(rig.model.state.draggedID == nil)
        }
        // A dragged item that goes live is let go; what was dragged so far is kept.
        rig.model.drag(itemID: "app:C@1", from: CGPoint(x: 30, y: 125), to: CGPoint(x: 30, y: 60))
        #expect(rig.model.state.draggedID == "app:C@1")
        #expect(rig.model.state.items.map(\.id).prefix(2) == ["app:C@1", "app:A@1"])
        rig.model.statusCenter.set(call(.top), for: "C", source: .mic)
        #expect(rig.model.state.draggedID == nil)
        #expect(rig.settings.settings.order.map(\.rawValue) == ["C", "A", "B", "D"])
        rig.model.stop()
    }

    /// The whole way: mouse events on the hosted strip, the real layout, the model, the store.
    @Test func draggingWithTheMouseReordersTheHostedStrip() async throws {
        let rig = dragRig()
        let host = NSHostingView(rootView: StripRootView(state: rig.model.state))
        let window = NSPanel(
            contentRect: NSRect(x: -4000, y: -4000, width: 64, height: 400),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        /// `point` is in the strip's coordinate space (top-left origin).
        func send(_ type: NSEvent.EventType, _ point: CGPoint) async throws {
            let event = NSEvent.mouseEvent(
                with: type, location: NSPoint(x: point.x, y: host.bounds.height - point.y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
            window.sendEvent(try #require(event))
            try await Task.sleep(for: .milliseconds(20))
        }
        let frames = rig.model.state.itemFrames
        let a = try #require(frames["app:A@1"])
        let b = try #require(frames["app:B@1"])
        let d = try #require(frames["app:D@2"])
        // Down through its own group and on to the item of the other desktop.
        var point = CGPoint(x: a.midX, y: a.midY)
        try await send(.leftMouseDown, point)
        while point.y < d.midY {
            point.y += 4
            try await send(.leftMouseDragged, point)
        }
        #expect(rig.model.state.draggedID == "app:A@1")
        #expect(ids(rig) == ["app:B@1", "app:C@1", "app:A@1", "app:D@2"])
        // And back up, just above the middle of the second line (where C stands now).
        while point.y > b.midY - 6 {
            point.y -= 4
            try await send(.leftMouseDragged, point)
        }
        try await send(.leftMouseUp, point)
        #expect(rig.model.state.draggedID == nil)
        #expect(ids(rig) == ["app:B@1", "app:A@1", "app:C@1", "app:D@2"])
        #expect(rig.settings.settings.order.map(\.rawValue) == ["B", "A", "C", "D"])
        #expect(rig.activator.activated.isEmpty)
        window.close()
        rig.model.stop()
    }

    // MARK: Statuses (rules 19-24)

    private func call(_ prominence: StatusProminence = .normal, state: String = "call", open: String? = nil) -> AppStatus {
        AppStatus(state: state, prominence: prominence, open: open, startedAt: Date())
    }

    @Test func statusChangeRedrawsWithoutReadingTheSystem() {
        let rig = Rig()
        rig.twoStages()
        rig.model.refresh()
        let reads = rig.reader.calls
        let changes = rig.changes.n
        rig.model.statusCenter.set(call(), for: "B", source: .api)
        let b = rig.model.state.items.first { $0.id == "app:B@1" }
        #expect(b?.look(at: 0)?.badge == .symbol("mic.fill", .orange))
        #expect(rig.reader.calls == reads)
        #expect(rig.changes.n == changes + 1)
        rig.model.statusCenter.clear(app: "B", source: .api)
        #expect(rig.model.state.items.allSatisfy { $0.looks.isEmpty })
        #expect(rig.reader.calls == reads)
    }

    @Test func topStatusMovesTheItemIntoTheLiveSectionAndBack() {
        let rig = Rig()
        rig.twoStages()
        rig.model.refresh()
        #expect(rig.model.state.items.map(\.id) == ["app:A@1", "app:B@1"])
        rig.model.statusCenter.set(call(.top), for: "B", source: .mic)
        #expect(rig.model.state.live.map(\.id) == ["app:B@1"])
        #expect(rig.model.state.live.first?.isLive == true)
        #expect(rig.model.state.items.map(\.id) == ["app:A@1"])
        // Cannot be pinned while live.
        rig.model.setPin(itemID: "app:B@1", level: .small)
        #expect(rig.settings.settings.pins.isEmpty)
        rig.model.statusCenter.clear(app: "B", source: .mic)
        #expect(rig.model.state.live.isEmpty)
        #expect(rig.model.state.items.map(\.id) == ["app:A@1", "app:B@1"])
    }

    @Test func expiredStatusesLeaveTheLiveSection() {
        let clock = ManualClock()
        let rig = Rig(statusCenter: clock.makeCenter())
        rig.twoStages()
        rig.model.refresh()
        var top = call(.top)
        top.startedAt = clock.now
        top.expiresAt = clock.now.addingTimeInterval(30)
        rig.model.statusCenter.set(top, for: "A", source: .api)
        #expect(rig.model.state.live.map(\.id) == ["app:A@1"])
        clock.advance(31)
        #expect(rig.model.state.live.isEmpty)
    }

    @Test func statusItemOpensItsLinkOrTheApp() {
        let rig = Rig()
        rig.twoStages()
        rig.model.refresh()
        var launched: [AppID] = []
        var opened: [URL] = []
        rig.model.launchApp = { launched.append($0) }
        rig.model.openURL = { opened.append($0) }
        rig.model.statusCenter.set(call(.keep, state: "attention"), for: "Z", source: .api)
        #expect(rig.model.state.live.map(\.id) == ["status:Z"])
        #expect(rig.model.state.live.first?.isStatusItem == true)
        #expect(rig.model.state.live.first?.look(at: 0)?.badge == .dot(.blue))
        rig.model.click(itemID: "status:Z", anchor: .zero)
        #expect(launched == ["Z"])
        #expect(opened.isEmpty)

        rig.model.statusCenter.set(call(.keep, state: "attention", open: "https://example.com/z"), for: "Z", source: .api)
        rig.model.click(itemID: "status:Z", anchor: .zero)
        #expect(opened == [URL(string: "https://example.com/z")!])
        #expect(launched == ["Z"])
        #expect(rig.activator.activated.isEmpty)
    }

    @Test func clickClearsAnAnnouncementAndOpensItsLink() async {
        let rig = Rig()
        rig.twoStages()
        rig.model.refresh()
        var opened: [URL] = []
        rig.model.openURL = { opened.append($0) }
        rig.model.statusCenter.set(
            call(.keep, state: "attention", open: "https://example.com/news"), for: "B", source: .announce)
        rig.model.click(itemID: "app:B@1", anchor: .zero)
        await rig.model.lastActionTask?.value
        #expect(opened == [URL(string: "https://example.com/news")!])
        #expect(rig.activator.activated.isEmpty)
        #expect(rig.model.statusCenter.resolved["B"] == nil)

        // Without a link the click clears the mark and does what it always does.
        rig.model.statusCenter.set(call(.keep, state: "attention"), for: "B", source: .announce)
        rig.model.click(itemID: "app:B@1", anchor: .zero)
        await rig.model.lastActionTask?.value
        #expect(rig.model.statusCenter.resolved["B"] == nil)
        #expect(rig.activator.activated.map(\.0) == [2])
        rig.model.stop()
    }
}

private final class NoCapture: WindowCapturing, @unchecked Sendable {
    let isPermitted = false
    func image(of windowID: WindowID, fitting pixels: CGSize) async -> CGImage? { nil }
    func windowTitles() -> [WindowID: String] { [:] }
}

/// Rule 29: the board as the model makes it and acts on it.
@MainActor
@Suite("Board model")
struct BoardModelTests {
    @Test func theBoardShowsEverySpaceAndWhatTheStripLeftOut() {
        let rig = Rig()
        rig.settings.settings.groupByDesktop = false
        rig.settings.settings.largeCount = 1
        rig.settings.settings.smallCount = 0
        rig.inventory.windows = [rig.win(1, "A", order: 0), rig.win(2, "B", order: 1), rig.win(3, "C", order: 0, space: 2)]
        rig.inventory.order = [1, 2]
        rig.reader.active = [1]
        rig.reader.parked = [[2]]
        rig.front.order = ["A", "B", "C"]
        rig.model.refresh()
        let board = rig.model.makeBoard()
        #expect(board.columns.map(\.spaceID) == [1, 2])
        #expect(board.columns[0].shown.map(\.id) == [1])
        #expect(board.columns[0].hidden.map(\.id) == [2])
        #expect(board.columns[1].hidden.map(\.id) == [3])
        #expect(rig.model.strip.hidden.count == 2)
    }

    @Test func aClickOnAWindowOfTheBoardActivatesIt() async {
        let rig = Rig()
        rig.twoStages()
        rig.model.refresh()
        let window = rig.model.makeBoard().columns[0].shown.first { $0.id == 2 }
        rig.model.activate(try! #require(window))
        await rig.model.lastActionTask?.value
        #expect(rig.activator.activated.map(\.0) == [2])
    }

    @Test func aLooseWindowOfSidestageOpensItsSettings() {
        let rig = Rig()
        rig.twoStages()
        rig.model.ownAppID = "sidestage"
        rig.inventory.loose = [rig.win(9, "sidestage", order: 0)]
        var opened = 0
        rig.model.openSettingsHandler = { opened += 1 }
        rig.model.refresh()
        let loose = rig.model.makeBoard().columns[0].shown.first { $0.id == 9 }
        rig.model.activate(try! #require(loose))
        #expect(opened == 1)
        #expect(rig.activator.activated.isEmpty)
    }

    @Test func theBoardButtonAndEverySnapshotReachTheBoard() {
        let rig = Rig()
        var opened = 0
        var applied = 0
        rig.model.openBoardHandler = { opened += 1 }
        rig.model.onSnapshotApplied = { applied += 1 }
        rig.model.openBoard()
        #expect(opened == 1)
        rig.twoStages()
        rig.model.refresh()
        #expect(applied >= 1)
    }

    @Test func thePanelTakesTheKeyboardWithoutActivating() {
        let rig = Rig()
        let controller = BoardPanelController(model: rig.model, icons: FakeIcons(), capture: NoCapture())
        // There is no panel until the board opens: every opening makes a new one.
        #expect(controller.panel == nil)
        let panel = controller.makePanel(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        #expect(panel.canBecomeKey == true)
        #expect(panel.canBecomeMain == false)
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.level == .statusBar)
        #expect(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        #expect(panel.isVisible == false)
        #expect(controller.isOpen == false)
        // Closing a board that is not open does nothing.
        controller.close()
        #expect(rig.model.onSnapshotApplied == nil)
    }

    @Test func escapeReachesThePanelsCancel() throws {
        let rig = Rig()
        let controller = BoardPanelController(model: rig.model, icons: FakeIcons(), capture: NoCapture())
        let panel = controller.makePanel(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        var cancelled = 0
        panel.onCancel = { cancelled += 1 }
        let escape = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        panel.keyDown(with: escape)
        #expect(cancelled == 1)
    }
}

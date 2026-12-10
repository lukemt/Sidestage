import AppKit
import Observation
import SidestageCore
import SidestageSystem

@MainActor
struct SnapshotBuilder {
    let inventory: WindowInventoryProvider
    let stageReader: StageReader
    let frontOrder: FrontOrderSource
    let dock: DockPlacementSource?

    init(
        inventory: WindowInventoryProvider, stageReader: StageReader, frontOrder: FrontOrderSource,
        dock: DockPlacementSource? = nil
    ) {
        self.inventory = inventory
        self.stageReader = stageReader
        self.frontOrder = frontOrder
        self.dock = dock
    }

    func build() -> SystemSnapshot {
        let space = inventory.currentSpace()
        let windows = inventory.allWindows()
        let front = frontOrder.frontToBackAppIDs()
        let order = inventory.spaceOrder()
        let fullScreen = inventory.fullScreenSpaces()
        // Rule 3a: without Stage Manager there are no stages to read.
        let stageManager = stageReader.isStageManagerEnabled ?? true
        let dock = dock?.dockPlacement() ?? DockPlacement()
        guard let space else {
            return SystemSnapshot(
                currentSpaceID: 0, windows: windows, appFrontOrder: front, spaceOrder: order,
                stageManagerEnabled: stageManager, dock: dock, fullScreenSpaces: fullScreen)
        }
        if space.kind == .fullscreen {
            return SystemSnapshot(
                currentSpaceID: space.id, currentSpaceIsFullScreen: true,
                windows: windows, appFrontOrder: front, spaceOrder: order,
                stageManagerEnabled: stageManager, dock: dock, fullScreenSpaces: fullScreen)
        }
        let current = windows.filter { $0.spaceID == space.id }
        let parked = stageManager ? stageReader.parkedStages() : []
        let active = stageReader.activeStage(
            currentSpaceWindows: current, parked: parked, stageManagerEnabled: stageManager)
        let appOf = Dictionary(windows.map { ($0.id, $0.appID) }, uniquingKeysWith: { first, _ in first })
        let stages = Self.appPilesAreSeparateWindows
            ? Self.splittingAppPiles(parked, appOf: appOf) : parked
        return SystemSnapshot(
            currentSpaceID: space.id, currentSpaceIsFullScreen: false, windows: windows,
            axStages: stages, activeStage: active, appFrontOrder: front,
            spaceOrder: order, looseWindows: inventory.looseWindows(),
            stageManagerEnabled: stageManager, dock: dock, fullScreenSpaces: fullScreen)
    }

    /// Stage Manager's "Show windows from an application: One at a Time"
    /// (`AppWindowGroupingBehavior` = 0). In that mode a parked group whose windows all belong to
    /// one app is not a stage but a pile: activating the app brings back a single window and the
    /// rest stay parked. The pile also shows at most three windows, so its membership shifts on
    /// every swap. Observed on macOS 26.7.1.
    static var appPilesAreSeparateWindows: Bool {
        guard let defaults = UserDefaults(suiteName: "com.apple.WindowManager"),
              let value = defaults.object(forKey: "AppWindowGroupingBehavior") as? Int else { return false }
        return value == 0
    }

    /// Turns every single-app parked group into one stage per window; mixed-app groups are real
    /// stages and stay intact.
    static func splittingAppPiles(_ parked: [[WindowID]], appOf: [WindowID: AppID]) -> [[WindowID]] {
        parked.flatMap { group -> [[WindowID]] in
            let apps = Set(group.compactMap { appOf[$0] })
            return group.count > 1 && apps.count == 1 ? group.map { [$0] } : [group]
        }
    }
}

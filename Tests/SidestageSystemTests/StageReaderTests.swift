import Testing
import SidestageCore
@testable import SidestageSystem

private func win(_ id: WindowID, app: AppID = "a", order: Int = 0, min: Bool = false) -> WindowInfo {
    WindowInfo(id: id, appID: app, appName: app, spaceID: 1, order: order, isMinimized: min)
}

@Suite("StageReader compute")
struct StageReaderComputeTests {
    @Test func parkedExcluded() {
        let r = SystemStageReader.computeActiveStage(
            currentSpaceWindows: [win(1), win(2, order: 1)], parked: [[2]],
            onScreen: [1, 2], degradedFrontmostAppID: nil)
        #expect(r == [1])
    }
    @Test func minimizedExcluded() {
        let r = SystemStageReader.computeActiveStage(
            currentSpaceWindows: [win(1, min: true), win(2, order: 1)], parked: [],
            onScreen: [1, 2], degradedFrontmostAppID: nil)
        #expect(r == [2])
    }
    @Test func offScreenExcluded() {
        let r = SystemStageReader.computeActiveStage(
            currentSpaceWindows: [win(1), win(2, order: 1)], parked: [],
            onScreen: [2], degradedFrontmostAppID: nil)
        #expect(r == [2])
    }
    @Test func sortedByOrder() {
        let r = SystemStageReader.computeActiveStage(
            currentSpaceWindows: [win(5, order: 2), win(3, order: 0), win(4, order: 1)], parked: [],
            onScreen: [3, 4, 5], degradedFrontmostAppID: nil)
        #expect(r == [3, 4, 5])
    }
    @Test func degradedRestricts() {
        let ws = [win(1, app: "a"), win(2, app: "b", order: 1)]
        let r = SystemStageReader.computeActiveStage(
            currentSpaceWindows: ws, parked: [], onScreen: [1, 2], degradedFrontmostAppID: "b")
        #expect(r == [2])
    }
    @Test func degradedFallsBackToTopmostApp() {
        let ws = [win(1, app: "a"), win(2, app: "b", order: 1)]
        let r = SystemStageReader.computeActiveStage(
            currentSpaceWindows: ws, parked: [], onScreen: [1, 2], degradedFrontmostAppID: "zzz")
        #expect(r == [1])
    }
    @Test func emptyInput() {
        #expect(SystemStageReader.computeActiveStage(
            currentSpaceWindows: [], parked: [], onScreen: [], degradedFrontmostAppID: nil).isEmpty)
    }
}

@Suite("StageReader live")
@MainActor
struct StageReaderLiveTests {
    @Test func parkedEmptyWithoutAX() {
        if !AccessibilityPermission.isTrusted {
            #expect(SystemStageReader().parkedStages().isEmpty)
        }
    }
    @Test func activeStageDoesNotCrash() {
        let reader = SystemStageReader()
        _ = reader.activeStage(currentSpaceWindows: [], parked: [])
        _ = reader.isStageManagerEnabled
    }
}

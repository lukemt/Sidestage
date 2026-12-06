import CoreGraphics
import Testing
import SidestageCore
@testable import SidestageSystem

@MainActor
@Suite("Activator initial path")
struct ActivatorPathTests {
    private func win(space: SpaceID = 1, kind: SpaceKind = .user) -> WindowInfo {
        WindowInfo(id: 10, appID: "a.b", appName: "A", spaceID: space, spaceKind: kind, order: 0)
    }

    @Test func otherSpace() {
        #expect(SystemWindowActivator.initialPath(window: win(space: 2), currentSpaceID: 1, targetIsFrontmostApp: false) == .privateDirect)
    }
    @Test func fullscreen() {
        #expect(SystemWindowActivator.initialPath(window: win(kind: .fullscreen), currentSpaceID: 1, targetIsFrontmostApp: false) == .privateDirect)
    }
    @Test func frontmost() {
        #expect(SystemWindowActivator.initialPath(window: win(), currentSpaceID: 1, targetIsFrontmostApp: true) == .privateDirect)
    }
    @Test func sameSpaceNotFrontmost() {
        #expect(SystemWindowActivator.initialPath(window: win(), currentSpaceID: 1, targetIsFrontmostApp: false) == .publicFirst)
    }
    @Test func unknownWindow() {
        #expect(SystemWindowActivator.initialPath(window: nil, currentSpaceID: 1, targetIsFrontmostApp: false) == .publicFirst)
    }
    @Test func nilCurrentSpace() {
        #expect(SystemWindowActivator.initialPath(window: win(), currentSpaceID: nil, targetIsFrontmostApp: false) == .publicFirst)
        #expect(SystemWindowActivator.initialPath(window: win(), currentSpaceID: nil, targetIsFrontmostApp: true) == .privateDirect)
    }
}

@MainActor
@Suite("Activator top window")
struct ActivatorTopWindowTests {
    private func entry(_ id: UInt32, layer: Int = 0) -> [String: Any] {
        [kCGWindowNumber as String: id, kCGWindowLayer as String: layer]
    }

    /// The case from the log: Chrome was the frontmost app, its window 366 stayed behind the
    /// web app window 2531, and its picture-in-picture window floated above both.
    @Test func aWindowOfAnotherAppAboveTheTargetIsSeen() {
        let list = [entry(3424, layer: 3), entry(2531), entry(366)]
        #expect(SystemWindowActivator.topWindow(in: list, known: [366, 2531]) == 2531)
    }

    @Test func windowsOutsideTheSnapshotDoNotCount() {
        let list = [entry(900), entry(366), entry(2531)]
        #expect(SystemWindowActivator.topWindow(in: list, known: [366, 2531]) == 366)
        #expect(SystemWindowActivator.topWindow(in: list, known: nil) == 900)
    }

    @Test func noNormalWindow() {
        #expect(SystemWindowActivator.topWindow(in: [entry(3424, layer: 3)], known: nil) == nil)
    }
}

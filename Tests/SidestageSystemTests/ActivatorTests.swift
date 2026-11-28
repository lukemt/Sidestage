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

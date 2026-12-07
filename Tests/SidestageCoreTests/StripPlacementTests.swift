import Testing
@testable import SidestageCore

@Suite("StripPlacement")
struct StripPlacementTests {
    private func automatic(_ side: DockSide, hides: Bool, stageManager: Bool) -> StripEdge {
        StripPlacement.edge(
            position: .automatic, dock: DockPlacement(side: side, autohides: hides), stageManager: stageManager)
    }

    @Test func automaticTakesTheFirstFreeSide() {
        // The Dock at the bottom never takes a side the strip wants first.
        #expect(automatic(.bottom, hides: false, stageManager: false) == .left)
        #expect(automatic(.bottom, hides: true, stageManager: false) == .left)
        // Stage Manager's strip is on the left.
        #expect(automatic(.bottom, hides: false, stageManager: true) == .right)
        // The Dock on the left: a hidden one shares its side, Stage Manager's strip is right.
        #expect(automatic(.left, hides: true, stageManager: false) == .left)
        #expect(automatic(.left, hides: true, stageManager: true) == .left)
        #expect(automatic(.left, hides: false, stageManager: false) == .right)
        #expect(automatic(.left, hides: false, stageManager: true) == .bottom)
        // The Dock on the right.
        #expect(automatic(.right, hides: false, stageManager: false) == .left)
        #expect(automatic(.right, hides: true, stageManager: false) == .left)
        #expect(automatic(.right, hides: true, stageManager: true) == .right)
        #expect(automatic(.right, hides: false, stageManager: true) == .bottom)
    }

    @Test func automaticNeverTakesTheTop() {
        for side in [DockSide.left, .bottom, .right] {
            for hides in [false, true] {
                for stageManager in [false, true] {
                    #expect(automatic(side, hides: hides, stageManager: stageManager) != .top)
                }
            }
        }
    }

    @Test func aSetPositionIsTakenAsItIs() {
        // Also where the Dock and Stage Manager's strip are.
        let dock = DockPlacement(side: .left, autohides: false)
        #expect(StripPlacement.edge(position: .left, dock: dock, stageManager: true) == .left)
        #expect(StripPlacement.edge(position: .right, dock: dock, stageManager: true) == .right)
        #expect(StripPlacement.edge(position: .top, dock: dock, stageManager: true) == .top)
        #expect(StripPlacement.edge(position: .bottom, dock: dock, stageManager: true) == .bottom)
    }
}

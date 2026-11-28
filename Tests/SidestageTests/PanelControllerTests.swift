import AppKit
import Testing
@testable import Sidestage

@MainActor
@Suite("PanelController")
struct PanelControllerTests {
    @Test func panelConfiguration() {
        let controller = StripPanelController(state: StripViewState())
        let panel = controller.panel
        #expect(panel.level.rawValue == Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        #expect(panel.collectionBehavior == [.canJoinAllSpaces, .stationary, .ignoresCycle])
        #expect(panel.canBecomeKey == false)
        #expect(panel.canBecomeMain == false)
        #expect(panel.hidesOnDeactivate == false)
        #expect(panel.isOpaque == false)
        #expect(panel.hasShadow == false)
        #expect(panel.isVisible == false)
        #expect(controller.hostingView.acceptsFirstMouse(for: nil) == true)
    }

    @Test func panelFrameMath() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let visible = CGRect(x: 0, y: 0, width: 1000, height: 770)
        let frame = StripPanelController.panelFrame(
            contentHeight: 200, iconSize: 48, screenFrame: screen, visibleFrame: visible)
        #expect(frame.minX == 4)
        #expect(frame.width == 64)
        #expect(frame.height == 200)
        #expect(frame.midY == 385)
    }

    @Test func panelFrameClampsHeight() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let visible = CGRect(x: 0, y: 0, width: 1000, height: 770)
        let tall = StripPanelController.panelFrame(
            contentHeight: 5000, iconSize: 32, screenFrame: screen, visibleFrame: visible)
        #expect(tall.height == 754)
        #expect(tall.width == 48)
        let tiny = StripPanelController.panelFrame(
            contentHeight: 0, iconSize: 32, screenFrame: screen, visibleFrame: visible)
        #expect(tiny.height == 1)
    }
}

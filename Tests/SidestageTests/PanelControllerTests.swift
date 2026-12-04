import AppKit
import Testing
@testable import Sidestage

@MainActor
@Suite("PanelController")
struct PanelControllerTests {
    @Test func panelConfiguration() {
        let controller = StripPanelController(state: StripViewState())
        let panel = controller.panel
        #expect(panel.level == .floating)
        #expect(panel.collectionBehavior == [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary])
        #expect(panel.canBecomeKey == false)
        #expect(panel.canBecomeMain == false)
        #expect(panel.hidesOnDeactivate == false)
        #expect(panel.isOpaque == false)
        #expect(panel.hasShadow == false)
        #expect(panel.isVisible == false)
        #expect(controller.hostingView.acceptsFirstMouse(for: nil) == true)
    }

    @Test func stripAboveWindowsSwitchesTheLevel() {
        let controller = StripPanelController(state: StripViewState(), aboveWindows: false)
        let desktop = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        #expect(controller.panel.level == desktop)
        controller.setAboveWindows(true)
        #expect(controller.panel.level == .floating)
        controller.setAboveWindows(false)
        #expect(controller.panel.level == desktop)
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

    @Test func itemScreenFrameFromTheFlippedHostingView() {
        let state = StripViewState()
        let controller = StripPanelController(state: state)
        controller.panel.setFrame(NSRect(x: 100, y: 200, width: 64, height: 500), display: false)
        controller.hostingView.frame = NSRect(x: 0, y: 0, width: 64, height: 500)
        #expect(controller.screenFrame(forItemID: "app:A") == nil)
        state.itemFrames["app:A"] = CGRect(x: 8, y: 10, width: 48, height: 50)
        #expect(controller.screenFrame(forItemID: "app:A") == CGRect(x: 108, y: 640, width: 48, height: 50))
    }
}

import AppKit
import SidestageCore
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

    private let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
    /// Below a menu bar of 30.
    private let visible = CGRect(x: 0, y: 0, width: 1000, height: 770)

    private func frame(_ edge: StripEdge, iconSize: Double = 48, visible: CGRect? = nil, menuBar: CGFloat = 0) -> CGRect {
        StripPanelController.panelFrame(
            edge: edge, iconSize: iconSize, screenFrame: screen, visibleFrame: visible ?? self.visible,
            menuBarHeight: menuBar)
    }

    @Test func panelFrameOnTheLeftEdge() {
        // The whole usable height less the end margins, the strip's width, 4 from the edge.
        #expect(frame(.left) == CGRect(x: 4, y: 8, width: 64, height: 754))
        #expect(frame(.left, iconSize: 32).width == 48)
    }

    @Test func panelFrameOnTheRightEdge() {
        #expect(frame(.right) == CGRect(x: 932, y: 8, width: 64, height: 754))
    }

    @Test func panelFrameBesideAVisibleDock() {
        // A Dock of 70 on the left, one on the right: the strip stands beside it.
        let dockLeft = CGRect(x: 70, y: 0, width: 930, height: 770)
        #expect(frame(.left, visible: dockLeft).minX == 74)
        let dockRight = CGRect(x: 0, y: 0, width: 930, height: 770)
        #expect(frame(.right, visible: dockRight).maxX == 926)
    }

    @Test func panelFrameOnTheBottomEdge() {
        #expect(frame(.bottom) == CGRect(x: 8, y: 4, width: 984, height: 64))
        // Above a Dock of 70 at the bottom.
        let dock = CGRect(x: 0, y: 70, width: 1000, height: 700)
        #expect(frame(.bottom, visible: dock).minY == 74)
    }

    @Test func panelFrameOnTheTopEdgeLeavesTheMenuBar() {
        #expect(frame(.top, menuBar: 30) == CGRect(x: 8, y: 702, width: 984, height: 64))
        // A full-screen Space has no menu bar in its usable frame; its room stays free.
        #expect(frame(.top, visible: screen, menuBar: 30).maxY == 766)
    }

    @Test func menuOpensTowardTheScreenInterior() {
        // The flipped hosting view: y grows downward, the point is the menu's top-left corner.
        let anchor = CGRect(x: 0, y: 100, width: 64, height: 50)
        let menu = CGSize(width: 200, height: 120)
        #expect(WindowListMenu.origin(anchor: anchor, menuSize: menu, edge: .left) == CGPoint(x: 68, y: 100))
        #expect(WindowListMenu.origin(anchor: anchor, menuSize: menu, edge: .right) == CGPoint(x: -204, y: 100))
        #expect(WindowListMenu.origin(anchor: anchor, menuSize: menu, edge: .top) == CGPoint(x: 0, y: 154))
        #expect(WindowListMenu.origin(anchor: anchor, menuSize: menu, edge: .bottom) == CGPoint(x: 0, y: -24))
    }

    @Test func pointerDepthFromEveryEdge() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let point = CGPoint(x: 30, y: 100)
        #expect(PeekGeometry.depth(of: point, from: .left, in: screen) == 30)
        #expect(PeekGeometry.depth(of: point, from: .right, in: screen) == 970)
        #expect(PeekGeometry.depth(of: point, from: .bottom, in: screen) == 100)
        #expect(PeekGeometry.depth(of: point, from: .top, in: screen) == 700)
        // Beside the screen (another display above it): no depth.
        #expect(PeekGeometry.depth(of: CGPoint(x: 0, y: 900), from: .left, in: screen) == nil)
        #expect(PeekGeometry.depth(of: CGPoint(x: 1200, y: 0), from: .bottom, in: screen) == nil)
    }

    @Test func bandIsTheStripAndTwiceItsThickness() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let left = CGRect(x: 4, y: 8, width: 64, height: 754)
        #expect(PeekGeometry.bandDepth(edge: .left, screen: screen, panel: left) == 196)
        let right = CGRect(x: 932, y: 8, width: 64, height: 754)
        #expect(PeekGeometry.bandDepth(edge: .right, screen: screen, panel: right) == 196)
        let bottom = CGRect(x: 8, y: 4, width: 984, height: 64)
        #expect(PeekGeometry.bandDepth(edge: .bottom, screen: screen, panel: bottom) == 196)
        // Under a menu bar of 30: the band reaches as far beyond the strip.
        let top = CGRect(x: 8, y: 702, width: 984, height: 64)
        #expect(PeekGeometry.bandDepth(edge: .top, screen: screen, panel: top) == 226)
    }

    @Test func theLastRowCountsAsTouching() {
        // At the far edges the pointer reads as the screen's maximum itself: depth 0.
        #expect(PeekGeometry.position(depth: 0, bandDepth: 196) == (true, true))
        #expect(PeekGeometry.position(depth: 2, bandDepth: 196) == (true, true))
        #expect(PeekGeometry.position(depth: 3, bandDepth: 196) == (false, true))
        #expect(PeekGeometry.position(depth: 196, bandDepth: 196) == (false, true))
        #expect(PeekGeometry.position(depth: 197, bandDepth: 196) == (false, false))
        // On the display beyond the edge.
        #expect(PeekGeometry.position(depth: -40, bandDepth: 196) == (false, false))
        #expect(PeekGeometry.position(depth: nil, bandDepth: 196) == (false, false))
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

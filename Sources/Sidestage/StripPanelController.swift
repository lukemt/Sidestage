import AppKit
import SwiftUI
import SidestageCore
import SidestageSystem

final class StripPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class StripPanelController {
    let panel: StripPanel
    let hostingView: FirstMouseHostingView<StripRootView>
    private let state: StripViewState
    private var relayoutScheduled = false
    private var screenObserver: NSObjectProtocol?
    private var spaceObserver: NSObjectProtocol?

    /// Level when the strip floats above app windows (setting `stripAboveWindows`).
    static let aboveWindowsLevel = NSWindow.Level.floating
    /// Level just above the desktop icons, beneath every app window.
    static let desktopLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)

    init(state: StripViewState, aboveWindows: Bool = true) {
        self.state = state
        hostingView = FirstMouseHostingView(rootView: StripRootView(state: state))
        hostingView.sizingOptions = []
        panel = StripPanel(
            contentRect: NSRect(x: 0, y: 0, width: 64, height: 64),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.level = aboveWindows ? Self.aboveWindowsLevel : Self.desktopLevel
        // `.fullScreenAuxiliary`: also on full-screen Spaces (rule 13).
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        // The strip stays even if the application is hidden (Cmd-H in the settings window).
        panel.canHide = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.allowsToolTipsWhenApplicationIsInactive = true
        panel.contentView = hostingView
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.relayout() }
        }
        // Belt and braces: after every Space switch make sure the panel is really on the Space
        // we arrived on, once at once and once after the transition animation.
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.ensureOnScreen(reason: "space")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    MainActor.assumeIsolated { self?.ensureOnScreen(reason: "space+0.8") }
                }
            }
        }
    }

    deinit {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
    }

    /// Setting `stripAboveWindows`: above app windows or just above the desktop.
    func setAboveWindows(_ on: Bool) {
        let level = on ? Self.aboveWindowsLevel : Self.desktopLevel
        guard panel.level != level else { return }
        panel.level = level
    }

    func contentDidChange() {
        guard !relayoutScheduled else { return }
        relayoutScheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.relayoutScheduled = false
                self.relayout()
            }
        }
    }

    /// The panel always spans the full usable height and never resizes with its content: the
    /// strip is centred inside it and SwiftUI animates every change. Resizing the window per
    /// change made the icons jump, because the window moved at once while the content animated.
    /// The empty parts are fully transparent, so clicks there fall through to the desktop.
    ///
    /// The panel is never ordered out. Hiding it while the strip was empty (an empty Space, a
    /// full-screen Space) and ordering it back in during the next Space transition could leave
    /// it missing on the Space arrived on. An empty strip draws nothing, so staying ordered in
    /// costs nothing.
    func relayout() {
        guard let target = targetFrame() else { return }
        if panel.frame != target { panel.setFrame(target, display: true) }
        ensureOnScreen(reason: "layout")
    }

    /// Orders the panel in when it is not visible or not on the active Space, and logs that it
    /// had to (so a recurrence shows up in the log).
    func ensureOnScreen(reason: String) {
        guard hasShownOnce || !state.isEmpty else { return }
        let visible = panel.isVisible
        let onSpace = panel.isOnActiveSpace
        if visible && onSpace { return }
        if hasShownOnce {
            Log.shared.write("PANEL restored reason=\(reason) visible=\(visible) onActiveSpace=\(onSpace)")
        }
        hasShownOnce = true
        panel.orderFrontRegardless()
    }

    private var hasShownOnce = false

    /// The on-screen frame (screen coordinates, bottom-left origin) of the strip item `id` as
    /// last laid out; nil when it is not drawn. Target of the announcement fly-in (rule 24).
    func screenFrame(forItemID id: String) -> CGRect? {
        // A hidden strip draws no items; their last frames are stale.
        guard !state.isCollapsed,
              let rect = state.itemFrames[id], let window = hostingView.window else { return nil }
        // The hosting view is flipped: `convert` turns the top-left rect into window coordinates.
        return window.convertToScreen(hostingView.convert(rect, to: nil))
    }

    /// Rule 13a: where the pointer is against the strip's screen edge and its band. A pressed
    /// button (a window or a selection dragged to the edge) is no touch.
    func pointerPosition() -> (onEdge: Bool, inBand: Bool) {
        guard let screen = NSScreen.screens.first else { return (false, false) }
        let position = PeekGeometry.position(
            depth: PeekGeometry.depth(of: NSEvent.mouseLocation, from: state.edge, in: screen.frame),
            bandDepth: PeekGeometry.bandDepth(edge: state.edge, screen: screen.frame, panel: panel.frame))
        return (position.onEdge && NSEvent.pressedMouseButtons == 0, position.inBand)
    }

    private func targetFrame() -> CGRect? {
        guard let screen = NSScreen.screens.first ?? NSScreen.main else { return nil }
        return Self.panelFrame(
            contentHeight: .greatestFiniteMagnitude, iconSize: state.iconSize,
            screenFrame: screen.frame, visibleFrame: screen.visibleFrame)
    }

    static func panelFrame(contentHeight: CGFloat, iconSize: Double, screenFrame: CGRect, visibleFrame: CGRect) -> CGRect {
        let width = StripLayout.panelWidth(iconSize: iconSize)
        let height = max(1, min(contentHeight, visibleFrame.height - 16)).rounded()
        let x = (screenFrame.minX + StripLayout.screenEdgeInset).rounded()
        let y = (visibleFrame.midY - height / 2).rounded()
        return CGRect(x: x, y: y, width: width.rounded(), height: height)
    }
}

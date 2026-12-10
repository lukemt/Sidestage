// Rule 29: the board's panel. It covers the strip's screen: the dimmed rest takes the click
// that closes it, the card stands in the middle of the usable part. It is the key window
// while open, without making Sidestage the active app.

import AppKit
import SidestageCore
import SidestageSystem
import SwiftUI

/// Key (for Esc now, for the search field later) but never main, and never activating.
final class BoardPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

@MainActor
final class BoardPanelController: NSObject, NSWindowDelegate, BoardActionHandler {
    /// The panel while the board is open. A new one every time: a panel that was ordered out
    /// and kept could lose its place on all Spaces (seen after full-screen Spaces had come and
    /// gone: the window server had it on one desktop only, and it opened unseen on the others).
    /// A new window always appears on the Space being shown.
    private(set) var panel: BoardPanel?
    let state: BoardViewState
    private let hostingView: FirstMouseHostingView<BoardView>
    private let model: StripModel
    private let capture: WindowCapturing
    private let log: Log
    /// The screen the board is shown on: the strip's (the primary display).
    private let screen: () -> NSScreen?
    /// Test seams: the installed apps (read off the main thread), the running regular apps,
    /// and the request for the Screen Recording permission.
    var scanApps: @Sendable () -> [InstalledApp] = { InstalledApps.scan() }
    var runningApps: () -> [(id: AppID, name: String)] = {
        AppIdentity.eligibleAppsByPID().values.map { (AppIdentity.appID(for: $0), AppIdentity.displayName(for: $0)) }
    }
    var requestScreenRecording: () -> Void = ScreenRecordingPermission.request
    /// The installed apps as last read; read again every time the board opens.
    private var installed: [InstalledApp] = []
    private var scanTask: Task<Void, Never>?
    private var spaceObserver: NSObjectProtocol?

    init(
        model: StripModel, icons: IconProviding, capture: WindowCapturing, log: Log = .shared,
        screen: @escaping () -> NSScreen? = { NSScreen.screens.first ?? NSScreen.main }
    ) {
        self.model = model
        self.capture = capture
        self.log = log
        self.screen = screen
        state = BoardViewState(thumbnails: ThumbnailStore(capture: capture))
        hostingView = FirstMouseHostingView(rootView: BoardView(state: state, icons: icons))
        hostingView.sizingOptions = []
        super.init()
        state.handler = self
    }

    func makePanel(frame: CGRect) -> BoardPanel {
        let panel = BoardPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        // Also on a full-screen Space. It never outlives a Space switch (`close`).
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.contentView = hostingView
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.close() }
        return panel
    }

    /// Set before the panel goes: ordering it out makes it resign key, which closes too.
    private(set) var isOpen = false

    /// The strip's button: opens the board, or closes it.
    func toggle() {
        if isOpen { close() } else { show() }
    }

    func show() {
        guard !isOpen, let screen = screen() else { return }
        isOpen = true
        let frame = screen.frame
        let visible = screen.visibleFrame
        state.available = visible.size
        state.insets = EdgeInsets(
            top: frame.maxY - visible.maxY, leading: visible.minX - frame.minX,
            bottom: visible.minY - frame.minY, trailing: frame.maxX - visible.maxX)
        state.needsPermission = !capture.isPermitted
        state.titles = capture.windowTitles()
        state.board = model.makeBoard()
        updateApps()
        state.isVisible = false
        let panel = makePanel(frame: frame)
        self.panel = panel
        hostingView.frame = CGRect(origin: .zero, size: frame.size)
        hostingView.layoutSubtreeIfNeeded()
        panel.orderFrontRegardless()
        panel.makeKey()
        log.write("BOARD open spaces=\(state.board.columns.count) windows=\(windowIDs.count) permission=\(!state.needsPermission)")

        let scale = screen.backingScaleFactor
        state.thumbnails.load(
            windowIDs,
            pixels: CGSize(width: BoardLayout.thumbnail.width * scale, height: BoardLayout.thumbnail.height * scale))
        model.onSnapshotApplied = { [weak self] in self?.modelChanged() }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        // The apps on disk may have changed since the last time.
        scanTask = Task { [weak self, scanApps] in
            let apps = await Task.detached(priority: .userInitiated) { scanApps() }.value
            guard let self, !Task.isCancelled else { return }
            installed = apps
            updateApps()
        }
        // Next turn of the run loop, so the start values are on screen before they animate.
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        DispatchQueue.main.async { [state] in
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.25, bounce: 0.2)) {
                state.isVisible = true
            }
        }
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        log.write("BOARD close")
        model.onSnapshotApplied = nil
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        spaceObserver = nil
        scanTask?.cancel()
        scanTask = nil
        state.thumbnails.stop()
        panel?.orderOut(nil)
        panel?.delegate = nil
        panel?.contentView = nil
        panel = nil
        state.isVisible = false
    }

    private var windowIDs: [WindowID] {
        state.board.columns.flatMap { $0.shown + $0.hidden }.map(\.id)
    }

    /// The strip read the system again while the board is open: the board follows.
    private func modelChanged() {
        let board = model.makeBoard()
        guard board != state.board else { return }
        state.board = board
        updateApps()
        state.thumbnails.add(windowIDs)
    }

    private func updateApps() {
        let apps = BoardApp.list(
            installed: installed, running: runningApps(),
            withWindows: state.board.appsWithWindows, own: model.ownAppID)
        if apps != state.apps { state.apps = apps }
    }

    // MARK: NSWindowDelegate

    /// Another app came forward (Cmd-Tab, a click in the Dock): the board is over.
    func windowDidResignKey(_ notification: Notification) {
        close()
    }

    // MARK: BoardActionHandler

    func activate(_ window: WindowInfo) {
        close()
        model.activate(window)
    }

    func open(app: AppID) {
        close()
        log.write("BOARD open app=\(app)")
        model.launchApp(app)
    }

    func requestPermission() {
        close()
        log.write("BOARD request screen recording")
        requestScreenRecording()
    }
}

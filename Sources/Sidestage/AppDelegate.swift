import AppKit
import SwiftUI
import SidestageCore
import SidestageSystem

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var settings: SettingsStore?
    private var icons: IconCache?
    private var services: StripServices?
    private var model: StripModel?
    private var panelController: StripPanelController?
    private var settingsWindow: SettingsWindowController?
    private var board: BoardPanelController?
    private var permissionTimer: Timer?
    private var screenObserver: NSObjectProtocol?
    // Rules 19-25: statuses, the local API and the microphone detector.
    private(set) var statusCenter: StatusCenter?
    private(set) var apiRouter: APIRouter?
    private var apiServer: LocalHTTPServer?
    private var apiServerPort: Int?
    private var micSource: SystemAudioUsageSource?
    private var screenSource: SystemScreenShareSource?
    private var announcements: AnnouncementPanelController?
    // Rule 27: programs in the Helpers folders.
    private var helpers: HelperLauncher?

    override init() { super.init() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        SystemLog.handler = { Log.shared.write("SYS " + $0) }
        let log = Log.shared
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let stageReader = SystemStageReader()
        let trusted = AccessibilityPermission.isTrusted
        let stageEnabled = stageReader.isStageManagerEnabled.map { String($0) } ?? "unknown"
        log.write("LAUNCH pid=\(ProcessInfo.processInfo.processIdentifier) version=\(version) bundle=\(Bundle.main.bundleIdentifier ?? "none")")
        log.write("SYMBOLS missing=[\(PrivateAPI.missingSymbols.joined(separator: ","))]")
        log.write("STAGEMANAGER enabled=\(stageEnabled)")
        log.write("PERMISSION accessibility=\(trusted)")

        let dock = SystemDockAppsSource()
        let settings = SettingsStore(dock: dock)
        let icons = IconCache()
        self.settings = settings
        self.icons = icons

        let services = StripServices(
            inventory: SystemWindowInventory(),
            stageReader: stageReader,
            frontOrder: SystemFrontOrderSource(),
            activator: SystemWindowActivator(snapshotProvider: { [weak self] in self?.model?.snapshot }),
            expose: SystemExposeTrigger(),
            events: SystemWorkspaceEventSource(),
            dock: dock)
        self.services = services
        let statusCenter = StatusCenter(log: log)
        self.statusCenter = statusCenter
        let looks = StatusLookResolver(cache: StatusImageCache(log: log))
        let model = StripModel(
            services: services, settings: settings, icons: icons,
            statusCenter: statusCenter, looks: looks)
        self.model = model
        model.showsPermissionWarning = !trusted

        let panelController = StripPanelController(
            state: model.state, aboveWindows: settings.settings.stripAboveWindows)
        self.panelController = panelController
        settings.addObserver { [weak panelController] in
            panelController?.setAboveWindows($0.stripAboveWindows)
        }
        model.menuAnchorView = panelController.hostingView
        model.peek = EdgePeekTracker(probe: { [weak panelController] in
            panelController?.pointerPosition() ?? (false, false)
        })
        model.onContentChange = { [weak panelController] in panelController?.contentDidChange() }

        let settingsWindow = SettingsWindowController(store: settings)
        self.settingsWindow = settingsWindow
        model.openSettingsHandler = { [weak self] in self?.settingsWindow?.show() }
        // Rule 29: the board, opened from the strip.
        let board = BoardPanelController(model: model, icons: icons, capture: SystemWindowCapture())
        self.board = board
        model.openBoardHandler = { [weak board] in board?.toggle() }

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.icons?.removeAll()
                self?.model?.refresh(force: true)
            }
        }

        model.start()
        panelController.contentDidChange()

        // Rule 25: calls from the microphone.
        let micSource = SystemAudioUsageSource()
        self.micSource = micSource
        statusCenter.attach(mic: micSource, settings: settings)
        // The local API; `apiRouter.announcementPresenter` shows announcements (rule 24).
        do {
            let token = try APIToken.loadOrCreate()
            apiRouter = APIRouter(
                center: statusCenter, settings: { [weak settings] in settings?.settings ?? .default },
                token: token, log: log)
        } catch {
            log.write("API no token at \(APIToken.defaultFileURL.path): \(error)")
        }
        // Rule 24: announcements fly into the strip.
        let announcements = AnnouncementPanelController(
            statusCenter: statusCenter, state: model.state, panelController: panelController,
            icons: icons, log: log)
        self.announcements = announcements
        apiRouter?.announcementPresenter = announcements
        // Rule 28: the strip is tinted and announcements stay small while the screen is shared,
        // unless the user allows them for this share (rule 28a).
        statusCenter.onScreenShareChange = { [weak model, weak announcements, weak statusCenter] shared in
            model?.state.isScreenShared = shared
            model?.state.announcementsAllowedWhileShared = statusCenter?.announcementsAllowedWhileShared ?? false
            announcements?.screenShareChanged()
        }
        let screenSource = SystemScreenShareSource()
        self.screenSource = screenSource
        statusCenter.attach(screen: screenSource, settings: settings)
        updateAPIServer(settings.settings)
        settings.addObserver { [weak self] in self?.updateAPIServer($0) }

        let helpers = HelperLauncher()
        self.helpers = helpers
        helpers.start()

        if !trusted {
            AccessibilityPermission.requestPrompt()
            startPermissionPolling()
        }
    }

    /// Starts, restarts or stops the local API server to match `apiEnabled` and `apiPort`.
    private func updateAPIServer(_ settings: SidestageSettings) {
        let wanted = settings.apiEnabled && apiRouter != nil ? settings.effectiveAPIPort : nil
        guard wanted != apiServerPort else { return }
        apiServer?.stop()
        apiServer = nil
        apiServerPort = wanted
        guard let port = wanted, let router = apiRouter else {
            Log.shared.write("API off")
            return
        }
        let server = LocalHTTPServer(port: UInt16(port))
        server.onStateChange = { state in Log.shared.write("API server \(state)") }
        do {
            try server.start { [weak router] request in
                guard let router else { return .error(503, "shutting down") }
                return await router.handle(request)
            }
            apiServer = server
        } catch {
            Log.shared.write("API cannot listen on port \(port): \(error)")
        }
    }

    private func startPermissionPolling() {
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkPermission() }
        }
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
    }

    private func checkPermission() {
        guard AccessibilityPermission.isTrusted else { return }
        Log.shared.write("PERMISSION granted")
        model?.showsPermissionWarning = false
        model?.refresh(force: true)
        permissionTimer?.invalidate()
        permissionTimer = nil
    }

    func applicationWillTerminate(_ notification: Notification) {
        permissionTimer?.invalidate()
        helpers?.stop()
        apiServer?.stop()
        statusCenter?.detachMic()
        statusCenter?.detachScreen()
        model?.stop()
        Log.shared.write("QUIT")
        Log.shared.flush()
    }
}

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
    private var permissionTimer: Timer?
    private var screenObserver: NSObjectProtocol?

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

        let settings = SettingsStore()
        let icons = IconCache()
        self.settings = settings
        self.icons = icons

        let services = StripServices(
            inventory: SystemWindowInventory(),
            stageReader: stageReader,
            frontOrder: SystemFrontOrderSource(),
            activator: SystemWindowActivator(snapshotProvider: { [weak self] in self?.model?.snapshot }),
            expose: SystemExposeTrigger(),
            events: SystemWorkspaceEventSource())
        self.services = services
        let model = StripModel(services: services, settings: settings, icons: icons)
        self.model = model
        model.showsPermissionWarning = !trusted

        let panelController = StripPanelController(state: model.state)
        self.panelController = panelController
        model.menuAnchorView = panelController.hostingView
        model.onContentChange = { [weak panelController] in panelController?.contentDidChange() }

        let settingsWindow = SettingsWindowController(store: settings)
        self.settingsWindow = settingsWindow
        model.openSettingsHandler = { [weak self] in self?.settingsWindow?.show() }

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

        if !trusted {
            AccessibilityPermission.requestPrompt()
            startPermissionPolling()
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
        model?.stop()
        Log.shared.write("QUIT")
        Log.shared.flush()
    }
}

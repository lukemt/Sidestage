import AppKit
import SidestageCore

@MainActor
public final class SystemWorkspaceEventSource: WorkspaceEventSource {
    private let center: NotificationCenter
    private let pollInterval: TimeInterval
    private var handler: (@MainActor (WorkspaceEvent) -> Void)?
    private var observers: [NSObjectProtocol] = []
    private var timer: DispatchSourceTimer?

    public init(
        notificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
        pollInterval: TimeInterval = 1.0
    ) {
        self.center = notificationCenter
        self.pollInterval = pollInterval
    }

    public func start(_ handler: @escaping @MainActor (WorkspaceEvent) -> Void) {
        stop()
        self.handler = handler
        let names: [Notification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification,
        ]
        for name in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let appID = app.map { AppIdentity.appID(for: $0) }
                let eligible = app.map { AppIdentity.isEligible($0) } ?? false
                let name = note.name
                MainActor.assumeIsolated {
                    guard let self,
                          let event = Self.event(for: name, appID: appID, isEligible: eligible)
                    else { return }
                    self.handler?(event)
                }
            }
            observers.append(token)
        }
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(deadline: .now() + pollInterval, repeating: pollInterval, leeway: .milliseconds(100))
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.handler?(.windowsChanged) }
        }
        source.resume()
        timer = source
    }

    public func stop() {
        for token in observers { center.removeObserver(token) }
        observers.removeAll()
        timer?.cancel()
        timer = nil
        handler = nil
    }

    static func event(for name: Notification.Name, appID: AppID?, isEligible: Bool) -> WorkspaceEvent? {
        switch name {
        case NSWorkspace.didActivateApplicationNotification:
            guard isEligible, let appID else { return nil }
            return .applicationActivated(appID)
        case NSWorkspace.didLaunchApplicationNotification:
            guard isEligible, let appID else { return nil }
            return .applicationLaunched(appID)
        case NSWorkspace.didTerminateApplicationNotification:
            guard isEligible, let appID else { return nil }
            return .applicationTerminated(appID)
        case NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification:
            return .windowsChanged
        case NSWorkspace.activeSpaceDidChangeNotification:
            return .activeSpaceChanged
        default:
            return nil
        }
    }
}

import AppKit
import SidestageCore

struct MRUList: Hashable {
    private(set) var ids: [AppID]
    init() { ids = [] }

    mutating func touch(_ id: AppID) {
        ids.removeAll { $0 == id }
        ids.insert(id, at: 0)
    }

    mutating func remove(_ id: AppID) {
        ids.removeAll { $0 == id }
    }

    mutating func seed(_ new: [AppID]) {
        var present = Set(ids)
        for id in new where present.insert(id).inserted { ids.append(id) }
    }

    func ordered(keeping live: Set<AppID>) -> [AppID] {
        ids.filter { live.contains($0) }
    }
}

@MainActor
public final class SystemFrontOrderSource: FrontOrderSource {
    private var mru = MRUList()
    private let center: NotificationCenter
    private var tokens: [NSObjectProtocol] = []

    public init(notificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        center = notificationCenter
        seedInitialOrder()

        func app(_ note: Notification) -> NSRunningApplication? {
            note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        }
        tokens.append(center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let running = app(note)
            MainActor.assumeIsolated {
                guard let self, let running, AppIdentity.isEligible(running) else { return }
                self.mru.touch(AppIdentity.appID(for: running))
            }
        })
        tokens.append(center.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let running = app(note)
            MainActor.assumeIsolated {
                guard let self, let running, AppIdentity.isEligible(running) else { return }
                self.mru.seed([AppIdentity.appID(for: running)])
            }
        })
        tokens.append(center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let running = app(note)
            MainActor.assumeIsolated {
                guard let self, let running else { return }
                self.mru.remove(AppIdentity.appID(for: running))
            }
        })
    }

    deinit {
        for token in tokens { center.removeObserver(token) }
    }

    private func seedInitialOrder() {
        let eligible = AppIdentity.eligibleAppsByPID()
        if let front = NSWorkspace.shared.frontmostApplication, AppIdentity.isEligible(front) {
            mru.seed([AppIdentity.appID(for: front)])
        }
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        if let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] {
            for entry in list where (entry[kCGWindowLayer as String] as? Int) == 0 {
                guard let pid = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                      let app = eligible[pid] else { continue }
                mru.seed([AppIdentity.appID(for: app)])
            }
        }
        mru.seed(NSWorkspace.shared.runningApplications.filter { eligible[$0.processIdentifier] != nil }
            .map { AppIdentity.appID(for: $0) })
    }

    public func frontToBackAppIDs() -> [AppID] {
        let liveList = AppIdentity.eligibleAppsByPID().values.map { AppIdentity.appID(for: $0) }
        let live = Set(liveList)
        var result = mru.ordered(keeping: live)
        var present = Set(result)
        for id in liveList.sorted() where present.insert(id).inserted { result.append(id) }
        return result
    }
}

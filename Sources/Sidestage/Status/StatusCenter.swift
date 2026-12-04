// The app's statuses (rule 19) on the main actor: the `StatusBook`, one timer for the next
// expiry, and the microphone detector (rule 25).

import Foundation
import SidestageCore

@MainActor
final class StatusCenter {
    /// Runs `action` after `delay` seconds; returns a function that cancels it.
    typealias Scheduler = @MainActor (
        _ delay: TimeInterval, _ action: @escaping @MainActor () -> Void
    ) -> (@MainActor () -> Void)

    /// Rule 25: a call ends this long after the app released the microphone.
    static let micReleaseHold: TimeInterval = 2

    /// Called after the resolved statuses changed (set, clear, expiry, mic). Not called for
    /// changes that only move an expiry time (a refresh of the same status).
    var onChange: (() -> Void)?

    private(set) var book = StatusBook()
    private let now: () -> Date
    private let schedule: Scheduler
    private let log: Log?
    /// What `onChange` last reported, without expiry times.
    private var lastResolved: [AppID: AppStatus] = [:]
    private var cancelExpiryTimer: (() -> Void)?
    private var expiryTimerDate: Date?

    // Rule 25.
    private var mic: MicrophoneUsageSource?
    private var micSettings: SettingsStore?
    /// The latest reading of the microphone source, unfiltered.
    private var micHolders: Set<AppID> = []
    private var micRelease: [AppID: () -> Void] = [:]

    init(
        now: @escaping () -> Date = Date.init,
        schedule: @escaping Scheduler = StatusCenter.dispatchAfter,
        log: Log? = nil
    ) {
        self.now = now
        self.schedule = schedule
        self.log = log
    }

    /// The default scheduler: the main queue.
    static func dispatchAfter(
        _ delay: TimeInterval, _ action: @escaping @MainActor () -> Void
    ) -> (@MainActor () -> Void) {
        let item = DispatchWorkItem { MainActor.assumeIsolated { action() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay), execute: item)
        return { item.cancel() }
    }

    // MARK: Statuses

    /// Rule 19: one status per app, without expired entries.
    var resolved: [AppID: AppStatus] {
        var book = self.book
        book.prune(now: now())
        return book.resolved()
    }

    /// The status of `app` from `source`, if it has not expired.
    func status(of app: AppID, source: StatusSource) -> AppStatus? {
        guard let status = book.status(of: app, source: source), !status.isExpired(at: now())
        else { return nil }
        return status
    }

    /// Sets (or refreshes) the status of `app` from `source`.
    func set(_ status: AppStatus, for app: AppID, source: StatusSource) {
        guard !app.isEmpty else { return }
        let previous = book.status(of: app, source: source)
        book.set(status, for: app, source: source)
        if previous?.state != status.state || previous?.prominence != status.prominence {
            let ttl = status.expiresAt.map { " ttl=\(Int($0.timeIntervalSince(now()).rounded()))" } ?? ""
            log?.write(
                "STATUS set app=\(app) source=\(source.rawValue) state=\(status.state) "
                    + "prominence=\(status.prominence.rawValue)\(ttl)")
        }
        changed()
    }

    /// Removes the status of `app` from `source`. Returns true if there was one.
    @discardableResult
    func clear(app: AppID, source: StatusSource) -> Bool {
        guard book.clear(app: app, source: source) else { return false }
        log?.write("STATUS clear app=\(app) source=\(source.rawValue)")
        changed()
        return true
    }

    /// Prunes expired statuses and reports a change. The expiry timer calls it; tests call it
    /// after moving their clock.
    func expireDue() {
        expiryTimerDate = nil
        cancelExpiryTimer = nil
        let before = book
        if book.prune(now: now()) {
            for (app, sources) in before.entries {
                for source in sources.keys where book.status(of: app, source: source) == nil {
                    log?.write("STATUS expired app=\(app) source=\(source.rawValue)")
                }
            }
        }
        changed()
    }

    /// Prunes, notifies when the resolved statuses differ from the last report, and arms the
    /// timer for the next expiry.
    private func changed() {
        book.prune(now: now())
        let current = Self.withoutExpiry(book.resolved())
        if current != lastResolved {
            lastResolved = current
            onChange?()
        }
        armExpiryTimer()
    }

    private func armExpiryTimer() {
        let next = book.nextExpiry
        guard next != expiryTimerDate else { return }
        cancelExpiryTimer?()
        cancelExpiryTimer = nil
        expiryTimerDate = next
        guard let next else { return }
        cancelExpiryTimer = schedule(next.timeIntervalSince(now())) { [weak self] in
            self?.expireDue()
        }
    }

    private static func withoutExpiry(_ statuses: [AppID: AppStatus]) -> [AppID: AppStatus] {
        statuses.mapValues {
            var status = $0
            status.expiresAt = nil
            return status
        }
    }

    // MARK: Microphone (rule 25)

    /// Starts the microphone detector: apps holding the microphone, except `settings.micIgnoredApps`,
    /// get a `call` status with prominence `top` (source `mic`, no expiry), removed
    /// `micReleaseHold` seconds after they let go. Follows `detectCalls` and `micIgnoredApps` live.
    func attach(mic: MicrophoneUsageSource, settings: SettingsStore) {
        detachMic()
        self.mic = mic
        micSettings = settings
        settings.addObserver { [weak self, weak settings] _ in
            guard let self, let settings, settings === self.micSettings else { return }
            self.reconcileMic()
        }
        mic.start { [weak self] holders in
            self?.micHolders = holders
            self?.reconcileMic()
        }
    }

    /// Stops the detector and removes its statuses.
    func detachMic() {
        mic?.stop()
        mic = nil
        micSettings = nil
        micHolders = []
        reconcileMic()
    }

    /// Brings the `mic` statuses in line with the latest reading and the settings. An app that
    /// released the microphone keeps its call for the hold; an app no longer watched (setting
    /// changed, detector detached) loses it at once.
    private func reconcileMic() {
        let settings = micSettings?.settings
        let detecting = settings?.detectCalls ?? false
        let ignored = Set(settings?.micIgnoredApps ?? [])
        let calling: Set<AppID> = detecting ? micHolders.subtracting(ignored) : []
        for app in calling.sorted() {
            if let cancel = micRelease.removeValue(forKey: app) { cancel() }
            if book.status(of: app, source: .mic) == nil {
                set(AppStatus(state: "call", prominence: .top, startedAt: now()), for: app, source: .mic)
            }
        }
        let withMicStatus = book.entries.compactMap { $0.value[.mic] != nil ? $0.key : nil }
        for app in withMicStatus.sorted() where !calling.contains(app) {
            if !detecting || ignored.contains(app) {
                if let cancel = micRelease.removeValue(forKey: app) { cancel() }
                clear(app: app, source: .mic)
            } else if micRelease[app] == nil {
                micRelease[app] = schedule(Self.micReleaseHold) { [weak self] in
                    guard let self else { return }
                    self.micRelease[app] = nil
                    self.clear(app: app, source: .mic)
                }
            }
        }
    }
}

// The app's statuses (rule 19) on the main actor: the `StatusBook`, one timer for the next
// expiry, the microphone and sound detectors (rule 25) and the screen-sharing state (rule 28).

import Foundation
import SidestageCore

@MainActor
final class StatusCenter {
    /// Runs `action` after `delay` seconds; returns a function that cancels it.
    typealias Scheduler = @MainActor (
        _ delay: TimeInterval, _ action: @escaping @MainActor () -> Void
    ) -> (@MainActor () -> Void)

    /// Rule 25: a call or a sound ends this long after the app released the microphone or
    /// stopped its output.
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
    private var mic: AudioUsageSource?
    private var micSettings: SettingsStore?
    /// The latest reading of the audio source, unfiltered.
    private var audioUsage = AudioUsage()
    private var audioRelease: [StatusSource: [AppID: () -> Void]] = [:]

    // Rule 28.
    /// Whether the screen counts as shared: something records or shares it, or stopped less
    /// than `micReleaseHold` seconds ago, and `detectScreenSharing` is on.
    private(set) var isScreenShared = false
    /// Rule 28a: the user asked to see announcements during this share. Only true while
    /// `isScreenShared`; reset when the share ends, so the next share starts quiet again.
    private(set) var announcementsAllowedWhileShared = false
    /// Rule 24/28: announcements only set their mark (shared, and not allowed for this share).
    var announcementsMarkOnly: Bool { isScreenShared && !announcementsAllowedWhileShared }
    /// Called after `isScreenShared` or `announcementsAllowedWhileShared` changed, with
    /// `isScreenShared`.
    var onScreenShareChange: ((Bool) -> Void)?
    private var screen: ScreenShareSource?
    private var screenSettings: SettingsStore?
    /// The latest reading of the screen source.
    private var screenWatched = false
    private var cancelScreenRelease: (() -> Void)?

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

    // MARK: Microphone and sound (rule 25)

    /// One built-in detector: which status it gives the apps it sees.
    private struct Detector {
        var source: StatusSource
        var state: String
        var prominence: StatusProminence
    }

    private static let micDetector = Detector(source: .mic, state: "call", prominence: .top)
    private static let soundDetector = Detector(source: .sound, state: "sound", prominence: .keep)

    /// Starts the audio detectors. Apps holding the microphone get a `call` status with
    /// prominence `top` (source `mic`); apps playing sound get a `sound` status with prominence
    /// `keep` (source `sound`). Neither expires; each is removed `micReleaseHold` seconds after
    /// the app stops. `settings.micIgnoredApps` are left alone. Follows `detectCalls`,
    /// `detectSound` and `micIgnoredApps` live.
    func attach(mic: AudioUsageSource, settings: SettingsStore) {
        detachMic()
        self.mic = mic
        micSettings = settings
        settings.addObserver { [weak self, weak settings] _ in
            guard let self, let settings, settings === self.micSettings else { return }
            self.reconcileAudio()
        }
        mic.start { [weak self] usage in
            self?.audioUsage = usage
            self?.reconcileAudio()
        }
    }

    /// Stops the detectors and removes their statuses.
    func detachMic() {
        mic?.stop()
        mic = nil
        micSettings = nil
        audioUsage = AudioUsage()
        reconcileAudio()
    }

    private func reconcileAudio() {
        let settings = micSettings?.settings
        let ignored = Set(settings?.micIgnoredApps ?? [])
        reconcile(
            Self.micDetector, holders: audioUsage.input,
            detecting: settings?.detectCalls ?? false, ignored: ignored)
        reconcile(
            Self.soundDetector, holders: audioUsage.output,
            detecting: settings?.detectSound ?? false, ignored: ignored)
    }

    /// Brings one detector's statuses in line with the latest reading and the settings. An app
    /// that stopped keeps its status for the hold; an app no longer watched (setting changed,
    /// detector detached) loses it at once.
    private func reconcile(_ detector: Detector, holders: Set<AppID>, detecting: Bool, ignored: Set<AppID>) {
        let source = detector.source
        let active: Set<AppID> = detecting ? holders.subtracting(ignored) : []
        for app in active.sorted() {
            if let cancel = audioRelease[source]?.removeValue(forKey: app) { cancel() }
            if book.status(of: app, source: source) == nil {
                set(
                    AppStatus(state: detector.state, prominence: detector.prominence, startedAt: now()),
                    for: app, source: source)
            }
        }
        let withStatus = book.entries.compactMap { $0.value[source] != nil ? $0.key : nil }
        for app in withStatus.sorted() where !active.contains(app) {
            if !detecting || ignored.contains(app) {
                if let cancel = audioRelease[source]?.removeValue(forKey: app) { cancel() }
                clear(app: app, source: source)
            } else if audioRelease[source]?[app] == nil {
                audioRelease[source, default: [:]][app] = schedule(Self.micReleaseHold) { [weak self] in
                    guard let self else { return }
                    self.audioRelease[source]?[app] = nil
                    self.clear(app: app, source: source)
                }
            }
        }
    }

    // MARK: Screen sharing (rule 28)

    /// Starts following `screen`. Follows `detectScreenSharing` live.
    func attach(screen: ScreenShareSource, settings: SettingsStore) {
        detachScreen()
        self.screen = screen
        screenSettings = settings
        settings.addObserver { [weak self, weak settings] _ in
            guard let self, let settings, settings === self.screenSettings else { return }
            self.reconcileScreen()
        }
        screen.start { [weak self] watched in
            self?.screenWatched = watched
            self?.reconcileScreen()
        }
    }

    /// Stops following the screen source; the screen no longer counts as shared.
    func detachScreen() {
        screen?.stop()
        screen = nil
        screenSettings = nil
        screenWatched = false
        reconcileScreen()
    }

    /// Sharing starts at once, ends after the hold (a share that restarts, as when the app
    /// switches from a window to the whole screen, does not flicker), and ends at once when
    /// the setting is turned off.
    private func reconcileScreen() {
        let detecting = screenSettings?.settings.detectScreenSharing ?? false
        if detecting && screenWatched {
            cancelScreenRelease?()
            cancelScreenRelease = nil
            setScreenShared(true)
        } else if !detecting {
            cancelScreenRelease?()
            cancelScreenRelease = nil
            setScreenShared(false)
        } else if isScreenShared, cancelScreenRelease == nil {
            cancelScreenRelease = schedule(Self.micReleaseHold) { [weak self] in
                self?.cancelScreenRelease = nil
                self?.setScreenShared(false)
            }
        }
    }

    private func setScreenShared(_ shared: Bool) {
        guard shared != isScreenShared else { return }
        isScreenShared = shared
        if !shared { announcementsAllowedWhileShared = false }
        log?.write("SCREEN shared=\(shared)")
        onScreenShareChange?(shared)
    }

    /// Rule 28a: show announcements (or only their marks again) for the rest of this share.
    /// Ignored while the screen is not shared.
    func setAnnouncementsAllowedWhileShared(_ allowed: Bool) {
        guard isScreenShared, allowed != announcementsAllowedWhileShared else { return }
        announcementsAllowedWhileShared = allowed
        log?.write("SCREEN announcements=\(allowed ? "shown" : "mark-only")")
        onScreenShareChange?(isScreenShared)
    }
}

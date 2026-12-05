// Rule 24: announcements, one at a time. Each one marks its app (`attention`, source
// `announce`, prominence `keep`) as it appears, stays readable for its `seconds`, then shrinks
// and flies into the app's strip item, fading out as it arrives. A click on the panel dismisses
// it, takes the mark off and opens the link (else activates the app).
//
// Time and drawing sit behind seams (`Scheduler`, `AnnouncementDisplay`), so the queue and the
// timeline are tested without windows or waiting; the maths are static functions.

import AppKit
import SidestageCore
import SidestageSystem

/// What the panel shows for one announcement.
struct AnnouncementContent {
    let appID: AppID
    let appName: String
    let text: String
    let icon: NSImage
}

/// Draws the announcement panel. The controller owns the timeline: it calls these and
/// schedules the next step itself after the given duration.
@MainActor
protocol AnnouncementDisplay: AnyObject {
    /// Called when the user clicks the panel while it is showing.
    var onClick: (() -> Void)? { get set }
    /// Shows `content` (appearing animation included); returns the panel's frame on screen
    /// (bottom-left origin), or nil when there is no screen.
    func show(_ content: AnnouncementContent, reduceMotion: Bool) -> CGRect?
    /// Shrinks the panel into `rect` (screen coordinates) over `duration`, fading out in the
    /// last third. Ignores the mouse meanwhile.
    func fly(to rect: CGRect, duration: TimeInterval)
    /// Fades the panel out where it is over `duration`. Ignores the mouse meanwhile.
    func fade(duration: TimeInterval)
    /// Removes the panel at once.
    func hide()
}

@MainActor
final class AnnouncementPanelController: AnnouncementPresenting {
    typealias Scheduler = StatusCenter.Scheduler
    /// Where an announcement flies: the strip item and its frame on screen.
    typealias Target = (itemID: String, frame: CGRect)

    /// At most this many announcements wait; beyond that the oldest waiting one is dropped.
    nonisolated static let maxWaiting = 10
    static let flyDuration: TimeInterval = 0.45
    /// Fade-out in place: no target, or reduced motion.
    static let fadeDuration: TimeInterval = 0.35
    /// Fade-out after a click on the panel.
    static let clickFadeDuration: TimeInterval = 0.15
    /// The panel's vertical centre, as a fraction of the visible frame height from the bottom.
    nonisolated static let verticalPosition: CGFloat = 0.62
    /// Smallest distance between the panel and the visible frame's edges.
    nonisolated static let screenMargin: CGFloat = 16

    enum Phase: Equatable {
        case idle
        /// Readable on screen; `frame` is the panel frame `show` reported.
        case showing(Announcement, frame: CGRect?)
        /// Flying or fading out; no more clicks.
        case leaving(Announcement)
    }

    private(set) var phase: Phase = .idle
    /// Announcements waiting for the current one to finish, oldest first.
    private(set) var waiting: [Announcement] = []

    private let statusCenter: StatusCenter
    private let display: AnnouncementDisplay
    private let target: (AppID) -> Target?
    private let content: (Announcement) -> AnnouncementContent
    private let now: () -> Date
    private let schedule: Scheduler
    private let openURL: (URL) -> Void
    private let activateApp: (AppID) -> Void
    private let reduceMotion: () -> Bool
    /// Rules 24, 28, 28a: announcements only set their mark (the screen is shared and the user
    /// has not asked to see them during this share).
    private let markOnly: () -> Bool
    private let log: Log?
    private var cancelTimer: (() -> Void)?

    init(
        statusCenter: StatusCenter,
        display: AnnouncementDisplay,
        target: @escaping (AppID) -> Target?,
        content: @escaping (Announcement) -> AnnouncementContent,
        now: @escaping () -> Date = Date.init,
        schedule: @escaping Scheduler = StatusCenter.dispatchAfter,
        openURL: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
        activateApp: @escaping (AppID) -> Void = { AppIdentity.runningApplication(for: $0)?.activate() },
        reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion },
        markOnly: (() -> Bool)? = nil,
        log: Log? = nil
    ) {
        self.statusCenter = statusCenter
        self.display = display
        self.target = target
        self.content = content
        self.now = now
        self.schedule = schedule
        self.openURL = openURL
        self.activateApp = activateApp
        self.reduceMotion = reduceMotion
        self.markOnly = markOnly ?? { [weak statusCenter] in statusCenter?.announcementsMarkOnly ?? false }
        self.log = log
        display.onClick = { [weak self] in self?.click() }
    }

    /// The app's wiring: the real panel, the strip's item frames, icons and app names.
    convenience init(
        statusCenter: StatusCenter, state: StripViewState, panelController: StripPanelController,
        icons: IconProviding, log: Log? = .shared
    ) {
        self.init(
            statusCenter: statusCenter,
            display: AnnouncementOverlay(),
            target: { [weak state, weak panelController] app in
                guard let state, let panelController,
                      // On a full-screen Space the strip is not there (rule 13).
                      panelController.panel.isVisible, panelController.panel.isOnActiveSpace,
                      let id = Self.targetItemID(for: app, live: state.live, pinned: state.pinned, recent: state.recent),
                      let frame = panelController.screenFrame(forItemID: id),
                      frame.width > 0, frame.height > 0
                else { return nil }
                return (id, frame)
            },
            content: { [weak icons] announcement in
                AnnouncementContent(
                    appID: announcement.appID,
                    appName: StripModel.appName(for: announcement.appID),
                    text: announcement.text,
                    icon: icons?.icon(for: announcement.appID, size: AnnouncementLayout.iconSize)
                        ?? NSWorkspace.shared.icon(for: .applicationBundle))
            },
            log: log)
    }

    // MARK: Queue

    func present(_ announcement: Announcement) {
        let result = Self.enqueue(announcement, to: waiting, cap: Self.maxWaiting)
        waiting = result.waiting
        for dropped in result.dropped {
            log?.write("ANNOUNCE drop app=\(dropped.appID) text=\(Self.logText(dropped.text)) reason=queue-full")
        }
        if phase == .idle {
            showNext()
        } else {
            log?.write("ANNOUNCE queue app=\(announcement.appID) waiting=\(waiting.count)")
        }
    }

    /// Appends `announcement`; when more than `cap` wait, the oldest are dropped.
    nonisolated static func enqueue(
        _ announcement: Announcement, to waiting: [Announcement], cap: Int
    ) -> (waiting: [Announcement], dropped: [Announcement]) {
        var list = waiting + [announcement]
        let excess = max(0, list.count - max(cap, 0))
        let dropped = Array(list.prefix(excess))
        list.removeFirst(excess)
        return (list, dropped)
    }

    /// The next announcement to show and the rest; nil when none waits.
    nonisolated static func dequeue(_ waiting: [Announcement]) -> (next: Announcement, rest: [Announcement])? {
        guard let first = waiting.first else { return nil }
        return (first, Array(waiting.dropFirst()))
    }

    // MARK: Timeline

    private func showNext() {
        while phase == .idle, let next = Self.dequeue(waiting) {
            let announcement = next.next
            waiting = next.rest
            // The mark first: an app without windows then gets a status item to fly to (rule 22).
            statusCenter.set(
                AppStatus(
                    state: "attention", prominence: .keep, open: announcement.open?.absoluteString,
                    startedAt: now()),
                for: announcement.appID, source: .announce)
            // Rule 28: while the screen is shared the mark is all there is; nobody reads the text
            // (unless the user allowed announcements for this share, rule 28a).
            if markOnly() {
                log?.write("ANNOUNCE mark-only app=\(announcement.appID) reason=screen-shared waiting=\(waiting.count)")
                continue
            }
            show(announcement)
        }
    }

    private func show(_ announcement: Announcement) {
        let frame = display.show(content(announcement), reduceMotion: reduceMotion())
        phase = .showing(announcement, frame: frame)
        log?.write(
            "ANNOUNCE show app=\(announcement.appID) seconds=\(Self.format(announcement.seconds)) "
                + "waiting=\(waiting.count) frame=\(frame.map(Self.format) ?? "none") text=\(Self.logText(announcement.text))")
        cancelTimer = schedule(announcement.seconds) { [weak self] in self?.leave() }
    }

    /// Time is up: fly into the app's item, or fade out in place when there is none.
    private func leave() {
        guard case .showing(let announcement, let frame) = phase else { return }
        cancelTimer = nil
        phase = .leaving(announcement)
        let app = announcement.appID
        // Looked up now, not at show time: the strip has relaid out since the mark was set.
        let reduce = reduceMotion()
        if !reduce, let frame, let target = target(app) {
            let rect = Self.flyTarget(panelFrame: frame, itemRect: target.frame)
            log?.write(
                "ANNOUNCE fly app=\(app) item=\(target.itemID) itemRect=\(Self.format(target.frame)) to=\(Self.format(rect))")
            display.fly(to: rect, duration: Self.flyDuration)
            cancelTimer = schedule(Self.flyDuration) { [weak self] in self?.finish() }
        } else {
            log?.write("ANNOUNCE fade app=\(app) reason=\(reduce ? "reduce-motion" : "no-target")")
            display.fade(duration: Self.fadeDuration)
            cancelTimer = schedule(Self.fadeDuration) { [weak self] in self?.finish() }
        }
    }

    /// Rule 28: the screen is shared from now on (or announcements were turned back to marks
    /// only during a share, rule 28a). The panel on screen goes at once (its mark stays); the
    /// waiting ones then only set their marks. Otherwise nothing changes.
    func screenShareChanged() {
        guard markOnly(), case .showing(let announcement, _) = phase else { return }
        cancelTimer?()
        cancelTimer = nil
        phase = .leaving(announcement)
        log?.write("ANNOUNCE fade app=\(announcement.appID) reason=screen-shared")
        display.fade(duration: Self.clickFadeDuration)
        cancelTimer = schedule(Self.clickFadeDuration) { [weak self] in self?.finish() }
    }

    private func finish() {
        cancelTimer = nil
        display.hide()
        phase = .idle
        showNext()
    }

    /// A click on the panel: dismiss, take the mark off, open the link or the app.
    private func click() {
        guard case .showing(let announcement, _) = phase else { return }
        cancelTimer?()
        cancelTimer = nil
        phase = .leaving(announcement)
        let app = announcement.appID
        display.fade(duration: Self.clickFadeDuration)
        statusCenter.clear(app: app, source: .announce)
        if let link = announcement.open {
            log?.write("ANNOUNCE click app=\(app) -> open \(link.absoluteString)")
            openURL(link)
        } else {
            log?.write("ANNOUNCE click app=\(app) -> activate")
            activateApp(app)
        }
        cancelTimer = schedule(Self.clickFadeDuration) { [weak self] in self?.finish() }
    }

    // MARK: Pure pieces

    /// The strip item an announcement for `app` flies to: the first item (live, pinned, recent)
    /// holding the app, or its status item.
    nonisolated static func targetItemID(
        for app: AppID, live: [StripItemViewModel], pinned: [StripItemViewModel], recent: [StripItemViewModel]
    ) -> String? {
        // An app can have an item on several desktops (rule 9): the live one, else the one on
        // the current desktop (no desktop badge), else the first.
        let matches = (live + pinned + recent).filter { $0.key.appIDs.contains(app) || $0.id == "status:" + app }
        return (matches.first { $0.isLive } ?? matches.first { $0.elsewhereBadge == nil } ?? matches.first)?.id
    }

    /// The panel frame for content of `contentSize`: centred horizontally, its centre at
    /// `verticalPosition` of the visible frame's height, kept inside the visible frame.
    nonisolated static func panelFrame(contentSize: CGSize, visibleFrame: CGRect) -> CGRect {
        let width = min(contentSize.width, visibleFrame.width - 2 * screenMargin).rounded()
        let height = min(contentSize.height, visibleFrame.height - 2 * screenMargin).rounded()
        let x = (visibleFrame.midX - width / 2).rounded()
        var y = (visibleFrame.minY + visibleFrame.height * verticalPosition - height / 2).rounded()
        y = min(y, visibleFrame.maxY - screenMargin - height)
        y = max(y, visibleFrame.minY + screenMargin)
        return CGRect(x: x, y: y, width: max(width, 1), height: max(height, 1))
    }

    /// Where the flying panel ends: its own aspect ratio, as large as fits into the item,
    /// centred on the item.
    nonisolated static func flyTarget(panelFrame: CGRect, itemRect: CGRect) -> CGRect {
        guard panelFrame.width > 0, panelFrame.height > 0 else {
            return CGRect(x: itemRect.midX, y: itemRect.midY, width: 0, height: 0)
        }
        let scale = min(itemRect.width / panelFrame.width, itemRect.height / panelFrame.height)
        let size = CGSize(width: panelFrame.width * scale, height: panelFrame.height * scale)
        return CGRect(
            x: itemRect.midX - size.width / 2, y: itemRect.midY - size.height / 2,
            width: size.width, height: size.height)
    }

    /// The text as the log shows it: one line, at most 60 characters, quoted.
    nonisolated static func logText(_ text: String) -> String {
        let line = text.components(separatedBy: .newlines).joined(separator: " ")
        let short = line.count > 60 ? String(line.prefix(59)) + "…" : line
        return "\"" + short + "\""
    }

    private nonisolated static func format(_ value: TimeInterval) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    private nonisolated static func format(_ rect: CGRect) -> String {
        "(\(Int(rect.minX.rounded())),\(Int(rect.minY.rounded())),\(Int(rect.width.rounded())),\(Int(rect.height.rounded())))"
    }
}

import AppKit
import Foundation
import SidestageCore
import Testing

@testable import Sidestage

/// Records what the controller asks the panel to do.
@MainActor
private final class FakeDisplay: AnnouncementDisplay {
    enum Call: Equatable {
        case show(app: AppID, text: String)
        case fly(to: CGRect, duration: TimeInterval)
        case fade(duration: TimeInterval)
        case hide
    }

    var onClick: (() -> Void)?
    var calls: [Call] = []
    var frame: CGRect? = CGRect(x: 400, y: 600, width: 600, height: 100)

    func show(_ content: AnnouncementContent, reduceMotion: Bool) -> CGRect? {
        calls.append(.show(app: content.appID, text: content.text))
        return frame
    }

    func fly(to rect: CGRect, duration: TimeInterval) { calls.append(.fly(to: rect, duration: duration)) }
    func fade(duration: TimeInterval) { calls.append(.fade(duration: duration)) }
    func hide() { calls.append(.hide) }

    var shown: [String] {
        calls.compactMap { if case .show(_, let text) = $0 { text } else { nil } }
    }
}

@MainActor
@Suite("Announcements")
struct AnnouncementTests {
    @MainActor private final class Rig {
        let clock = ManualClock()
        let center: StatusCenter
        let display = FakeDisplay()
        var targets: [AppID: AnnouncementPanelController.Target] = [:]
        var opened: [URL] = []
        var activated: [AppID] = []
        var reduceMotion = false
        var screenShared = false
        var controller: AnnouncementPanelController!
        /// With `useCenter`: the screen source the status center follows (rules 28, 28a).
        let screen = FakeScreen()
        private var settings: SettingsStore?

        /// `useCenter`: whether announcements are marks only is the status center's answer, as in
        /// the app, and its share changes reach the controller; else `screenShared` decides.
        init(useCenter: Bool = false) {
            center = clock.makeCenter()
            controller = AnnouncementPanelController(
                statusCenter: center, display: display,
                target: { [unowned self] in self.targets[$0] },
                content: { AnnouncementContent(appID: $0.appID, appName: "App", text: $0.text, icon: NSImage()) },
                now: { [unowned self] in self.clock.now },
                schedule: { [unowned self] in self.clock.schedule($0, $1) },
                openURL: { [unowned self] in self.opened.append($0) },
                activateApp: { [unowned self] in self.activated.append($0) },
                reduceMotion: { [unowned self] in self.reduceMotion },
                markOnly: useCenter ? nil : { [unowned self] in self.screenShared })
            if useCenter {
                let dir = temporaryDirectory()
                let settings = SettingsStore(
                    fileURL: dir.appendingPathComponent("settings.json"),
                    log: Log(fileURL: dir.appendingPathComponent("log.txt")))
                self.settings = settings
                center.attach(screen: screen, settings: settings)
                center.onScreenShareChange = { [unowned self] _ in self.controller.screenShareChanged() }
            }
        }

        func announce(_ app: AppID, _ text: String, seconds: TimeInterval = 5, open: String? = nil) {
            controller.present(Announcement(appID: app, text: text, seconds: seconds, open: open.flatMap(URL.init(string:))))
        }

        func click() { display.onClick?() }
    }

    private static let item = CGRect(x: 10, y: 400, width: 48, height: 56)

    @Test func showsOneAtATimeInOrder() {
        let rig = Rig()
        rig.announce("a", "first", seconds: 5)
        rig.announce("b", "second", seconds: 3)
        rig.announce("c", "third", seconds: 2)
        #expect(rig.display.shown == ["first"])
        #expect(rig.controller.waiting.map(\.text) == ["second", "third"])

        rig.clock.advance(4.9)
        #expect(rig.display.shown == ["first"])
        rig.clock.advance(0.1)
        // No target: it fades out in place, and only then the next one shows.
        #expect(rig.display.calls.last == .fade(duration: AnnouncementPanelController.fadeDuration))
        #expect(rig.display.shown == ["first"])
        rig.clock.advance(AnnouncementPanelController.fadeDuration)
        #expect(rig.display.shown == ["first", "second"])
        // (The clock schedules from its new time, so each step is advanced on its own.)
        rig.clock.advance(3)
        rig.clock.advance(AnnouncementPanelController.fadeDuration)
        #expect(rig.display.shown == ["first", "second", "third"])
        rig.clock.advance(2)
        rig.clock.advance(AnnouncementPanelController.fadeDuration)
        #expect(rig.controller.phase == .idle)
        #expect(rig.controller.waiting.isEmpty)
        #expect(rig.display.calls.filter { $0 == .hide }.count == 3)
        #expect(rig.clock.pendingCount == 0)
    }

    @Test func setsTheMarkAsItAppears() {
        let rig = Rig()
        rig.announce("a", "hello", open: "myapp://thread/1")
        let mark = rig.center.status(of: "a", source: .announce)
        #expect(mark?.state == "attention")
        #expect(mark?.prominence == .keep)
        #expect(mark?.open == "myapp://thread/1")
        #expect(mark?.startedAt == rig.clock.now)
        #expect(mark?.expiresAt == nil)
        // The mark stays after the announcement has gone, until the item is clicked.
        rig.clock.advance(60)
        #expect(rig.center.status(of: "a", source: .announce) != nil)
    }

    @Test func fliesToTheItemAfterItsSeconds() {
        let rig = Rig()
        rig.announce("a", "hello", seconds: 4)
        // The item appears only after the mark was set: looked up at fly time.
        rig.targets["a"] = ("app:a", Self.item)
        rig.clock.advance(3.9)
        #expect(!rig.display.calls.contains { if case .fly = $0 { true } else { false } })
        rig.clock.advance(0.1)
        let expected = AnnouncementPanelController.flyTarget(panelFrame: rig.display.frame!, itemRect: Self.item)
        #expect(rig.display.calls.last == .fly(to: expected, duration: AnnouncementPanelController.flyDuration))
        #expect(rig.controller.phase == .leaving(Announcement(appID: "a", text: "hello", seconds: 4, open: nil)))
        // No clicks while it flies.
        rig.click()
        #expect(rig.center.status(of: "a", source: .announce) != nil)
        rig.clock.advance(AnnouncementPanelController.flyDuration)
        #expect(rig.display.calls.last == .hide)
        #expect(rig.controller.phase == .idle)
    }

    @Test func reducedMotionFadesInsteadOfFlying() {
        let rig = Rig()
        rig.reduceMotion = true
        rig.targets["a"] = ("app:a", Self.item)
        rig.announce("a", "hello", seconds: 2)
        rig.clock.advance(2)
        #expect(rig.display.calls.last == .fade(duration: AnnouncementPanelController.fadeDuration))
    }

    @Test func noScreenFrameFadesInPlace() {
        let rig = Rig()
        rig.display.frame = nil
        rig.targets["a"] = ("app:a", Self.item)
        rig.announce("a", "hello", seconds: 2)
        rig.clock.advance(2)
        #expect(rig.display.calls.last == .fade(duration: AnnouncementPanelController.fadeDuration))
    }

    @Test func clickClearsTheMarkOpensTheLinkAndMovesOn() {
        let rig = Rig()
        rig.announce("a", "first", seconds: 10, open: "https://example.com/a")
        rig.announce("b", "second", seconds: 10)
        rig.clock.advance(1)
        rig.click()
        #expect(rig.center.status(of: "a", source: .announce) == nil)
        #expect(rig.opened == [URL(string: "https://example.com/a")!])
        #expect(rig.activated.isEmpty)
        #expect(rig.display.calls.last == .fade(duration: AnnouncementPanelController.clickFadeDuration))
        // A second click during the fade does nothing.
        rig.click()
        #expect(rig.opened.count == 1)
        rig.clock.advance(AnnouncementPanelController.clickFadeDuration)
        #expect(rig.display.shown == ["first", "second"])
        // The first one's timer is gone: nothing flies or fades at its old time.
        rig.clock.advance(9)
        #expect(rig.display.calls.last == .show(app: "b", text: "second"))

        // Without a link the click activates the app.
        rig.click()
        #expect(rig.activated == ["b"])
        #expect(rig.opened.count == 1)
        #expect(rig.center.status(of: "b", source: .announce) == nil)
    }

    @Test func whileTheScreenIsSharedOnlyTheMarkIsSet() {
        let rig = Rig()
        rig.screenShared = true
        rig.announce("A", "secret", open: "https://example.com/a")
        rig.announce("B", "more")
        #expect(rig.display.calls.isEmpty)
        #expect(rig.controller.phase == .idle)
        #expect(rig.controller.waiting.isEmpty)
        #expect(rig.center.status(of: "A", source: .announce)?.state == "attention")
        #expect(rig.center.status(of: "A", source: .announce)?.open == "https://example.com/a")
        #expect(rig.center.status(of: "B", source: .announce) != nil)
        // Sharing over: the next one shows as usual.
        rig.screenShared = false
        rig.controller.screenShareChanged()
        rig.announce("C", "hello")
        #expect(rig.display.shown == ["hello"])
    }

    @Test func thePanelGoesWhenSharingStartsAndTheWaitingOnesOnlyMark() {
        let rig = Rig()
        rig.announce("A", "first")
        rig.announce("B", "second")
        #expect(rig.display.shown == ["first"])
        rig.screenShared = true
        rig.controller.screenShareChanged()
        #expect(rig.display.calls.last == .fade(duration: AnnouncementPanelController.clickFadeDuration))
        rig.clock.advance(AnnouncementPanelController.clickFadeDuration + 0.01)
        #expect(rig.display.calls.last == .hide)
        #expect(rig.display.shown == ["first"])
        #expect(rig.controller.phase == .idle)
        #expect(rig.center.status(of: "A", source: .announce) != nil)
        #expect(rig.center.status(of: "B", source: .announce) != nil)
        // The timer of the faded panel is gone.
        rig.clock.advance(10)
        #expect(rig.display.shown == ["first"])
    }

    /// Rule 28a: allowed for this share, announcements show although the screen is shared;
    /// back to marks only, the panel on screen goes.
    @Test func allowedDuringTheShareTheyShowAndTurningItOffFadesThePanel() {
        let rig = Rig(useCenter: true)
        rig.screen.emit(true)
        rig.announce("A", "quiet")
        #expect(rig.display.shown.isEmpty)
        rig.center.setAnnouncementsAllowedWhileShared(true)
        rig.announce("B", "loud")
        #expect(rig.display.shown == ["loud"])
        rig.center.setAnnouncementsAllowedWhileShared(false)
        #expect(rig.display.calls.last == .fade(duration: AnnouncementPanelController.clickFadeDuration))
        rig.clock.advance(AnnouncementPanelController.clickFadeDuration + 0.01)
        rig.announce("C", "quiet again")
        #expect(rig.display.shown == ["loud"])
        #expect(rig.center.status(of: "C", source: .announce) != nil)
    }

    @Test func queueIsCapped() {
        let rig = Rig()
        rig.announce("a", "showing")
        for index in 0..<12 { rig.announce("q", "waiting \(index)") }
        #expect(rig.controller.waiting.count == AnnouncementPanelController.maxWaiting)
        #expect(rig.controller.waiting.first?.text == "waiting 2")
        #expect(rig.controller.waiting.last?.text == "waiting 11")
        #expect(rig.display.shown == ["showing"])
    }

    @Test func queueTransitions() {
        func make(_ text: String) -> Announcement { Announcement(appID: "a", text: text, seconds: 1, open: nil) }
        let full = (0..<3).map { make("\($0)") }
        let added = AnnouncementPanelController.enqueue(make("new"), to: full, cap: 3)
        #expect(added.waiting.map(\.text) == ["1", "2", "new"])
        #expect(added.dropped.map(\.text) == ["0"])
        let room = AnnouncementPanelController.enqueue(make("new"), to: [make("0")], cap: 3)
        #expect(room.waiting.map(\.text) == ["0", "new"])
        #expect(room.dropped.isEmpty)
        #expect(AnnouncementPanelController.dequeue([]) == nil)
        let next = AnnouncementPanelController.dequeue(full)
        #expect(next?.next.text == "0")
        #expect(next?.rest.map(\.text) == ["1", "2"])
    }

    @Test func panelFrameIsCentredInTheUpperMiddle() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 870)
        let frame = AnnouncementPanelController.panelFrame(
            contentSize: CGSize(width: 400, height: 100), visibleFrame: visible)
        #expect(frame == CGRect(x: 520, y: 489, width: 400, height: 100))
        #expect(abs(frame.midY - 870 * 0.62) <= 1)
        // On a second screen with an offset origin.
        let offset = AnnouncementPanelController.panelFrame(
            contentSize: CGSize(width: 400, height: 100),
            visibleFrame: CGRect(x: 1440, y: 100, width: 1000, height: 500))
        #expect(offset == CGRect(x: 1740, y: 360, width: 400, height: 100))
        // Too tall content stays inside the visible frame.
        let tall = AnnouncementPanelController.panelFrame(
            contentSize: CGSize(width: 400, height: 480), visibleFrame: CGRect(x: 0, y: 0, width: 1000, height: 500))
        #expect(tall.maxY <= 500 - AnnouncementPanelController.screenMargin)
        #expect(tall.minY >= AnnouncementPanelController.screenMargin)
    }

    @Test func flyTargetKeepsTheAspectAndCentresOnTheItem() {
        let target = AnnouncementPanelController.flyTarget(
            panelFrame: CGRect(x: 400, y: 600, width: 600, height: 100),
            itemRect: CGRect(x: 10, y: 400, width: 48, height: 56))
        #expect(abs(target.midX - 34) < 0.001)
        #expect(abs(target.midY - 428) < 0.001)
        #expect(abs(target.width - 48) < 0.001)
        #expect(abs(target.height - 8) < 0.001)
        let tall = AnnouncementPanelController.flyTarget(
            panelFrame: CGRect(x: 0, y: 0, width: 100, height: 200),
            itemRect: CGRect(x: 0, y: 0, width: 50, height: 50))
        #expect(tall == CGRect(x: 12.5, y: 0, width: 25, height: 50))
    }

    @Test func targetItemIsTheFirstHoldingTheApp() {
        func item(_ id: String, _ apps: [AppID]) -> StripItemViewModel {
            StripItemViewModel(
                id: id, key: ItemKey(appIDs: apps), icons: [NSImage()], appNames: apps,
                isActive: false, hasMultiWindowLook: false, isPinned: false, canMoveUp: false,
                canMoveDown: false)
        }
        let live = [item("status:x", ["x"])]
        let pinned = [item("app:a+b", ["a", "b"])]
        let recent = [item("app:b", ["b"]), item("app:c", ["c"])]
        let find = { AnnouncementPanelController.targetItemID(for: $0, live: live, pinned: pinned, recent: recent) }
        #expect(find("x") == "status:x")
        #expect(find("b") == "app:a+b")
        #expect(find("c") == "app:c")
        #expect(find("z") == nil)
    }

    @Test func logTextIsOneShortLine() {
        #expect(AnnouncementPanelController.logText("hi\nthere") == "\"hi there\"")
        let long = AnnouncementPanelController.logText(String(repeating: "x", count: 100))
        #expect(long.count == 62)
        #expect(long.hasSuffix("…\""))
    }

    @Test func panelConfiguration() {
        let overlay = AnnouncementOverlay()
        let panel = overlay.panel
        #expect(panel.level == .statusBar)
        #expect(panel.collectionBehavior == [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle])
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.styleMask.contains(.borderless))
        #expect(panel.canBecomeKey == false)
        #expect(panel.canBecomeMain == false)
        #expect(panel.hidesOnDeactivate == false)
        #expect(panel.isOpaque == false)
        #expect(panel.backgroundColor == .clear)
        #expect(panel.hasShadow == false)
        #expect(panel.isVisible == false)
        #expect(panel.ignoresMouseEvents == true)
        #expect(overlay.hostingView.acceptsFirstMouse(for: nil) == true)
        let click = overlay.clickPanel
        #expect(click.level == .statusBar)
        #expect(click.canBecomeKey == false)
        #expect(click.isVisible == false)
        #expect(click.contentView?.acceptsFirstMouse(for: nil) == true)
    }

    /// The screen-sized panel never takes the mouse (it swallowed clicks all over the screen);
    /// only the card-sized panel does, while the card is up.
    @Test func onlyTheCardTakesClicks() throws {
        let overlay = AnnouncementOverlay()
        let content = AnnouncementContent(
            appID: "a", appName: "App", text: "Hi", icon: NSImage(size: NSSize(width: 56, height: 56)))
        let frame = try #require(overlay.show(content, reduceMotion: true))
        #expect(overlay.panel.ignoresMouseEvents == true)
        #expect(overlay.clickPanel.isVisible == true)
        #expect(overlay.clickPanel.frame == frame)
        #expect(overlay.clickPanel.frame.width < overlay.panel.frame.width)
        overlay.fade(duration: 0.1)
        #expect(overlay.clickPanel.isVisible == false)
        _ = overlay.show(content, reduceMotion: true)
        overlay.fly(to: CGRect(x: 0, y: 0, width: 10, height: 10), duration: 0.1)
        #expect(overlay.clickPanel.isVisible == false)
        _ = overlay.show(content, reduceMotion: true)
        overlay.hide()
        #expect(overlay.clickPanel.isVisible == false)
        #expect(overlay.panel.isVisible == false)
    }

    @Test func cardWrapsLongTextAtItsMaximumWidth() {
        func size(_ text: String) -> CGSize {
            AnnouncementOverlay.measure(AnnouncementContent(
                appID: "a", appName: "App", text: text, icon: NSImage(size: NSSize(width: 56, height: 56))))
        }
        let short = size("Hi")
        let long = size(String(repeating: "Do a little exercise. ", count: 12))
        #expect(short.width < long.width)
        #expect(long.width <= AnnouncementLayout.maxCardWidth)
        #expect(long.height > short.height)
        // At most six lines: endless text stops growing.
        let endless = size(String(repeating: "Do a little exercise. ", count: 80))
        #expect(endless.height < 400)
    }
}

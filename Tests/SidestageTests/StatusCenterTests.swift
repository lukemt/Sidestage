import Foundation
import SidestageCore
import Testing

@testable import Sidestage

@MainActor
@Suite("StatusCenter")
struct StatusCenterTests {
    private func status(_ state: String, _ prominence: StatusProminence = .normal, at clock: ManualClock, ttl: Double? = 30) -> AppStatus {
        AppStatus(
            state: state, prominence: prominence, startedAt: clock.now,
            expiresAt: ttl.map { clock.now.addingTimeInterval($0) })
    }

    @Test func notifiesOnlyWhenTheResolvedStatusesChange() {
        let clock = ManualClock()
        let center = clock.makeCenter()
        var changes = 0
        center.onChange = { changes += 1 }
        center.set(status("working", at: clock), for: "A", source: .api)
        #expect(changes == 1)
        // A refresh only moves the expiry: no redraw.
        clock.now = clock.now.addingTimeInterval(5)
        center.set(status("working", at: clock), for: "A", source: .api)
        #expect(changes == 1)
        center.set(status("idle", at: clock), for: "A", source: .api)
        #expect(changes == 2)
        // A lower source under the api status changes the prominence only when higher.
        center.set(status("call", .top, at: clock, ttl: nil), for: "A", source: .mic)
        #expect(changes == 3)
        #expect(center.resolved["A"]?.state == "idle")
        #expect(center.resolved["A"]?.prominence == .top)
        #expect(!center.clear(app: "B", source: .api))
        #expect(changes == 3)
        #expect(center.clear(app: "A", source: .api))
        #expect(changes == 4)
        #expect(center.resolved["A"]?.state == "call")
    }

    @Test func statusesExpireOnTheirTimer() {
        let clock = ManualClock()
        let center = clock.makeCenter()
        var changes = 0
        center.onChange = { changes += 1 }
        center.set(status("a", at: clock, ttl: 10), for: "A", source: .api)
        center.set(status("b", at: clock, ttl: 20), for: "B", source: .api)
        #expect(changes == 2)
        #expect(clock.pendingCount == 1)
        clock.advance(9.9)
        #expect(Set(center.resolved.keys) == ["A", "B"])
        clock.advance(0.2)
        #expect(Set(center.resolved.keys) == ["B"])
        #expect(changes == 3)
        // Refreshed in time: the timer moves with it.
        clock.advance(5)
        center.set(status("b", at: clock, ttl: 20), for: "B", source: .api)
        clock.advance(10)
        #expect(Set(center.resolved.keys) == ["B"])
        clock.advance(10.1)
        #expect(center.resolved.isEmpty)
        #expect(changes == 4)
        #expect(clock.pendingCount == 0)
    }

    @Test func resolvedNeverShowsAnExpiredStatusEvenBeforeTheTimer() {
        let clock = ManualClock()
        let center = clock.makeCenter()
        center.set(status("a", at: clock, ttl: 1), for: "A", source: .api)
        clock.now = clock.now.addingTimeInterval(2)
        #expect(center.resolved.isEmpty)
        #expect(center.status(of: "A", source: .api) == nil)
    }

    @Test func realTimerExpires() async {
        let center = StatusCenter()
        var changes = 0
        center.onChange = { changes += 1 }
        center.set(AppStatus(state: "a", startedAt: Date(), expiresAt: Date().addingTimeInterval(0.05)), for: "A", source: .api)
        #expect(await waitUntil { changes == 2 })
        #expect(center.resolved.isEmpty)
    }

    private func micRig(micIgnoredApps: [AppID] = ["com.apple.Safari"]) -> (ManualClock, StatusCenter, FakeMicrophone, SettingsStore) {
        let clock = ManualClock()
        let center = clock.makeCenter()
        let dir = temporaryDirectory()
        let settings = SettingsStore(
            fileURL: dir.appendingPathComponent("settings.json"),
            log: Log(fileURL: dir.appendingPathComponent("log.txt")))
        settings.settings.micIgnoredApps = micIgnoredApps
        let mic = FakeMicrophone()
        center.attach(mic: mic, settings: settings)
        return (clock, center, mic, settings)
    }

    @Test func micIgnoredAppsHoldingTheMicAreInACallUntilTwoSecondsAfterRelease() {
        let (clock, center, mic, _) = micRig()
        mic.emit(["com.hnc.Discord", "com.apple.Safari"])
        let call = center.status(of: "com.hnc.Discord", source: .mic)
        #expect(call?.state == "call")
        #expect(call?.prominence == .top)
        #expect(call?.expiresAt == nil)
        #expect(center.resolved["com.apple.Safari"] == nil)

        mic.emit([])
        clock.advance(1.9)
        #expect(center.resolved["com.hnc.Discord"] != nil)
        // Re-acquired within the hold: the call goes on, with its original start.
        mic.emit(["com.hnc.Discord"])
        clock.advance(5)
        #expect(center.resolved["com.hnc.Discord"]?.startedAt == call?.startedAt)
        mic.emit([])
        clock.advance(1.9)
        #expect(center.resolved["com.hnc.Discord"] != nil)
        clock.advance(0.2)
        #expect(center.resolved["com.hnc.Discord"] == nil)
    }

    @Test func detectCallsOffRemovesCallsAndIgnoresTheMic() {
        let (clock, center, mic, settings) = micRig()
        mic.emit(["com.hnc.Discord"])
        #expect(center.resolved["com.hnc.Discord"] != nil)
        settings.settings.detectCalls = false
        #expect(center.resolved["com.hnc.Discord"] == nil)
        mic.emit(["com.hnc.Discord", "com.x"])
        clock.advance(3)
        #expect(center.resolved.isEmpty)
        settings.settings.detectCalls = true
        #expect(center.resolved["com.hnc.Discord"]?.state == "call")
    }

    @Test func micIgnoredAppsFollowTheSetting() {
        let (_, center, mic, settings) = micRig(micIgnoredApps: [])
        mic.emit(["us.zoom.xos"])
        #expect(center.resolved["us.zoom.xos"]?.state == "call")
        settings.settings.micIgnoredApps = ["us.zoom.xos"]
        #expect(center.resolved.isEmpty)
        settings.settings.micIgnoredApps = []
        #expect(center.resolved["us.zoom.xos"]?.state == "call")
    }

    @Test func detachStopsTheSourceAndEndsCalls() {
        let (_, center, mic, _) = micRig()
        mic.emit(["com.hnc.Discord"])
        center.detachMic()
        #expect(mic.stops >= 1)
        #expect(center.resolved.isEmpty)
    }

    @Test func micStatusYieldsToAnAPIStatusButKeepsTop() {
        let (clock, center, mic, _) = micRig()
        mic.emit(["com.hnc.Discord"])
        center.set(status("call", .normal, at: clock), for: "com.hnc.Discord", source: .api)
        var api = status("call", at: clock)
        api.flags = ["mic-off"]
        center.set(api, for: "com.hnc.Discord", source: .api)
        #expect(center.resolved["com.hnc.Discord"]?.flags == ["mic-off"])
        #expect(center.resolved["com.hnc.Discord"]?.prominence == .top)
    }

    @Test func appsPlayingSoundGetAKeepStatusUntilTwoSecondsAfterTheyStop() {
        let (clock, center, mic, _) = micRig()
        mic.emit([], output: ["com.spotify.client", "com.apple.Safari"])
        let sound = center.status(of: "com.spotify.client", source: .sound)
        #expect(sound?.state == "sound")
        #expect(sound?.prominence == .keep)
        #expect(sound?.expiresAt == nil)
        // The ignore list holds for sound too.
        #expect(center.resolved["com.apple.Safari"] == nil)

        mic.emit([])
        clock.advance(1.9)
        #expect(center.resolved["com.spotify.client"] != nil)
        mic.emit([], output: ["com.spotify.client"])
        clock.advance(5)
        #expect(center.resolved["com.spotify.client"]?.startedAt == sound?.startedAt)
        mic.emit([])
        clock.advance(2.1)
        #expect(center.resolved["com.spotify.client"] == nil)
    }

    @Test func aCallWinsOverSoundAndEachEndsOnItsOwn() {
        let (clock, center, mic, _) = micRig()
        mic.emit(["com.hnc.Discord"], output: ["com.hnc.Discord"])
        #expect(center.resolved["com.hnc.Discord"]?.state == "call")
        #expect(center.resolved["com.hnc.Discord"]?.prominence == .top)
        mic.emit([], output: ["com.hnc.Discord"])
        clock.advance(2.1)
        #expect(center.resolved["com.hnc.Discord"]?.state == "sound")
        #expect(center.resolved["com.hnc.Discord"]?.prominence == .keep)
    }

    @Test func detectSoundOffRemovesSoundButNotCalls() {
        let (_, center, mic, settings) = micRig()
        mic.emit(["com.hnc.Discord"], output: ["com.spotify.client"])
        settings.settings.detectSound = false
        #expect(center.resolved["com.spotify.client"] == nil)
        #expect(center.resolved["com.hnc.Discord"]?.state == "call")
        settings.settings.detectSound = true
        #expect(center.resolved["com.spotify.client"]?.state == "sound")
    }

    private func screenRig() -> (ManualClock, StatusCenter, FakeScreen, SettingsStore) {
        let clock = ManualClock()
        let center = clock.makeCenter()
        let dir = temporaryDirectory()
        let settings = SettingsStore(
            fileURL: dir.appendingPathComponent("settings.json"),
            log: Log(fileURL: dir.appendingPathComponent("log.txt")))
        let screen = FakeScreen()
        center.attach(screen: screen, settings: settings)
        return (clock, center, screen, settings)
    }

    @Test func theScreenIsSharedAtOnceAndUntilTwoSecondsAfterItStops() {
        let (clock, center, screen, _) = screenRig()
        var changes: [Bool] = []
        center.onScreenShareChange = { changes.append($0) }
        #expect(!center.isScreenShared)
        screen.emit(true)
        #expect(center.isScreenShared)
        #expect(changes == [true])
        // A share that restarts within the hold goes on without a gap.
        screen.emit(false)
        clock.advance(1.9)
        screen.emit(true)
        clock.advance(5)
        #expect(changes == [true])
        screen.emit(false)
        clock.advance(1.9)
        #expect(center.isScreenShared)
        clock.advance(0.2)
        #expect(!center.isScreenShared)
        #expect(changes == [true, false])
    }

    /// Rule 28a: announcements can be allowed for one share only.
    @Test func announcementsAllowedForOneShareOnly() {
        let (clock, center, screen, _) = screenRig()
        var changes: [Bool] = []
        center.onScreenShareChange = { changes.append($0) }
        // Not shared: nothing to allow.
        center.setAnnouncementsAllowedWhileShared(true)
        #expect(!center.announcementsAllowedWhileShared)
        #expect(!center.announcementsMarkOnly)
        #expect(changes.isEmpty)

        screen.emit(true)
        #expect(center.announcementsMarkOnly)
        center.setAnnouncementsAllowedWhileShared(true)
        #expect(center.announcementsAllowedWhileShared)
        #expect(!center.announcementsMarkOnly)
        #expect(changes == [true, true])
        // A restart within the hold is the same share.
        screen.emit(false)
        clock.advance(1)
        screen.emit(true)
        #expect(center.announcementsAllowedWhileShared)

        // The share ends: the next one starts with marks only again.
        screen.emit(false)
        clock.advance(2.1)
        #expect(!center.isScreenShared)
        #expect(!center.announcementsAllowedWhileShared)
        #expect(changes == [true, true, false])
        screen.emit(true)
        #expect(center.announcementsMarkOnly)
    }

    @Test func detectScreenSharingOffEndsSharingAtOnce() {
        let (clock, center, screen, settings) = screenRig()
        screen.emit(true)
        settings.settings.detectScreenSharing = false
        #expect(!center.isScreenShared)
        screen.emit(false)
        screen.emit(true)
        clock.advance(3)
        #expect(!center.isScreenShared)
        settings.settings.detectScreenSharing = true
        #expect(center.isScreenShared)
        center.detachScreen()
        #expect(screen.stops >= 1)
        #expect(!center.isScreenShared)
    }
}

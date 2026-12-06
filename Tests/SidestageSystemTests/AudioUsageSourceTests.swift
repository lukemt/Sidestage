import Foundation
import Testing
import SidestageCore
@testable import SidestageSystem

@MainActor
private final class FakeAudio {
    var readings: [AudioProcessReading] = []
    var reads = 0
}

@MainActor
private final class Emissions {
    var usages: [AudioUsage] = []
    var sets: [Set<AppID>] { usages.map(\.input) }
}

@MainActor
private func waitUntil(_ seconds: Double = 2.0, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

private func reading(
    _ pid: pid_t, _ bundleID: String = "", input: Bool = true, output: Bool = false
) -> AudioProcessReading {
    AudioProcessReading(pid: pid, bundleID: bundleID, isRunningInput: input, isRunningOutput: output)
}

@Suite("Mic owner walk")
struct MicOwnerWalkTests {
    typealias S = SystemAudioUsageSource

    // 500 Discord (regular) ← 510 helper ← 520 renderer; 600 daemon under launchd; 999 = own pid.
    let parents: [pid_t: pid_t] = [500: 1, 510: 500, 520: 510, 600: 1, 700: 999, 999: 1]
    let regular: [pid_t: AppID] = [500: "com.hnc.Discord", 999: "dev.sidestage"]

    func owner(_ pid: pid_t, maxHops: Int = 8) -> AppID? {
        S.owningAppID(of: pid, ownPID: 999, maxHops: maxHops,
                      parent: { parents[$0] }, regularAppID: { regular[$0] })
    }

    @Test func regularAppItself() { #expect(owner(500) == "com.hnc.Discord") }
    @Test func helperResolvedToParentApp() {
        #expect(owner(510) == "com.hnc.Discord")
        #expect(owner(520) == "com.hnc.Discord")
    }
    @Test func noRegularOwnerIgnored() {
        #expect(owner(600) == nil)
        #expect(owner(12345) == nil)
        #expect(owner(1) == nil)
        #expect(owner(0) == nil)
    }
    @Test func ownProcessSkipped() {
        #expect(owner(999) == nil)
        #expect(owner(700) == nil)
    }
    @Test func hopLimit() {
        #expect(owner(520, maxHops: 2) == "com.hnc.Discord")
        #expect(owner(520, maxHops: 1) == nil)
    }
    @Test func parentLoopTerminates() {
        let found = S.owningAppID(of: 10, ownPID: 999, parent: { $0 == 10 ? 11 : 10 }, regularAppID: { _ in nil })
        #expect(found == nil)
    }
    @Test func setFromReadings() {
        var calls: [pid_t] = []
        let usage = S.usage(
            in: [reading(520), reading(510), reading(520), reading(600), reading(500, input: false)],
            resolve: { pid in calls.append(pid); return owner(pid) })
        #expect(usage == AudioUsage(input: ["com.hnc.Discord"]))
        #expect(calls == [520, 510, 600])
    }
    /// From the log: a paused full-screen YouTube window kept "Audio playing" and lit up
    /// with the browser window that really played.
    @Test func aMarkLeftOverFromSilenceDoesNotCount() {
        let old = "AI News - YouTube - Audio playing - Your Chrome"
        let marked: [pid_t: Set<String>] = [1: ["Tantra - Audio playing - Google Chrome"], 2: [old]]
        #expect(WebAppAudioProbe.audible(marked: marked, stale: [2: [old]]) == [1])
        #expect(WebAppAudioProbe.audible(marked: marked, stale: [:]) == [1, 2])
        // The paused video is resumed and nothing else is marked: it is the one playing.
        #expect(WebAppAudioProbe.audible(marked: [2: [old]], stale: [2: [old]]) == [2])
        // Another video in the same app counts again.
        #expect(WebAppAudioProbe.audible(marked: [2: [old, "New - Audio playing"]], stale: [2: [old]]) == [2])
        let running: [AppID: pid_t] = ["com.google.Chrome": 1, "com.google.Chrome.app.yt": 2, "com.spotify.client": 4]
        #expect(S.webAppFamilies(running) == [1, 2])
    }
    @Test func webAppsStandInForTheirBrowserWhenMarked() {
        let chrome = "com.google.Chrome", youtube = "com.google.Chrome.app.yt", gmail = "com.google.Chrome.app.gm"
        let running: [AppID: pid_t] = [chrome: 1, youtube: 2, gmail: 3, "com.spotify.client": 4]
        var asked: [[pid_t]] = []
        let marked = S.attributeToWebApps([chrome, "com.spotify.client"], runningApps: running) { pids in
            asked.append(pids)
            return [2]
        }
        #expect(marked == [youtube, "com.spotify.client"])
        #expect(asked == [[1, 2, 3]])
        // The browser's own window plays as well: both.
        #expect(S.attributeToWebApps([chrome], runningApps: running) { _ in [1, 2] } == [chrome, youtube])
        #expect(S.attributeToWebApps([chrome], runningApps: running) { _ in [1] } == [chrome])
        #expect(WebAppAudioProbe.isAudible(title: "Film - Audio playing - Google Chrome - Your Chrome"))
        #expect(!WebAppAudioProbe.isAudible(title: "(9) Clip - YouTube - High memory usage - 841 MB - Your Chrome"))
        // No web app marked (a tab of the browser plays, or no permission): the browser stays.
        #expect(S.attributeToWebApps([chrome], runningApps: running) { _ in [] } == [chrome])
        // Not known yet: the browser waits.
        #expect(S.attributeToWebApps([chrome, "com.spotify.client"], runningApps: running) { _ in nil }
            == ["com.spotify.client"])
        // A browser without web apps is not asked about.
        #expect(S.attributeToWebApps(["com.apple.Safari"], runningApps: running) { _ in
            Issue.record("asked"); return []
        } == ["com.apple.Safari"])
    }
    @Test func outputIsReadApartFromInput() {
        let regular: [pid_t: AppID] = [500: "com.hnc.Discord", 800: "com.spotify.client"]
        let usage = S.usage(
            in: [
                reading(500, input: true, output: true), reading(800, input: false, output: true),
                reading(600, input: false, output: true),
            ],
            resolve: { regular[$0] })
        #expect(usage.input == ["com.hnc.Discord"])
        #expect(usage.output == ["com.hnc.Discord", "com.spotify.client"])
    }
}

@MainActor
@Suite("Mic source")
struct MicSourceTests {
    let regular: [pid_t: AppID] = [500: "com.hnc.Discord", 800: "com.microsoft.teams2"]
    let parents: [pid_t: pid_t] = [510: 500, 500: 1, 800: 1, 600: 1]

    fileprivate func makeSource(_ audio: FakeAudio, interval: TimeInterval = 0.03) -> SystemAudioUsageSource {
        let regular = self.regular, parents = self.parents
        return SystemAudioUsageSource(
            pollInterval: interval,
            reader: { audio.reads += 1; return audio.readings },
            resolver: { pid in
                SystemAudioUsageSource.owningAppID(
                    of: pid, ownPID: 999, parent: { parents[$0] }, regularAppID: { regular[$0] })
            },
            refineOutput: { $0 })
    }

    @Test func emitsOnStartEvenWhenEmpty() {
        let audio = FakeAudio()
        let source = makeSource(audio, interval: 100)
        let out = Emissions()
        source.start { out.usages.append($0) }
        #expect(out.sets == [[]])
        source.stop()
    }

    @Test func emitsOnlyOnChange() async {
        let audio = FakeAudio()
        audio.readings = [reading(510, "com.hnc.Discord.helper.Renderer"), reading(600, "com.apple.daemon")]
        let source = makeSource(audio)
        let out = Emissions()
        source.start { out.usages.append($0) }
        #expect(out.sets == [["com.hnc.Discord"]])

        _ = await waitUntil { audio.reads >= 4 }
        #expect(out.sets.count == 1)

        audio.readings.append(reading(800))
        #expect(await waitUntil { out.sets.count == 2 })
        #expect(out.sets.last == ["com.hnc.Discord", "com.microsoft.teams2"])

        audio.readings = [reading(510, input: false), reading(800)]
        #expect(await waitUntil { out.sets.count == 3 })
        #expect(out.sets.last == ["com.microsoft.teams2"])

        let reads = audio.reads
        _ = await waitUntil { audio.reads >= reads + 3 }
        #expect(out.sets.count == 3)
        source.stop()
    }

    @Test func unknownOwnerIgnored() {
        let audio = FakeAudio()
        audio.readings = [reading(600), reading(4242)]
        let source = makeSource(audio, interval: 100)
        let out = Emissions()
        source.start { out.usages.append($0) }
        #expect(out.sets == [[]])
        #expect(source.currentUsage() == AudioUsage())
        source.stop()
    }

    @Test func emitsWhenOnlyTheOutputChanges() async {
        let audio = FakeAudio()
        audio.readings = [reading(800, input: false)]
        let source = makeSource(audio)
        let out = Emissions()
        source.start { out.usages.append($0) }
        #expect(out.usages == [AudioUsage()])
        audio.readings = [reading(800, input: false, output: true)]
        #expect(await waitUntil { out.usages.count == 2 })
        #expect(out.usages.last == AudioUsage(output: ["com.microsoft.teams2"]))
        source.stop()
    }

    @Test func stopStops() async {
        let audio = FakeAudio()
        let source = makeSource(audio)
        let out = Emissions()
        source.start { out.usages.append($0) }
        source.stop()
        source.stop()
        let reads = audio.reads
        audio.readings = [reading(500)]
        try? await Task.sleep(for: .milliseconds(200))
        #expect(audio.reads == reads)
        #expect(out.sets == [[]])
    }

    @Test func restartEmitsAgain() {
        let audio = FakeAudio()
        audio.readings = [reading(500)]
        let source = makeSource(audio, interval: 100)
        let first = Emissions(), second = Emissions()
        source.start { first.usages.append($0) }
        source.start { second.usages.append($0) }
        #expect(first.sets == [["com.hnc.Discord"]])
        #expect(second.sets == [["com.hnc.Discord"]])
        source.stop()
    }

    @Test func liveLookupsDoNotCrash() {
        _ = SystemAudioUsageSource.readAudioProcesses()
        #expect(SystemAudioUsageSource.owningAppID(of: AppIdentity.ownPID) == nil)
        #expect(SystemAudioUsageSource.parentPID(of: AppIdentity.ownPID) != nil)
    }
}

@MainActor
@Suite("SystemScreenShareSource")
struct ScreenShareSourceTests {
    @Test func reportsTheStateOnStartAndThenOnlyChanges() {
        var watched = false
        let source = SystemScreenShareSource(pollInterval: 60, reader: { watched })
        var seen: [Bool] = []
        source.start { seen.append($0) }
        #expect(seen == [false])
        source.poll()
        watched = true
        source.poll()
        source.poll()
        watched = false
        source.poll()
        #expect(seen == [false, true, false])
        source.stop()
        watched = true
        source.poll()
        #expect(seen == [false, true, false])
    }

    @Test func theLiveReadingDoesNotCrash() {
        _ = PrivateAPI.isScreenWatched()
    }
}

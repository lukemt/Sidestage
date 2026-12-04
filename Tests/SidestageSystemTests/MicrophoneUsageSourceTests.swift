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
private final class Emissions { var sets: [Set<AppID>] = [] }

@MainActor
private func waitUntil(_ seconds: Double = 2.0, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

private func reading(_ pid: pid_t, _ bundleID: String = "", input: Bool = true) -> AudioProcessReading {
    AudioProcessReading(pid: pid, bundleID: bundleID, isRunningInput: input)
}

@Suite("Mic owner walk")
struct MicOwnerWalkTests {
    typealias S = SystemMicrophoneUsageSource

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
        let ids = S.appIDs(
            holdingInputIn: [reading(520), reading(510), reading(520), reading(600), reading(500, input: false)],
            resolve: { pid in calls.append(pid); return owner(pid) })
        #expect(ids == ["com.hnc.Discord"])
        #expect(calls == [520, 510, 600])
    }
}

@MainActor
@Suite("Mic source")
struct MicSourceTests {
    let regular: [pid_t: AppID] = [500: "com.hnc.Discord", 800: "com.microsoft.teams2"]
    let parents: [pid_t: pid_t] = [510: 500, 500: 1, 800: 1, 600: 1]

    fileprivate func makeSource(_ audio: FakeAudio, interval: TimeInterval = 0.03) -> SystemMicrophoneUsageSource {
        let regular = self.regular, parents = self.parents
        return SystemMicrophoneUsageSource(
            pollInterval: interval,
            reader: { audio.reads += 1; return audio.readings },
            resolver: { pid in
                SystemMicrophoneUsageSource.owningAppID(
                    of: pid, ownPID: 999, parent: { parents[$0] }, regularAppID: { regular[$0] })
            })
    }

    @Test func emitsOnStartEvenWhenEmpty() {
        let audio = FakeAudio()
        let source = makeSource(audio, interval: 100)
        let out = Emissions()
        source.start { out.sets.append($0) }
        #expect(out.sets == [[]])
        source.stop()
    }

    @Test func emitsOnlyOnChange() async {
        let audio = FakeAudio()
        audio.readings = [reading(510, "com.hnc.Discord.helper.Renderer"), reading(600, "com.apple.daemon")]
        let source = makeSource(audio)
        let out = Emissions()
        source.start { out.sets.append($0) }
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
        source.start { out.sets.append($0) }
        #expect(out.sets == [[]])
        #expect(source.currentAppIDs().isEmpty)
        source.stop()
    }

    @Test func stopStops() async {
        let audio = FakeAudio()
        let source = makeSource(audio)
        let out = Emissions()
        source.start { out.sets.append($0) }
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
        source.start { first.sets.append($0) }
        source.start { second.sets.append($0) }
        #expect(first.sets == [["com.hnc.Discord"]])
        #expect(second.sets == [["com.hnc.Discord"]])
        source.stop()
    }

    @Test func liveLookupsDoNotCrash() {
        _ = SystemMicrophoneUsageSource.readAudioProcesses()
        #expect(SystemMicrophoneUsageSource.owningAppID(of: AppIdentity.ownPID) == nil)
        #expect(SystemMicrophoneUsageSource.parentPID(of: AppIdentity.ownPID) != nil)
    }
}

import AppKit
import Testing
import SidestageCore
@testable import SidestageSystem

@MainActor
private final class Box { var events: [WorkspaceEvent] = [] }

@MainActor
private func waitUntil(_ seconds: Double = 1.0, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

@MainActor
@Suite("WorkspaceEvents mapping")
struct WorkspaceEventsMappingTests {
    typealias S = SystemWorkspaceEventSource

    @Test func eligibleApps() {
        #expect(S.event(for: NSWorkspace.didActivateApplicationNotification, appID: "x", isEligible: true) == .applicationActivated("x"))
        #expect(S.event(for: NSWorkspace.didLaunchApplicationNotification, appID: "x", isEligible: true) == .applicationLaunched("x"))
        #expect(S.event(for: NSWorkspace.didTerminateApplicationNotification, appID: "x", isEligible: true) == .applicationTerminated("x"))
    }
    @Test func ineligibleOrMissing() {
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            #expect(S.event(for: name, appID: "x", isEligible: false) == nil)
            #expect(S.event(for: name, appID: nil, isEligible: true) == nil)
        }
    }
    @Test func hideUnhideAndSpace() {
        #expect(S.event(for: NSWorkspace.didHideApplicationNotification, appID: nil, isEligible: false) == .windowsChanged)
        #expect(S.event(for: NSWorkspace.didUnhideApplicationNotification, appID: "x", isEligible: true) == .windowsChanged)
        #expect(S.event(for: NSWorkspace.activeSpaceDidChangeNotification, appID: nil, isEligible: false) == .activeSpaceChanged)
        #expect(S.event(for: Notification.Name("other"), appID: "x", isEligible: true) == nil)
    }
}

@MainActor
@Suite("WorkspaceEvents source")
struct WorkspaceEventsSourceTests {
    @Test func spaceChangeDelivered() async {
        let center = NotificationCenter()
        let source = SystemWorkspaceEventSource(notificationCenter: center, pollInterval: 100)
        let box = Box()
        source.start { box.events.append($0) }
        center.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        let ok = await waitUntil { box.events.contains(.activeSpaceChanged) }
        source.stop()
        #expect(ok)
    }

    @Test func pollDelivers() async {
        let source = SystemWorkspaceEventSource(notificationCenter: NotificationCenter(), pollInterval: 0.05)
        let box = Box()
        source.start { box.events.append($0) }
        let ok = await waitUntil { box.events.filter { $0 == .windowsChanged }.count >= 2 }
        source.stop()
        #expect(ok)
    }

    @Test func stopHaltsEvents() async {
        let source = SystemWorkspaceEventSource(notificationCenter: NotificationCenter(), pollInterval: 0.05)
        let box = Box()
        source.start { box.events.append($0) }
        _ = await waitUntil { !box.events.isEmpty }
        source.stop()
        source.stop()
        let count = box.events.count
        try? await Task.sleep(for: .milliseconds(300))
        #expect(box.events.count == count)
    }

    @Test func startTwiceReplacesHandler() async {
        let source = SystemWorkspaceEventSource(notificationCenter: NotificationCenter(), pollInterval: 0.05)
        let first = Box(), second = Box()
        source.start { first.events.append($0) }
        source.start { second.events.append($0) }
        _ = await waitUntil { !second.events.isEmpty }
        source.stop()
        #expect(first.events.isEmpty)
        #expect(!second.events.isEmpty)
    }
}

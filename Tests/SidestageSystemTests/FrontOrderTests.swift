import AppKit
import Testing
import SidestageCore
@testable import SidestageSystem

@Suite("FrontOrder MRU")
struct FrontOrderMRUTests {
    @Test func touchMovesToFront() {
        var m = MRUList()
        m.touch("a"); m.touch("b"); m.touch("a")
        #expect(m.ids == ["a", "b"])
    }
    @Test func removeDeletes() {
        var m = MRUList()
        m.touch("a"); m.touch("b"); m.remove("a"); m.remove("zz")
        #expect(m.ids == ["b"])
    }
    @Test func seedAppendsMissingOnly() {
        var m = MRUList()
        m.touch("b")
        m.seed(["a", "b", "c", "a"])
        #expect(m.ids == ["b", "a", "c"])
    }
    @Test func orderedKeepsLive() {
        var m = MRUList()
        m.seed(["a", "b", "c"])
        #expect(m.ordered(keeping: ["c", "a"]) == ["a", "c"])
    }
}

@Suite("FrontOrder live")
@MainActor
struct FrontOrderLiveTests {
    @Test func uniqueIDsAndTerminateSafe() {
        let center = NotificationCenter()
        let source = SystemFrontOrderSource(notificationCenter: center)
        let ids = source.frontToBackAppIDs()
        #expect(Set(ids).count == ids.count)
        center.post(name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        let again = source.frontToBackAppIDs()
        #expect(Set(again).count == again.count)
    }
}

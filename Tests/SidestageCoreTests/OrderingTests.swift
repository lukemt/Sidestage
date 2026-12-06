import Foundation
import Testing
@testable import SidestageCore

private func placed(_ app: String, _ space: SpaceID = 1) -> PlacedKey {
    PlacedKey(key: ItemKey(app), space: space)
}

/// Rule 8.
@Suite struct PlacedRecencyTests {
    @Test func aChangeOfTheActiveItemIssuesTheNextStamp() {
        var recency = PlacedRecency()
        let issued = [placed("A"), placed("B"), placed("A")].map { recency.observe(active: $0) }
        #expect(issued == [true, true, true])
        #expect(recency.stamps == [placed("A"): 3, placed("B"): 2])
        #expect(recency.counter == 3)
        #expect(recency.lastActive == placed("A"))
    }

    @Test func theSameItemAgainIssuesNothing() {
        var recency = PlacedRecency()
        recency.observe(active: placed("A"))
        let again = recency.observe(active: placed("A"))
        #expect(!again)
        #expect(recency.stamps == [placed("A"): 1])
    }

    @Test func theSameKeyOnAnotherDesktopIsAnotherItem() {
        var recency = PlacedRecency()
        recency.observe(active: placed("A", 1))
        let issued = recency.observe(active: placed("A", 2))
        #expect(issued)
        #expect(recency.stamps == [placed("A", 1): 1, placed("A", 2): 2])
    }

    @Test func noActiveItemIssuesNothingAndTheNextOneCountsAgain() {
        var recency = PlacedRecency()
        let first = recency.observe(active: nil)
        #expect(!first && recency.counter == 0 && recency.stamps.isEmpty)
        recency.observe(active: placed("A"))
        let none = recency.observe(active: nil)
        #expect(!none && recency.lastActive == nil)
        let back = recency.observe(active: placed("A"))
        #expect(back)
        #expect(recency.stamps == [placed("A"): 2])
    }

    @Test func retainDropsStampsOfDeadApps() {
        var recency = PlacedRecency()
        for i in 0..<1000 { recency.observe(active: placed("app\(i)")) }
        recency.observe(active: PlacedKey(key: ItemKey(appIDs: ["x", "y"]), space: 1))
        recency.retain(apps: ["app5", "x"])
        #expect(Array(recency.stamps.keys) == [placed("app5")])
        #expect(recency.lastActive == nil)
        // The counter never goes back.
        #expect(recency.counter == 1001)
    }
}

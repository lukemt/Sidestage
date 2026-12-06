import Testing
@testable import SidestageCore

private func keys(_ ids: String...) -> [ItemKey] { ids.map { ItemKey(rawValue: $0) } }

@Suite("Rule 11 - fixed order")
struct ItemOrderTests {
    @Test func knownKeysNeverMove() {
        let order = keys("c", "a", "b")
        let merged = ItemOrder.merging(seen: keys("b", "a", "d"), into: order, frontOrder: ["a", "b", "d"])
        #expect(merged == keys("c", "a", "b", "d"))
    }

    @Test func unseenKeysAreAppendedByFrontOrderThenKey() {
        let merged = ItemOrder.merging(
            seen: keys("z", "y", "x", "w"), into: keys("a"), frontOrder: ["y", "z"])
        // y is frontmost, then z; w and x have no front rank and go by key.
        #expect(merged == keys("a", "y", "z", "w", "x"))
    }

    @Test func nothingNewReturnsTheSameOrder() {
        let order = keys("a", "b", "gone")
        #expect(ItemOrder.merging(seen: keys("b", "a"), into: order, frontOrder: []) == order)
        #expect(ItemOrder.merging(seen: [], into: order, frontOrder: []) == order)
    }

    @Test func aNewMultiAppKeyStandsAfterItsHighestPlacedApp() {
        let merged = ItemOrder.merging(seen: keys("b+d"), into: keys("a", "b", "c", "d"), frontOrder: [])
        #expect(merged == keys("a", "b", "b+d", "c", "d"))
        // None of its apps has a place: at the end.
        #expect(ItemOrder.merging(seen: keys("x+y"), into: keys("a"), frontOrder: []) == keys("a", "x+y"))
        // Two new ones after the same app keep key order; a new app counts as placed.
        let both = ItemOrder.merging(seen: keys("n+p", "n+o", "n"), into: keys("a"), frontOrder: [])
        #expect(both == keys("a", "n", "n+o", "n+p"))
    }

    @Test func transientKeysLeaveOnceUnseen() {
        let order = keys("a", "pid:7", "b")
        #expect(ItemOrder.merging(seen: keys("a", "pid:7"), into: order, frontOrder: []) == order)
        #expect(ItemOrder.merging(seen: keys("a"), into: order, frontOrder: []) == keys("a", "b"))
        // A key holding one transient app is transient as a whole.
        #expect(ItemKey(rawValue: "a+pid:7").isTransient)
        #expect(!ItemKey("a").isTransient)
    }

    @Test func normalizedDropsDuplicatesEmptyAndTransientKeys() {
        #expect(ItemOrder.normalized(keys("b", "a", "b", "", "pid:3", "a")) == keys("b", "a"))
    }

    @Test func seedIsTheOrderThenTheDockWithoutDuplicates() {
        #expect(ItemOrder.seeded(keys("pin2", "pin1"), dock: ["d1", "pin1", "d2"]) == keys("pin2", "pin1", "d1", "d2"))
        #expect(ItemOrder.seeded([], dock: []) == [])
    }

    @Test func movingAfterAndBefore() {
        let order = keys("a", "b", "c", "d")
        #expect(ItemOrder.moving(ItemKey("a"), after: ItemKey("c"), in: order) == keys("b", "c", "a", "d"))
        #expect(ItemOrder.moving(ItemKey("d"), before: ItemKey("a"), in: order) == keys("d", "a", "b", "c"))
        #expect(ItemOrder.moving(ItemKey("c"), before: ItemKey("b"), in: order) == keys("a", "c", "b", "d"))
        // Nothing to do.
        #expect(ItemOrder.moving(ItemKey("a"), after: ItemKey("a"), in: order) == order)
        #expect(ItemOrder.moving(ItemKey("a"), after: ItemKey("nope"), in: order) == order)
    }

    @Test func movingNextToAVisibleKeyLeavesTheOthersWithTheirNeighbours() {
        // h1 and h2 are hidden items between the visible ones.
        let order = keys("a", "h1", "b", "h2", "c")
        #expect(ItemOrder.moving(ItemKey("a"), after: ItemKey("b"), in: order) == keys("h1", "b", "a", "h2", "c"))
        #expect(ItemOrder.moving(ItemKey("c"), before: ItemKey("b"), in: order) == keys("a", "h1", "c", "b", "h2"))
    }
}

@Suite("Rule 9a - sizes")
struct SizingTests {
    private func sizes(_ ranked: [(String, ItemSize)], large: Int, small: Int) -> [String: ItemSize] {
        Sizing.sizes(
            ranked: ranked.map { Sizing.Entry(id: $0.0, floor: $0.1) }, largeCount: large, smallCount: small)
    }

    private func plain(_ ids: String...) -> [(String, ItemSize)] { ids.map { ($0, .hidden) } }

    @Test func mostRecentAreLargeNextSmallRestHidden() {
        let result = sizes(plain("a", "b", "c", "d", "e"), large: 2, small: 2)
        #expect(result == ["a": .large, "b": .large, "c": .small, "d": .small, "e": .hidden])
    }

    @Test func fewerItemsThanPlaces() {
        #expect(sizes(plain("a"), large: 6, small: 6) == ["a": .large])
        #expect(sizes([], large: 6, small: 6).isEmpty)
    }

    @Test func forcedLargeUsesAPlaceAndPushesTheLeastRecentOut() {
        // e holds the microphone: it is large, so b (the older of a and b) is not.
        let result = sizes([("a", .hidden), ("b", .hidden), ("c", .hidden), ("d", .hidden), ("e", .large)],
                           large: 2, small: 2)
        #expect(result == ["a": .large, "e": .large, "b": .small, "c": .small, "d": .hidden])
    }

    @Test func moreForcedLargeThanPlacesAreAllLarge() {
        let result = sizes([("a", .hidden), ("b", .large), ("c", .large), ("d", .large)], large: 2, small: 1)
        #expect(result == ["b": .large, "c": .large, "d": .large, "a": .small])
    }

    @Test func pinnedSmallIsNeverHiddenAndUsesASmallPlace() {
        let result = sizes([("a", .hidden), ("b", .hidden), ("c", .hidden), ("d", .hidden), ("e", .small)],
                           large: 1, small: 2)
        #expect(result == ["a": .large, "b": .small, "e": .small, "c": .hidden, "d": .hidden])
    }

    @Test func pinnedSmallAmongTheMostRecentIsLarge() {
        let result = sizes([("a", .small), ("b", .hidden), ("c", .hidden)], large: 1, small: 1)
        #expect(result == ["a": .large, "b": .small, "c": .hidden])
    }

    @Test func morePinnedSmallThanPlacesAreAllSmall() {
        let result = sizes([("a", .hidden), ("b", .small), ("c", .small), ("d", .hidden)], large: 1, small: 1)
        #expect(result == ["a": .large, "b": .small, "c": .small, "d": .hidden])
    }

    @Test func zeroAndNegativeCounts() {
        #expect(sizes(plain("a", "b"), large: 0, small: 0) == ["a": .hidden, "b": .hidden])
        #expect(sizes(plain("a", "b"), large: -3, small: 1) == ["a": .small, "b": .hidden])
        #expect(sizes([("a", .large), ("b", .small), ("c", .hidden)], large: 0, small: 0)
            == ["a": .large, "b": .small, "c": .hidden])
    }

    @Test func anIdListedTwiceCountsOnce() {
        #expect(sizes(plain("a", "a", "b"), large: 2, small: 0) == ["a": .large, "b": .large])
    }
}

@Suite("Rule 9a - placing small items")
struct SmallPlacementTests {
    /// Lines for a group given as a string: `L` large, `s` small. Indices are 1-based to read
    /// like the examples in DESIGN.md.
    private func lines(_ pattern: String) -> [[Int]] {
        SmallPlacement.lines(small: pattern.map { $0 == "s" }).map { $0.map { $0 + 1 } }
    }

    @Test func theTwoExamples() {
        #expect(lines("LsLs") == [[1], [2, 4], [3]])
        #expect(lines("sLLs") == [[2], [1, 4], [3]])
    }

    @Test func nothingSmallOrNothingLarge() {
        #expect(lines("") == [])
        #expect(lines("LLL") == [[1], [2], [3]])
        #expect(lines("ssss") == [[1, 2], [3, 4]])
        #expect(lines("sss") == [[1, 2], [3]])
    }

    @Test func pairStandsAfterHalfOfTheLargeBetween() {
        #expect(lines("ssL") == [[1, 2], [3]])                    // k = 0
        #expect(lines("sLs") == [[1, 3], [2]])                    // k = 1: before it
        #expect(lines("sLLLs") == [[2], [1, 5], [3], [4]])        // k = 3: after one
        #expect(lines("sLLLLs") == [[2], [3], [1, 6], [4], [5]])  // k = 4: after two
    }

    @Test func oddLastStandsAloneAtItsPlace() {
        #expect(lines("LsL") == [[1], [2], [3]])
        #expect(lines("ssLsL") == [[1, 2], [3], [4], [5]])
        #expect(lines("LLs") == [[1], [2], [3]])
    }

    @Test func neighbouringPairsKeepOrder() {
        // 1+2 pair at the top; 3 and 5 pair around the large 4.
        #expect(lines("sssLs") == [[1, 2], [3, 5], [4]])
        #expect(lines("sLsLsLs") == [[1, 3], [2], [4], [5, 7], [6]])
    }

    /// Every arrangement of up to 8 items keeps the promises the views rely on.
    @Test func everyArrangementUpToEightItems() {
        for count in 0...8 {
            for mask in 0..<(1 << count) {
                let small = (0..<count).map { mask & (1 << $0) != 0 }
                let result = SmallPlacement.lines(small: small)
                let flat = result.flatMap { $0 }
                // Every item once.
                #expect(flat.sorted() == Array(0..<count))
                // Large items keep their order, small items their reading order.
                #expect(flat.filter { !small[$0] } == flat.filter { !small[$0] }.sorted())
                #expect(flat.filter { small[$0] } == flat.filter { small[$0] }.sorted())
                // A line is one large item or one or two small ones; only the last small
                // line may hold a single item.
                let smallLines = result.filter { small[$0[0]] }
                #expect(result.allSatisfy { $0.count == 1 || ($0.count == 2 && $0.allSatisfy { small[$0] }) })
                #expect(smallLines.dropLast().allSatisfy { $0.count == 2 })
                // Pairing neighbouring small cells of the flat order two by two, as the strip
                // layout does, gives these very lines.
                var greedy: [[Int]] = []
                var index = 0
                while index < flat.count {
                    if small[flat[index]], index + 1 < flat.count, small[flat[index + 1]] {
                        greedy.append([flat[index], flat[index + 1]])
                        index += 2
                    } else {
                        greedy.append([flat[index]])
                        index += 1
                    }
                }
                #expect(greedy == result)
            }
        }
    }
}

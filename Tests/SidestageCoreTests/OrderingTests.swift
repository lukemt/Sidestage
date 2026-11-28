import Foundation
import Testing
@testable import SidestageCore

private func key(_ app: String) -> ItemKey { ItemKey(app) }

private func names(_ store: RankStore) -> [String] {
    store.orderedKeys.map(\.rawValue)
}

private func pinned(_ apps: [String]) -> RankStore {
    var store = RankStore()
    for app in apps { store.pin(key(app)) }
    return store
}

@Suite struct OrderingTests {

    @Suite struct RecencyRule8 {

        @Test func firstObserveIssuesStampOne() {
            var tracker = RecencyTracker()
            #expect(tracker.observe(activeKey: key("A")) == true)
            #expect(tracker.stamp(for: key("A")) == 1)
            #expect(tracker.counter == 1)
            #expect(tracker.lastActiveKey == key("A"))
        }

        @Test func repeatingSameKeyIssuesNothing() {
            var tracker = RecencyTracker()
            tracker.observe(activeKey: key("A"))
            #expect(tracker.observe(activeKey: key("A")) == false)
            #expect(tracker.stamp(for: key("A")) == 1)
            #expect(tracker.counter == 1)
        }

        @Test func newestStageHasHighestStamp() {
            var tracker = RecencyTracker()
            #expect(tracker.observe(activeKey: key("A")) == true)
            #expect(tracker.observe(activeKey: key("B")) == true)
            #expect(tracker.observe(activeKey: key("A")) == true)
            #expect(tracker.stamp(for: key("A")) == 3)
            #expect(tracker.stamp(for: key("B")) == 2)
            #expect(tracker.counter == 3)
        }

        @Test func nilObservationIssuesNothingAndClearsLastActive() {
            var tracker = RecencyTracker()
            tracker.observe(activeKey: key("A"))
            #expect(tracker.observe(activeKey: nil) == false)
            #expect(tracker.lastActiveKey == nil)
            #expect(tracker.counter == 1)
            #expect(tracker.stamp(for: key("A")) == 1)
        }

        @Test func returningFromNoneRestampsSameItem() {
            var tracker = RecencyTracker()
            tracker.observe(activeKey: key("A"))
            tracker.observe(activeKey: nil)
            #expect(tracker.observe(activeKey: key("A")) == true)
            #expect(tracker.stamp(for: key("A")) == 2)
            #expect(tracker.counter == 2)
        }

        @Test func nilFirstObservationIssuesNothing() {
            var tracker = RecencyTracker()
            #expect(tracker.observe(activeKey: nil) == false)
            #expect(tracker.counter == 0)
            #expect(tracker.stamps.isEmpty)
        }

        @Test func unstampedKeyHasNoStamp() {
            let tracker = RecencyTracker()
            #expect(tracker.stamp(for: key("A")) == nil)
        }

        @Test func forgetRemovesStampWithoutDecreasingCounter() {
            var tracker = RecencyTracker()
            tracker.observe(activeKey: key("A"))
            tracker.observe(activeKey: key("B"))
            tracker.forget(key("A"))
            #expect(tracker.stamp(for: key("A")) == nil)
            #expect(tracker.counter == 2)
            #expect(tracker.stamp(for: key("B")) == 2)
            #expect(tracker.lastActiveKey == key("B"))
        }

        @Test func forgettingLastActiveClearsIt() {
            var tracker = RecencyTracker()
            tracker.observe(activeKey: key("A"))
            tracker.forget(key("A"))
            #expect(tracker.lastActiveKey == nil)
            #expect(tracker.counter == 1)
            // The next observation of the same key counts as a change and takes the next value.
            #expect(tracker.observe(activeKey: key("A")) == true)
            #expect(tracker.stamp(for: key("A")) == 2)
        }

        @Test func forgetUnknownKeyIsNoOp() {
            var tracker = RecencyTracker()
            tracker.observe(activeKey: key("A"))
            let before = tracker
            tracker.forget(key("Z"))
            #expect(tracker == before)
        }

        @Test func codableRoundTrip() throws {
            var tracker = RecencyTracker()
            let multi = ItemKey(appIDs: ["com.b", "com.a"])
            tracker.observe(activeKey: key("A"))
            tracker.observe(activeKey: multi)
            tracker.observe(activeKey: key("A"))
            tracker.observe(activeKey: nil)

            let data = try JSONEncoder().encode(tracker)
            let json = String(decoding: data, as: UTF8.self)
            #expect(json.contains("\"stamps\":{"))

            let decoded = try JSONDecoder().decode(RecencyTracker.self, from: data)
            #expect(decoded == tracker)
            #expect(decoded.stamp(for: key("A")) == 3)
            #expect(decoded.stamp(for: multi) == 2)
            #expect(decoded.counter == 3)
            #expect(decoded.lastActiveKey == nil)
        }
    }

    @Suite struct RankRule11 {

        @Test func constantsMatchContract() {
            #expect(RankStore.step == 1.0)
            #expect(RankStore.minimumGap == 1.0 / 1_048_576)
        }

        @Test func emptyStore() {
            let store = RankStore()
            #expect(store.count == 0)
            #expect(store.orderedKeys.isEmpty)
            #expect(store.ranks.isEmpty)
            #expect(store.index(of: key("A")) == nil)
        }

        @Test func appendsIntoEmptyStoreGetStepRanks() {
            var store = RankStore()
            store.pin(key("A"))
            store.pin(key("B"))
            store.pin(key("C"))
            #expect(store.ranks.map(\.rank) == [1, 2, 3])
            #expect(names(store) == ["A", "B", "C"])
        }

        @Test func insertingBetweenNeighboursTakesMidpoint() {
            var store = pinned(["A", "B"])
            store.pin(key("C"), at: 1)
            #expect(store.rank(of: key("C")) == 1.5)
            #expect(names(store) == ["A", "C", "B"])
        }

        @Test func insertAtFrontGoesBeforeFirst() {
            var store = pinned(["A", "B"])
            store.pin(key("C"), at: 0)
            #expect(store.rank(of: key("C")) == 0)
            #expect(names(store) == ["C", "A", "B"])
        }

        @Test func pinningPinnedKeyMovesItWithoutDuplicating() {
            var store = pinned(["A", "B", "C"])
            store.pin(key("A"))
            #expect(store.count == 3)
            #expect(names(store) == ["B", "C", "A"])
            store.pin(key("B"), at: 0)
            #expect(store.count == 3)
            #expect(names(store) == ["B", "C", "A"])
            store.pin(key("C"), at: 0)
            #expect(store.count == 3)
            #expect(names(store) == ["C", "B", "A"])
        }

        @Test func movingToOwnPositionKeepsOrder() {
            var store = pinned(["A", "B", "C"])
            store.pin(key("B"), at: 1)
            #expect(names(store) == ["A", "B", "C"])
            #expect(store.ranks.map(\.rank) == [1, 2, 3])
        }

        @Test func movingAcrossToEndUsesIndexWithoutMovedKey() {
            var store = pinned(["A", "B", "C"])
            store.pin(key("A"), at: 2)
            #expect(names(store) == ["B", "C", "A"])
        }

        @Test func indexIsClampedToRange() {
            var store = pinned(["A", "B"])
            store.pin(key("C"), at: -5)
            #expect(names(store) == ["C", "A", "B"])
            store.pin(key("D"), at: 99)
            #expect(names(store) == ["C", "A", "B", "D"])
        }

        @Test func accessorsReportPosition() {
            let store = pinned(["A", "B", "C"])
            #expect(store.contains(key("A")))
            #expect(!store.contains(key("D")))
            #expect(store.rank(of: key("B")) == 2)
            #expect(store.rank(of: key("D")) == nil)
            #expect(store.index(of: key("C")) == 2)
            #expect(store.index(of: key("D")) == nil)
        }

        @Test func unpinRemovesKey() {
            var store = pinned(["A", "B", "C"])
            store.unpin(key("B"))
            #expect(names(store) == ["A", "C"])
            #expect(!store.contains(key("B")))
            #expect(store.rank(of: key("B")) == nil)
            #expect(store.index(of: key("B")) == nil)
        }

        @Test func unpinAndMoveOfMissingKeyAreNoOps() {
            var store = pinned(["A", "B"])
            let before = store
            store.unpin(key("C"))
            store.move(key("C"), to: 0)
            #expect(store == before)
            #expect(names(store) == ["A", "B"])
        }

        @Test func moveReorders() {
            var store = pinned(["A", "B", "C"])
            store.move(key("C"), to: 0)
            #expect(names(store) == ["C", "A", "B"])
            store.move(key("A"), to: 2)
            #expect(names(store) == ["C", "B", "A"])
        }

        @Test func midpointExhaustionKeepsExactOrder() {
            var store = RankStore()
            store.pin(key("k0"))
            store.pin(key("k1"))
            // Each insert lands right after k0, halving the gap until renumbering is needed.
            for i in 2...200 {
                store.pin(key("k\(i)"), at: 1)
            }
            let expected = ["k0"] + (2...200).reversed().map { "k\($0)" } + ["k1"]
            #expect(names(store) == expected)
            #expect(store.count == 201)

            let ranks = store.ranks.map(\.rank)
            #expect(ranks.allSatisfy { $0.isFinite })
            for (lower, upper) in zip(ranks, ranks.dropFirst()) {
                #expect(lower < upper)
                #expect(upper - lower > 0)
            }
        }

        @Test func renumberKeepsOrderAndAssignsStepTimesPosition() {
            var store = RankStore(ranks: [
                PinnedRank(key: key("B"), rank: 0.1),
                PinnedRank(key: key("A"), rank: 0.2),
                PinnedRank(key: key("C"), rank: 0.3),
            ])
            #expect(store.ranks.map(\.rank) == [0.1, 0.2, 0.3])
            store.renumber()
            #expect(names(store) == ["B", "A", "C"])
            #expect(store.ranks.map(\.rank) == [1, 2, 3])
        }

        @Test func initSortsUnsortedInput() {
            let store = RankStore(ranks: [
                PinnedRank(key: key("C"), rank: 3),
                PinnedRank(key: key("A"), rank: 1),
                PinnedRank(key: key("B"), rank: 2),
            ])
            #expect(names(store) == ["A", "B", "C"])
            #expect(store.ranks.map(\.rank) == [1, 2, 3])
        }

        @Test func initDropsNonFiniteRanks() {
            let store = RankStore(ranks: [
                PinnedRank(key: key("A"), rank: .nan),
                PinnedRank(key: key("B"), rank: .infinity),
                PinnedRank(key: key("C"), rank: -.infinity),
                PinnedRank(key: key("D"), rank: 2),
            ])
            #expect(names(store) == ["D"])
            #expect(store.ranks.map(\.rank) == [2])
        }

        @Test func initKeepsLowestRankOfDuplicateKeys() {
            let store = RankStore(ranks: [
                PinnedRank(key: key("A"), rank: 5),
                PinnedRank(key: key("B"), rank: 1),
                PinnedRank(key: key("A"), rank: 2),
            ])
            #expect(store.count == 2)
            #expect(names(store) == ["B", "A"])
            #expect(store.rank(of: key("A")) == 2)

            let lowerLater = RankStore(ranks: [
                PinnedRank(key: key("A"), rank: 1),
                PinnedRank(key: key("A"), rank: 0.5),
            ])
            #expect(lowerLater.ranks == [PinnedRank(key: key("A"), rank: 0.5)])
        }

        @Test func initMakesEqualRanksStrictlyIncreasing() {
            let store = RankStore(ranks: [
                PinnedRank(key: key("C"), rank: 1),
                PinnedRank(key: key("B"), rank: 1),
                PinnedRank(key: key("A"), rank: 1),
            ])
            #expect(names(store) == ["A", "B", "C"])
            #expect(store.ranks.map(\.rank) == [1, 2, 3])
        }

        @Test func initRenumbersWhenAnyNeighboursTie() {
            let store = RankStore(ranks: [
                PinnedRank(key: key("A"), rank: 2),
                PinnedRank(key: key("B"), rank: 2),
                PinnedRank(key: key("C"), rank: 2),
                PinnedRank(key: key("D"), rank: 5),
            ])
            #expect(names(store) == ["A", "B", "C", "D"])
            #expect(store.ranks.map(\.rank) == [1, 2, 3, 4])
        }

        @Test func codableEncodesAsPlainArrayOfRanks() throws {
            let store = RankStore(ranks: [
                PinnedRank(key: key("A"), rank: 1.5),
                PinnedRank(key: key("B"), rank: 2),
            ])
            let data = try JSONEncoder().encode(store)
            #expect(String(decoding: data, as: UTF8.self).hasPrefix("["))
            let decodedArray = try JSONDecoder().decode([PinnedRank].self, from: data)
            #expect(decodedArray == store.ranks)
        }

        @Test func codableRoundTrip() throws {
            var store = pinned(["A", "B", "C"])
            store.pin(key("D"), at: 1)
            let data = try JSONEncoder().encode(store)
            let decoded = try JSONDecoder().decode(RankStore.self, from: data)
            #expect(decoded == store)
            #expect(names(decoded) == ["A", "D", "B", "C"])
        }

        @Test func decodingNormalizes() throws {
            let json = """
                [{"key":"b","rank":2},{"key":"a","rank":2},{"key":"a","rank":9}]
                """
            let decoded = try JSONDecoder().decode(RankStore.self, from: Data(json.utf8))
            #expect(names(decoded) == ["a", "b"])
            #expect(decoded.ranks.map(\.rank) == [1, 2])
        }

        @Test func settingsRoundTripPreservesOrder() throws {
            var store = pinned(["A", "B", "C"])
            store.move(key("C"), to: 0)
            store.pin(key("D"), at: 2)

            let settings = SidestageSettings(pinnedRanks: store.ranks)
            let data = try JSONEncoder().encode(settings)
            let decodedSettings = try JSONDecoder().decode(SidestageSettings.self, from: data)

            #expect(decodedSettings.pinnedRanks == store.ranks)
            let restored = RankStore(ranks: decodedSettings.pinnedRanks)
            #expect(restored == store)
            #expect(names(restored) == ["C", "A", "D", "B"])
        }
    }
}

@Suite struct RecencyPruningTests {
    @Test func retainDropsStampsOfDeadApps() {
        var r = RecencyTracker()
        for i in 0..<1000 { r.observe(activeKey: ItemKey("app\(i)")) }
        r.observe(activeKey: ItemKey(appIDs: ["x", "y"]))
        r.retain(apps: ["app5", "x"])
        #expect(r.stamps.keys.sorted() == [ItemKey("app5")])
        #expect(r.lastActiveKey == nil)
    }
}

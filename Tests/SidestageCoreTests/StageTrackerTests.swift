import Testing
@testable import SidestageCore

fileprivate let userSpace: SpaceID = 1
fileprivate let otherSpace: SpaceID = 2

fileprivate func window(
    _ id: WindowID,
    _ app: String,
    space: SpaceID = userSpace,
    order: Int,
    minimized: Bool = false
) -> WindowInfo {
    WindowInfo(
        id: id,
        appID: app,
        appName: app,
        spaceID: space,
        spaceKind: .user,
        order: order,
        isMinimized: minimized
    )
}

fileprivate func snapshot(
    windows: [WindowInfo],
    ax: [[WindowID]] = [],
    active: [WindowID] = [],
    space: SpaceID = userSpace,
    fullScreen: Bool = false
) -> SystemSnapshot {
    SystemSnapshot(
        currentSpaceID: space,
        currentSpaceIsFullScreen: fullScreen,
        windows: windows,
        axStages: ax,
        activeStage: active,
        appFrontOrder: []
    )
}

fileprivate func group(_ ids: [WindowID], active: Bool = false) -> StageGroup {
    StageGroup(windowIDs: ids, isActive: active)
}

@Suite struct StageTrackerTests {

    @Test func emptySnapshotReturnsNothingAndRemembersNothing() {
        var tracker = StageTracker()
        let result = tracker.update(with: snapshot(windows: []))
        #expect(result.isEmpty)
        #expect(tracker.rememberedWindowCount == 0)
    }

    @Test func rule1TwoAXStagesPlusActiveProduceThreeGroups() {
        var tracker = StageTracker()
        let windows = [
            window(1, "A", order: 0),
            window(2, "A", order: 1),
            window(3, "B", order: 2),
            window(4, "C", order: 3),
        ]
        let result = tracker.update(
            with: snapshot(windows: windows, ax: [[1, 2], [3]], active: [4])
        )
        #expect(result == [
            group([1, 2]),
            group([3]),
            group([4], active: true),
        ])
        #expect(result.filter(\.isActive).map(\.windowIDs) == [[4]])
        #expect(tracker.rememberedWindowCount == 4)
    }

    @Test func rule1OverlapBetweenActiveAndAXShowsWindowOnceInActiveGroup() {
        var tracker = StageTracker()
        let windows = [
            window(1, "A", order: 0),
            window(2, "A", order: 1),
            window(3, "B", order: 2),
        ]
        let result = tracker.update(
            with: snapshot(windows: windows, ax: [[2, 3]], active: [1, 2])
        )
        #expect(result == [
            group([1, 2], active: true),
            group([3]),
        ])
        let allIDs = result.flatMap(\.windowIDs)
        #expect(allIDs.count == 3)
        #expect(Set(allIDs).count == 3)
    }

    @Test func rule1IgnoresUnknownAndOtherSpaceIdsAndDropsEmptyStages() {
        var tracker = StageTracker()
        let windows = [
            window(1, "A", order: 0),
            window(2, "B", space: otherSpace, order: 1),
            window(3, "C", order: 2),
        ]
        let result = tracker.update(
            with: snapshot(windows: windows, ax: [[2], [99], [1, 3, 42]])
        )
        #expect(result == [group([1, 3])])
        #expect(tracker.rememberedWindowCount == 2)
    }

    @Test func rule1DuplicateIdsAreDeduplicatedFirstWinsAcrossStages() {
        var tracker = StageTracker()
        let windows = [
            window(1, "A", order: 0),
            window(2, "A", order: 1),
            window(3, "B", order: 2),
            window(4, "C", order: 3),
        ]
        let result = tracker.update(
            with: snapshot(windows: windows, ax: [[1, 2, 2], [2, 3, 1]])
        )
        #expect(result == [
            group([1, 2]),
            group([3]),
            group([4]),
        ])
    }

    @Test func rule2OverflowStageIsRememberedWhenAXOmitsIt() {
        var tracker = StageTracker()
        let windows = [
            window(1, "A", order: 0),
            window(2, "B", order: 1),
        ]
        let first = tracker.update(with: snapshot(windows: windows, ax: [[1, 2]]))
        #expect(first == [group([1, 2])])

        let second = tracker.update(with: snapshot(windows: windows))
        #expect(second == [group([1, 2])])
        #expect(tracker.rememberedWindowCount == 2)
    }

    @Test func rule2RemovesGoneWindowFromRememberedStage() {
        var tracker = StageTracker()
        let before = [
            window(1, "A", order: 0),
            window(2, "A", order: 1),
            window(3, "A", order: 2),
        ]
        _ = tracker.update(with: snapshot(windows: before, ax: [[1, 2, 3]]))
        #expect(tracker.rememberedWindowCount == 3)

        let after = [
            window(1, "A", order: 0),
            window(3, "A", order: 1),
        ]
        let result = tracker.update(with: snapshot(windows: after))
        #expect(result == [group([1, 3])])
        #expect(tracker.rememberedWindowCount == 2)
    }

    @Test func rule2RemainderAfterWindowIsClaimedByNewAXStage() {
        var tracker = StageTracker()
        let windows = [
            window(1, "A", order: 0),
            window(2, "A", order: 1),
            window(3, "B", order: 2),
        ]
        _ = tracker.update(with: snapshot(windows: windows, ax: [[1, 2, 3]]))

        let result = tracker.update(with: snapshot(windows: windows, ax: [[2, 3]]))
        #expect(result == [
            group([1]),
            group([2, 3]),
        ])
        #expect(tracker.rememberedWindowCount == 3)
    }

    @Test func rule3NeverSeenWindowsGroupedPerAppAndNotRemembered() {
        var tracker = StageTracker()
        let windows = [
            window(1, "A", order: 0),
            window(2, "A", order: 1),
            window(3, "B", order: 2),
            window(4, "A", order: 3),
        ]
        let result = tracker.update(with: snapshot(windows: windows))
        #expect(result == [
            group([1, 2, 4]),
            group([3]),
        ])
        #expect(result.allSatisfy { !$0.isActive })
        #expect(tracker.rememberedWindowCount == 0)

        // Still not remembered on a repeat with the same input.
        let again = tracker.update(with: snapshot(windows: windows))
        #expect(again == result)
        #expect(tracker.rememberedWindowCount == 0)
    }

    @Test func noActiveStageMeansNoActiveGroup() {
        var tracker = StageTracker()
        let windows = [
            window(1, "A", order: 0),
            window(2, "B", order: 1),
        ]
        let empty = tracker.update(with: snapshot(windows: windows, ax: [[1]], active: []))
        #expect(empty == [group([1]), group([2])])
        #expect(empty.allSatisfy { !$0.isActive })

        let unknownOnly = tracker.update(with: snapshot(windows: windows, ax: [[1]], active: [99]))
        #expect(unknownOnly.allSatisfy { !$0.isActive })
        #expect(unknownOnly == [group([1]), group([2])])
    }

    @Test func fullScreenSpaceHasItsWindowActiveAndKeepsMemory() {
        var tracker = StageTracker()
        let windows = [
            window(1, "A", order: 0),
            window(2, "B", order: 1),
        ]
        let shown = tracker.update(with: snapshot(windows: windows, ax: [[1, 2]]))
        #expect(shown == [group([1, 2])])

        // Full-screen Space: its window is the active stage; the user Space windows are still known.
        let fullScreenWindows = windows + [window(9, "F", space: 5, order: 2)]
        let fullScreen = tracker.update(with: snapshot(
            windows: fullScreenWindows,
            active: [9],
            space: 5,
            fullScreen: true
        ))
        #expect(fullScreen == [group([9], active: true)])
        #expect(tracker.rememberedWindowCount == 2)

        // Back on the user Space with no AX information: the remembered grouping returns.
        let restored = tracker.update(with: snapshot(windows: windows))
        #expect(restored == [group([1, 2])])
    }

    @Test func fullScreenSnapshotStillPrunesGoneWindows() {
        var tracker = StageTracker()
        let windows = [
            window(1, "A", order: 0),
            window(2, "A", order: 1),
        ]
        _ = tracker.update(with: snapshot(windows: windows, ax: [[1, 2]]))
        #expect(tracker.rememberedWindowCount == 2)

        let fullScreen = tracker.update(with: snapshot(
            windows: [window(1, "A", order: 0)],
            space: 5,
            fullScreen: true
        ))
        #expect(fullScreen.isEmpty)
        #expect(tracker.rememberedWindowCount == 1)
    }

    @Test func switchingSpaceAndBackKeepsMemoryOfFirstSpace() {
        var tracker = StageTracker()
        let windows = [
            window(1, "A", order: 0),
            window(2, "A", order: 1),
            window(4, "C", space: otherSpace, order: 0),
            window(5, "C", space: otherSpace, order: 1),
        ]

        let onFirst = tracker.update(with: snapshot(windows: windows, ax: [[1, 2]], space: userSpace))
        #expect(onFirst == [group([1, 2])])

        let onSecond = tracker.update(with: snapshot(windows: windows, ax: [[4, 5]], space: otherSpace))
        #expect(onSecond == [group([4, 5])])
        #expect(tracker.rememberedWindowCount == 4)

        let backOnFirst = tracker.update(with: snapshot(windows: windows, space: userSpace))
        #expect(backOnFirst == [group([1, 2])])
    }

    @Test func windowMovedFromAnotherSpaceKeepsTokenButFormsOwnGroup() {
        var tracker = StageTracker()
        let initial = [
            window(1, "A", order: 0),
            window(2, "A", order: 1),
        ]
        _ = tracker.update(with: snapshot(windows: initial, ax: [[1, 2]]))

        let moved = [
            window(1, "A", order: 0),
            window(2, "A", space: otherSpace, order: 0),
        ]
        let onFirst = tracker.update(with: snapshot(windows: moved, space: userSpace))
        #expect(onFirst == [group([1])])

        let onSecond = tracker.update(with: snapshot(windows: moved, space: otherSpace))
        #expect(onSecond == [group([2])])
    }

    @Test func minimizedWindowIsExcludedButRejoinsRememberedGroupWhenRestored() {
        var tracker = StageTracker()
        let minimizedNow = [
            window(1, "A", order: 0),
            window(2, "A", order: 1, minimized: true),
        ]
        let hidden = tracker.update(with: snapshot(windows: minimizedNow, ax: [[1, 2]]))
        #expect(hidden == [group([1])])
        #expect(tracker.rememberedWindowCount == 2)

        let restored = [
            window(1, "A", order: 0),
            window(2, "A", order: 1),
        ]
        let shown = tracker.update(with: snapshot(windows: restored))
        #expect(shown == [group([1, 2])])
    }

    @Test func minimizedWindowNeverSeenInAStageIsSkipped() {
        var tracker = StageTracker()
        let windows = [
            window(1, "A", order: 0),
            window(3, "B", order: 1, minimized: true),
        ]
        let result = tracker.update(with: snapshot(windows: windows))
        #expect(result == [group([1])])
        #expect(tracker.rememberedWindowCount == 0)

        let onlyMinimized = tracker.update(with: snapshot(
            windows: [window(3, "B", order: 0, minimized: true)]
        ))
        #expect(onlyMinimized.isEmpty)
    }

    @Test func outputOrderingSortsWindowsByOrderThenIdAndGroupsByFrontmostWindow() {
        var tracker = StageTracker()
        let windows = [
            window(10, "A", order: 2),
            window(7, "A", order: 1),
            window(5, "A", order: 2),
            window(3, "B", order: 0),
            window(1, "C", order: 9),
            window(2, "C", order: 4),
        ]
        let result = tracker.update(
            with: snapshot(windows: windows, ax: [[10, 7, 5, 3], [1, 2]])
        )
        // Group one has the frontmost window (3, order 0). Group two's frontmost is 2 (order 4),
        // which is smaller by id than 3 but must still sort after by order.
        #expect(result == [
            group([3, 7, 5, 10]),
            group([2, 1]),
        ])
    }

    @Test func duplicateWindowIdsInInventoryAreTolerated() {
        var tracker = StageTracker()
        let windows = [
            window(1, "A", order: 0),
            window(1, "A", order: 0),
        ]
        let result = tracker.update(with: snapshot(windows: windows, ax: [[1]]))
        #expect(result == [group([1])])
        #expect(tracker.rememberedWindowCount == 1)
    }

    @Test func resetClearsRememberedMembership() {
        var tracker = StageTracker()
        let windows = [
            window(1, "A", order: 0),
            window(2, "B", order: 1),
        ]
        _ = tracker.update(with: snapshot(windows: windows, ax: [[1, 2]]))
        #expect(tracker.rememberedWindowCount == 2)

        tracker.reset()
        #expect(tracker.rememberedWindowCount == 0)

        let result = tracker.update(with: snapshot(windows: windows))
        #expect(result == [group([1]), group([2])])
    }

    @Test func remembersStagesPerSpaceAndFlagsMergedReadings() {
        func win(_ id: WindowID, _ app: AppID, space: SpaceID) -> WindowInfo {
            WindowInfo(id: id, appID: app, appName: app, spaceID: space, order: Int(id))
        }
        let windows = [win(1, "a", space: 1), win(2, "b", space: 1), win(3, "c", space: 1), win(9, "z", space: 2)]
        var tracker = StageTracker()
        _ = tracker.update(with: SystemSnapshot(
            currentSpaceID: 1, windows: windows, axStages: [[3]], activeStage: [1, 2]))
        _ = tracker.update(with: SystemSnapshot(currentSpaceID: 2, windows: windows, activeStage: [9]))

        let blob = SystemSnapshot(currentSpaceID: 1, windows: windows, activeStage: [1, 2, 3])
        #expect(tracker.mergesRememberedStages(blob))
        let remembered = tracker.rememberedStages(for: blob)
        #expect(remembered?.active == [1, 2])
        #expect(remembered?.parked == [[3]])
        #expect(tracker.rememberedStages(for: blob, activeHint: 3)?.active == [3])

        let fine = SystemSnapshot(currentSpaceID: 1, windows: windows, axStages: [[3]], activeStage: [1, 2])
        #expect(!tracker.mergesRememberedStages(fine))
        #expect(StageTracker().rememberedStages(for: blob) == nil)
    }

    // MARK: Rule 3a: Stage Manager off

    @Test func rule3aWithoutStageManagerEachAppIsOneGroupAndMemoryStays() {
        var tracker = StageTracker()
        let windows = [
            window(1, "A", order: 0), window(2, "A", order: 2),
            window(3, "B", order: 1), window(4, "C", order: 3),
            window(5, "C", order: 4, minimized: true),
        ]
        // Stage Manager on: stage [1,3] active, [2] parked, 4 never seen (own group).
        _ = tracker.update(with: snapshot(windows: windows, ax: [[2]], active: [1, 3]))

        // Off: one group per app, the frontmost app's group active, minimized windows left out.
        var off = snapshot(windows: windows, active: [1, 2])
        off.stageManagerEnabled = false
        #expect(tracker.update(with: off) == [group([1, 2], active: true), group([3]), group([4])])
        #expect(!tracker.mergesRememberedStages(off))

        // On again, with only stage [4] reported: the others keep the stages from before.
        let on = snapshot(windows: windows, active: [4])
        let result = tracker.update(with: on)
        #expect(Set(result) == [group([4], active: true), group([1, 3]), group([2])])
    }

    @Test func rule3aWithoutStageManagerNoStagesElsewhere() {
        var tracker = StageTracker()
        let windows = [
            window(1, "A", order: 0), window(2, "B", order: 1),
            window(3, "A", space: otherSpace, order: 0), window(4, "B", space: otherSpace, order: 1),
        ]
        _ = tracker.update(with: snapshot(windows: windows, active: [3, 4], space: otherSpace))
        var back = snapshot(windows: windows, active: [1, 2])
        #expect(tracker.rememberedStagesElsewhere(in: back) == [[3, 4]])
        back.stageManagerEnabled = false
        #expect(tracker.rememberedStagesElsewhere(in: back).isEmpty)
    }
}

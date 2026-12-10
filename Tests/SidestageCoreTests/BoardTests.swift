import Foundation
import Testing
@testable import SidestageCore

/// Rule 29: which window stands in which column, above or below the line, and in what order.
@Suite struct BoardTests {
    private func window(
        _ id: WindowID, _ app: AppID, space: SpaceID, order: Int = 0, minimized: Bool = false,
        fullScreen: Bool = false
    ) -> WindowInfo {
        WindowInfo(
            id: id, appID: app, appName: app, spaceID: space, spaceKind: fullScreen ? .fullscreen : .user,
            order: order, isMinimized: minimized)
    }

    /// Without Stage Manager (rule 3a): the windows of each app form its item, `active` are the
    /// windows of the frontmost app.
    private func snapshot(
        _ windows: [WindowInfo], active: [WindowID], front: [AppID], spaces: [SpaceID],
        fullScreenSpaces: Set<SpaceID> = [], loose: [WindowInfo] = []
    ) -> SystemSnapshot {
        SystemSnapshot(
            currentSpaceID: 1, windows: windows, activeStage: active, appFrontOrder: front,
            spaceOrder: spaces, looseWindows: loose, stageManagerEnabled: false,
            fullScreenSpaces: fullScreenSpaces)
    }

    /// The board as the engine and the builder make it. Room for one large item and no small
    /// one unless set: only the active item is drawn, every other one is hidden.
    private func board(
        _ snapshot: SystemSnapshot, grouped: Bool = false, large: Int = 1, small: Int = 0,
        loose: Bool = true, order: [AppID] = []
    ) -> Board {
        let settings = SidestageSettings(
            showLooseWindows: loose, groupByDesktop: grouped, largeCount: large, smallCount: small,
            order: order.map { ItemKey($0) })
        var engine = StripEngine()
        let output = engine.update(snapshot: snapshot, settings: settings)
        return BoardBuilder.build(
            output: output, snapshot: snapshot, settings: settings, order: output.order ?? settings.order)
    }

    private func ids(_ windows: [WindowInfo]) -> [WindowID] { windows.map(\.id) }

    @Test func oneListEveryWindowOfAnItemIsOnTheSameSideOfTheLine() {
        // Chrome is in use: two windows here, one on desktop 3. Notes and Music are not drawn.
        let snap = snapshot(
            [
                window(1, "chrome", space: 1, order: 0), window(2, "chrome", space: 1, order: 1),
                window(3, "notes", space: 1, order: 2), window(4, "chrome", space: 3),
                window(5, "music", space: 3, order: 1),
            ],
            active: [1, 2], front: ["chrome", "notes", "music"], spaces: [1, 2, 3])
        let result = board(snap)
        #expect(result.columns.map(\.spaceID) == [1, 2, 3])
        #expect(ids(result.columns[0].shown) == [1, 2])
        #expect(ids(result.columns[0].hidden) == [3])
        #expect(result.columns[1].shown.isEmpty && result.columns[1].hidden.isEmpty)
        #expect(ids(result.columns[2].shown) == [4])
        #expect(ids(result.columns[2].hidden) == [5])
        #expect(result.appsWithWindows == ["chrome", "notes", "music"])
    }

    @Test func withRoomForEveryItemNothingIsBelowTheLine() {
        let snap = snapshot(
            [window(1, "chrome", space: 1), window(3, "notes", space: 1, order: 1), window(5, "music", space: 2)],
            active: [1], front: ["chrome", "notes", "music"], spaces: [1, 2])
        let result = board(snap, large: 6, small: 6)
        #expect(result.columns.allSatisfy { $0.hidden.isEmpty })
        #expect(ids(result.columns[0].shown) == [1, 3])
    }

    @Test func groupedByDesktopAnAppCanBeOnBothSidesOfTheLine() {
        // Chrome's item of this desktop is in use; its item of desktop 2 is not drawn.
        let snap = snapshot(
            [window(1, "chrome", space: 1), window(4, "chrome", space: 2)],
            active: [1], front: ["chrome"], spaces: [1, 2])
        let result = board(snap, grouped: true)
        #expect(ids(result.columns[0].shown) == [1])
        #expect(ids(result.columns[1].hidden) == [4])
        #expect(result.columns[1].shown.isEmpty)
    }

    @Test func aFullScreenWindowIsNeverBelowTheLineAndItsSpaceHasNoNumber() {
        // Space 9 is Mail in full screen, desktop 2 is empty: it still counts.
        let snap = snapshot(
            [
                window(1, "chrome", space: 1), window(7, "mail", space: 9, fullScreen: true),
                window(5, "music", space: 3),
            ],
            active: [1], front: ["chrome", "mail", "music"], spaces: [1, 9, 2, 3], fullScreenSpaces: [9])
        let result = board(snap)
        #expect(result.columns.map(\.kind) == [.user, .fullscreen, .user, .user])
        #expect(result.columns.map(\.desktopNumber) == [1, nil, 2, 3])
        #expect(result.columns.map(\.isCurrent) == [true, false, false, false])
        #expect(ids(result.columns[1].shown) == [7])
        #expect(ids(result.columns[3].hidden) == [5])
    }

    @Test func aFullScreenSpaceWithoutAWindowIsNoDesktop() {
        let snap = snapshot(
            [window(1, "chrome", space: 1)], active: [1], front: ["chrome"], spaces: [1, 9, 2],
            fullScreenSpaces: [9])
        #expect(board(snap).columns.map(\.desktopNumber) == [1, nil, 2])
    }

    @Test func aMinimizedWindowFollowsTheItemOfItsApp() {
        let snap = snapshot(
            [
                window(1, "chrome", space: 1), window(2, "chrome", space: 1, order: 1, minimized: true),
                window(3, "notes", space: 1, order: 2), window(6, "notes", space: 1, order: 3, minimized: true),
            ],
            active: [1], front: ["chrome", "notes"], spaces: [1])
        let result = board(snap)
        #expect(ids(result.columns[0].shown) == [1, 2])
        #expect(ids(result.columns[0].hidden) == [3, 6])
    }

    @Test func looseWindowsStandLastAboveTheLineWhileTheStripShowsThem() {
        let panel = window(20, "raycast", space: 1)
        let snap = snapshot(
            [window(1, "chrome", space: 1), window(3, "notes", space: 1, order: 1)],
            active: [1], front: ["chrome", "notes"], spaces: [1], loose: [panel])
        let shown = board(snap)
        #expect(ids(shown.columns[0].shown) == [1, 20])
        #expect(shown.appsWithWindows.contains("raycast"))
        let off = board(snap, loose: false)
        #expect(ids(off.columns[0].shown) == [1])
        #expect(ids(off.columns[0].hidden) == [3, 20])
    }

    @Test func windowsStandInTheFixedOrderFrontToBackWithinAnApp() {
        // The order says notes, chrome; a key without a place comes last.
        let snap = snapshot(
            [
                window(1, "chrome", space: 1, order: 0), window(2, "chrome", space: 1, order: 2),
                window(3, "notes", space: 1, order: 1), window(8, "zed", space: 1, order: 3),
                window(4, "chrome", space: 2, order: 1), window(5, "notes", space: 2, order: 0),
            ],
            active: [1, 2], front: ["chrome", "notes", "zed"], spaces: [1, 2])
        let result = board(snap, large: 6, small: 6, order: ["notes", "chrome"])
        #expect(ids(result.columns[0].shown) == [3, 1, 2, 8])
        #expect(ids(result.columns[1].shown) == [5, 4])
    }

    @Test func aSpaceMissingFromTheOrderStillHasAColumn() {
        let snap = snapshot(
            [window(1, "chrome", space: 1), window(4, "notes", space: 7)],
            active: [1], front: ["chrome", "notes"], spaces: [])
        let result = board(snap, large: 6)
        #expect(result.columns.map(\.spaceID) == [1, 7])
        #expect(result.columns.map(\.desktopNumber) == [1, 2])
    }
}

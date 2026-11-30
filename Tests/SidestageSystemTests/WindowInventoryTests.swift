import AppKit
import Testing
import SidestageCore
@testable import SidestageSystem

private func space(_ id: UInt64, _ type: Int, fsWid: UInt32? = nil, pid: Int32? = nil) -> [String: Any] {
    var d: [String: Any] = ["id64": NSNumber(value: id), "type": NSNumber(value: type)]
    if let fsWid { d["fs_wid"] = NSNumber(value: fsWid) }
    if let pid { d["pid"] = NSNumber(value: pid) }
    return d
}

private func row(_ id: WindowID, pid: pid_t = 100, level: Int32 = 0, parent: WindowID = 0,
                 tags: UInt64 = 0x1, attrs: UInt64 = 0x2) -> WindowServerRow {
    WindowServerRow(windowID: id, pid: pid, level: level, parentID: parent, tags: tags, attributes: attrs)
}

private func userSpace(_ id: UInt64, _ index: Int) -> SpaceDescriptor {
    SpaceDescriptor(id: id, kind: .user, userIndex: index, fullscreenWindowID: nil, fullscreenPID: nil,
                    displayIdentifier: nil, isCurrentOnDisplay: false)
}

private let app = AppDescriptor(appID: "com.x", name: "X")

@Suite("InventoryTopology")
struct InventoryTopologyTests {
    @Test func parsesDisplays() {
        let displays: [[String: Any]] = [
            ["Display Identifier": "A", "Current Space": ["id64": NSNumber(value: 1)],
             "Spaces": [space(5, 0), space(1, 0), space(179, 4, fsWid: 5902, pid: 657), space(7, 2), space(5, 0)]],
            ["Display Identifier": "B", "Current Space": ["id64": NSNumber(value: 9)],
             "Spaces": [space(9, 0), space(0, 0)]],
        ]
        let r = SpaceTopology.parse(displays)
        #expect(r.map(\.id) == [5, 1, 179, 9])
        #expect(r.map(\.userIndex) == [1, 2, nil, 3])
        #expect(r[2].kind == .fullscreen)
        #expect(r[2].fullscreenWindowID == 5902)
        #expect(r[2].fullscreenPID == 657)
        #expect(r[0].fullscreenWindowID == nil)
        #expect(r.map(\.isCurrentOnDisplay) == [false, true, false, true])
        #expect(r[3].displayIdentifier == "B")
    }
}

@Suite("InventoryFilter")
struct InventoryFilterTests {
    @Test func realWindow() {
        #expect(WindowFilter.isRealWindow(row(1)))
        #expect(!WindowFilter.isRealWindow(row(1, level: 3)))
        // Telephone's incoming-call window (observed values): no real window, a floating panel.
        let call = row(1, level: 3, tags: 0x1_004c_2002, attrs: 0x3)
        #expect(!WindowFilter.isRealWindow(call) && WindowFilter.isFloatingPanel(call))
        // Chrome's unused Picture in Picture panel is not shown.
        #expect(!WindowFilter.isFloatingPanel(row(1, level: 3, tags: 0x1_0008_0c01, attrs: 0x1)))
        #expect(!WindowFilter.isFloatingPanel(row(1, level: 0, attrs: 0x3)))
        // Webex's ringing banner sits at the status level.
        #expect(WindowFilter.isFloatingPanel(row(1, level: 25, tags: 0x2001_004c_2802, attrs: 0x2)))
        #expect(!WindowFilter.isFloatingPanel(row(1, level: 26, attrs: 0x3)))
        #expect(!WindowFilter.isFloatingPanel(row(1, level: 3, parent: 4, attrs: 0x3)))
        #expect(!WindowFilter.isRealWindow(row(1, parent: 4)))
        #expect(WindowFilter.isRealWindow(row(1, tags: 0x0400_0000_0000_0000 | 0x1, attrs: 0)))
        // Webex's call window while another desktop is shown: level 0, but no ordinary window.
        let away = row(1, level: 0, tags: 0x1_804c_2002, attrs: 0x2)
        #expect(!WindowFilter.isRealWindow(away) && WindowFilter.isPanelAtNormalLevel(away))
        #expect(!WindowFilter.isPanelAtNormalLevel(row(1)))
        #expect(!WindowFilter.isRealWindow(row(1, tags: 0)))
    }
    @Test func minimized() {
        let r = row(1, tags: (1 << 60) | 0x1, attrs: 0)
        #expect(WindowFilter.isMinimizedRealWindow(r))
        #expect(!WindowFilter.isRealWindow(r))
    }
}

@Suite("InventoryAssemble")
struct InventoryAssembleTests {
    @Test func ordersMinimizedAndIneligible() {
        let rows: [WindowID: WindowServerRow] = [
            1: row(1), 2: row(2), 3: row(3, pid: 999), 4: row(4, tags: (1 << 60) | 0x1, attrs: 0),
        ]
        let w = SystemWindowInventory.assemble(
            spaces: [userSpace(10, 1)], currentSpaceID: 10, visibleIDs: [10: [1, 3, 2]],
            allIDs: [10: [1, 3, 2, 4]], rows: rows, apps: [100: app])
        #expect(w.map(\.id) == [1, 2, 4])
        #expect(w.map(\.order) == [0, 1, 2])
        #expect(w.map(\.isMinimized) == [false, false, true])
        #expect(w.allSatisfy { $0.spaceIndex == 1 && $0.title == nil })
    }

    @Test func fullscreenAndDuplicates() {
        let fs = SpaceDescriptor(id: 20, kind: .fullscreen, userIndex: nil, fullscreenWindowID: 50,
                                 fullscreenPID: 100, displayIdentifier: nil, isCurrentOnDisplay: false)
        let rows: [WindowID: WindowServerRow] = [1: row(1), 2: row(2)]
        let w = SystemWindowInventory.assemble(
            spaces: [userSpace(10, 1), fs, userSpace(11, 2)], currentSpaceID: 11,
            visibleIDs: [10: [1], 11: [1, 2], 20: [2]], allIDs: [:], rows: rows, apps: [100: app])
        #expect(w.map(\.id) == [1, 2, 50])
        #expect(w[0].spaceID == 11)
        #expect(w[0].spaceIndex == 2)
        #expect(w[2].spaceKind == .fullscreen)
        #expect(w[2].order == 0)
        #expect(w[2].spaceIndex == nil)
    }
}

@Suite("InventoryTitleCache")
struct InventoryTitleCacheTests {
    @Test func recordAndPrune() {
        var c = WindowTitleCache()
        c.record("A", for: 1)
        c.record("  \n", for: 2)
        c.record(nil, for: 3)
        c.record("", for: 4)
        #expect(c.count == 1)
        c.record("B", for: 1)
        #expect(c.title(for: 1) == "B")
        c.prune(keeping: [9])
        #expect(c.count == 0)
    }
}

@Suite("InventoryLive")
@MainActor
struct InventoryLiveTests {
    @Test func smoke() {
        let inv = SystemWindowInventory()
        #expect(inv.currentSpace() != nil)
        let w = inv.allWindows()
        #expect(Set(w.map(\.id)).count == w.count)
        let nonMin = Dictionary(grouping: w.filter { !$0.isMinimized }, by: \.spaceID)
        for (_, ws) in nonMin {
            #expect(ws.map(\.order).sorted() == Array(0..<ws.count))
        }
    }
}

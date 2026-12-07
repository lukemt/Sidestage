import Foundation
import SidestageCore
import Testing
@testable import SidestageSystem

@Suite("Dock apps source")
struct DockAppsSourceTests {
    @Test func readsBundleIDsInDockOrder() {
        let value: [[String: Any]] = [
            ["tile-type": "file-tile", "tile-data": ["bundle-identifier": "com.google.Chrome", "file-label": "Chrome"]],
            ["tile-type": "spacer-tile", "tile-data": [String: Any]()],
            ["tile-type": "file-tile", "tile-data": ["bundle-identifier": ""]],
            ["tile-type": "file-tile", "tile-data": ["bundle-identifier": "md.obsidian"]],
            ["tile-type": "file-tile"],
        ]
        #expect(SystemDockAppsSource.bundleIDs(in: value) == ["com.google.Chrome", "md.obsidian"])
    }

    @Test func anythingElseIsEmpty() {
        #expect(SystemDockAppsSource.bundleIDs(in: nil).isEmpty)
        #expect(SystemDockAppsSource.bundleIDs(in: "nonsense").isEmpty)
        #expect(SystemDockAppsSource.bundleIDs(in: [1, 2, 3]).isEmpty)
    }

    @Test func placementFromTheDocksPreferences() {
        #expect(SystemDockAppsSource.placement(orientation: "left", autohide: NSNumber(value: true))
            == DockPlacement(side: .left, autohides: true))
        #expect(SystemDockAppsSource.placement(orientation: "right", autohide: NSNumber(value: 0))
            == DockPlacement(side: .right, autohides: false))
        // Keys the user never set: at the bottom, always there.
        #expect(SystemDockAppsSource.placement(orientation: nil, autohide: nil) == DockPlacement())
        #expect(SystemDockAppsSource.placement(orientation: "diagonal", autohide: "yes") == DockPlacement())
    }
}

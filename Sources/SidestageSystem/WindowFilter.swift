import Foundation

enum WindowFilter {
    private static let visibleAttribute: UInt64 = 0x2
    private static let realTag: UInt64 = 0x0400_0000_0000_0000  // bit 58
    private static let minimizedTag: UInt64 = 1 << 60

    private static func hasWindowTags(_ tags: UInt64) -> Bool {
        tags & 0x1 != 0 || (tags & 0x2 != 0 && tags & 0x8000_0000 != 0)
    }

    static func isRealWindow(_ row: WindowServerRow) -> Bool {
        isWindowAtNormalLevel(row) && row.tags & documentTag != 0
    }

    private static let documentTag: UInt64 = 0x1
    /// Set by `NSWindow.CollectionBehavior.moveToActiveSpace` (spike S17).
    private static let moveToActiveSpaceTag: UInt64 = 0x2_0000_0000  // bit 33

    /// macOS brings the window to the desktop being shown when its app is activated.
    static func followsActiveSpace(_ row: WindowServerRow) -> Bool {
        row.tags & moveToActiveSpaceTag != 0
    }

    private static func isWindowAtNormalLevel(_ row: WindowServerRow) -> Bool {
        row.parentID == 0 && row.level == 0
            && (row.attributes & visibleAttribute != 0 || row.tags & realTag != 0)
            && hasWindowTags(row.tags)
    }

    /// A panel that sits at the normal level for the moment. Webex's call window (tags
    /// 0x1804c2002) is at level 8 on the desktop being shown and at level 0, with the same tags,
    /// while another desktop is shown. It has no stage and App Exposé does not list it. Every
    /// ordinary window seen so far has tag bit 0x1; this kind has not.
    static func isPanelAtNormalLevel(_ row: WindowServerRow) -> Bool {
        isWindowAtNormalLevel(row) && row.tags & documentTag == 0
    }

    /// A shown top-level window above the normal level and up to the status level (floating 3,
    /// modal panel 8, utility 19, status 25): for example an incoming-call window. Observed on
    /// macOS 26.7.1: Telephone's call window level 3, attributes 0x3, tags 0x1004c2002; Webex's
    /// ringing banner level 25 and its call window level 8. Hidden panels of that kind
    /// (Chrome's Picture in Picture while unused) have attribute 0x2 clear.
    static func isFloatingPanel(_ row: WindowServerRow) -> Bool {
        row.parentID == 0 && (1...25).contains(row.level) && row.attributes & visibleAttribute != 0
    }

    /// The minimized tag (bit 60) is provisional and untested (DESIGN.md "Open").
    static func isMinimizedRealWindow(_ row: WindowServerRow) -> Bool {
        row.parentID == 0 && row.level == 0 && row.tags & minimizedTag != 0
            && hasWindowTags(row.tags)
    }
}

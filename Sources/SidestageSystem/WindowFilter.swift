import Foundation

enum WindowFilter {
    private static let visibleAttribute: UInt64 = 0x2
    private static let realTag: UInt64 = 0x0400_0000_0000_0000  // bit 58
    private static let minimizedTag: UInt64 = 1 << 60

    private static func hasWindowTags(_ tags: UInt64) -> Bool {
        tags & 0x1 != 0 || (tags & 0x2 != 0 && tags & 0x8000_0000 != 0)
    }

    static func isRealWindow(_ row: WindowServerRow) -> Bool {
        row.parentID == 0 && row.level == 0
            && (row.attributes & visibleAttribute != 0 || row.tags & realTag != 0)
            && hasWindowTags(row.tags)
    }

    /// The minimized tag (bit 60) is provisional and untested (DESIGN.md "Open").
    static func isMinimizedRealWindow(_ row: WindowServerRow) -> Bool {
        row.parentID == 0 && row.level == 0 && row.tags & minimizedTag != 0
            && hasWindowTags(row.tags)
    }
}

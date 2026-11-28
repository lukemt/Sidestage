import CoreGraphics
import Foundation

/// Detects Mission Control and App Exposé. While either is showing, every window of the Space is
/// on screen at once, so stage readings taken then are meaningless and must be ignored.
public enum OverviewDetector {
    /// The Dock draws both overviews in a full-screen window at this level; it has no such window
    /// otherwise (the Dock bar itself is at level 20). Observed on macOS 26.7.1.
    static let overviewLayer = 18

    public static var isShowing: Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else { return false }
        return list.contains { entry in
            (entry[kCGWindowLayer as String] as? Int) == overviewLayer
                && (entry[kCGWindowOwnerName as String] as? String) == "Dock"
        }
    }
}

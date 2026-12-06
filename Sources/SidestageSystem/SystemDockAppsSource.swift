import Foundation
import SidestageCore

/// The apps kept in the Dock, read from the Dock's preferences. Needs no permission.
@MainActor
public final class SystemDockAppsSource: DockAppsSource {
    public init() {}

    public func persistentAppIDs() -> [AppID] {
        Self.bundleIDs(in: CFPreferencesCopyAppValue("persistent-apps" as CFString, "com.apple.dock" as CFString))
    }

    /// The bundle ids in the value of the Dock's `persistent-apps` key, in Dock order.
    nonisolated static func bundleIDs(in value: Any?) -> [AppID] {
        guard let tiles = value as? [[String: Any]] else { return [] }
        return tiles
            .compactMap { ($0["tile-data"] as? [String: Any])?["bundle-identifier"] as? String }
            .filter { !$0.isEmpty && !$0.contains("+") }
    }
}

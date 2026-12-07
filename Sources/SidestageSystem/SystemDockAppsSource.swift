import Foundation
import SidestageCore

/// The apps kept in the Dock and the Dock's place, read from the Dock's preferences. Needs no
/// permission.
@MainActor
public final class SystemDockAppsSource: DockAppsSource, DockPlacementSource {
    private static let domain = "com.apple.dock" as CFString

    public init() {}

    /// Read for every snapshot, like Stage Manager's switch: nothing announces a change.
    public func dockPlacement() -> DockPlacement {
        CFPreferencesAppSynchronize(Self.domain)
        return Self.placement(
            orientation: CFPreferencesCopyAppValue("orientation" as CFString, Self.domain),
            autohide: CFPreferencesCopyAppValue("autohide" as CFString, Self.domain))
    }

    /// The Dock's place from the values of its `orientation` and `autohide` keys. A key the
    /// user never set is missing: the Dock is then at the bottom and does not hide.
    nonisolated static func placement(orientation: Any?, autohide: Any?) -> DockPlacement {
        DockPlacement(
            side: (orientation as? String).flatMap(DockSide.init(rawValue:)) ?? .bottom,
            autohides: (autohide as? NSNumber)?.boolValue ?? false)
    }

    public func persistentAppIDs() -> [AppID] {
        Self.bundleIDs(in: CFPreferencesCopyAppValue("persistent-apps" as CFString, Self.domain))
    }

    /// The bundle ids in the value of the Dock's `persistent-apps` key, in Dock order.
    nonisolated static func bundleIDs(in value: Any?) -> [AppID] {
        guard let tiles = value as? [[String: Any]] else { return [] }
        return tiles
            .compactMap { ($0["tile-data"] as? [String: Any])?["bundle-identifier"] as? String }
            .filter { !$0.isEmpty && !$0.contains("+") }
    }
}

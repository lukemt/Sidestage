// Cross-task app types: the service bundle the model is built from and the icon source.

import AppKit
import SidestageCore
import SidestageSystem

/// The system services the strip model drives. Real implementations come from
/// SidestageSystem; tests pass fakes conforming to the SidestageCore protocols.
struct StripServices {
    var inventory: WindowInventoryProvider
    var stageReader: StageReader
    var frontOrder: FrontOrderSource
    var activator: WindowActivator
    var expose: ExposeTrigger
    var events: WorkspaceEventSource
    /// Rule 13b; without one the Dock counts as at the bottom and always there.
    var dock: DockPlacementSource? = nil
}

/// Source of app icons rasterised for the strip.
@MainActor
protocol IconProviding: AnyObject {
    /// The icon of `appID` as a bitmap of `size` x `size` points at the display scale.
    /// Always returns an image (generic app icon when the app cannot be found).
    func icon(for appID: AppID, size: CGFloat) -> NSImage
}

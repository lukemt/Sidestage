// Immutable input to the core, captured by the system layer at one instant.

/// Everything the core needs to know about the system at one moment.
///
/// Invariants (the system layer guarantees them; the core must still tolerate violations
/// without crashing — unknown ids are ignored, duplicates resolved first-wins):
/// - `windows` holds every real window on every Space (inventory filter of DESIGN.md),
///   each `id` once.
/// - `axStages` are the parked stages AX reports for the current Space; each inner array is
///   the window ids of one stage. Overflow stages are missing from it.
/// - `activeStage` is the window ids of the active stage on the current Space; empty when
///   there is no active stage.
/// - `appFrontOrder` is the system front-to-back app order, frontmost first. Apps may be
///   missing from it.
/// - `stageManagerEnabled` false: there are no stages. `axStages` is empty and `activeStage`
///   holds the frontmost app's windows (DESIGN.md rule 3a).
public struct SystemSnapshot: Sendable, Hashable, Codable {
    public var currentSpaceID: SpaceID
    public var currentSpaceIsFullScreen: Bool
    public var windows: [WindowInfo]
    public var axStages: [[WindowID]]
    public var activeStage: [WindowID]
    public var appFrontOrder: [AppID]
    /// Every Space in Mission Control order (left to right, full-screen Spaces included).
    /// Empty when the system layer does not know it.
    public var spaceOrder: [SpaceID]
    /// Rule 17: windows without a stage, on any desktop, the current one first: real windows of
    /// apps that are not regular ones, and floating panels of any app. Never part of `windows`.
    public var looseWindows: [WindowInfo]
    /// Rule 3a: whether Stage Manager is on. True when the system layer cannot tell.
    public var stageManagerEnabled: Bool

    public init(
        currentSpaceID: SpaceID,
        currentSpaceIsFullScreen: Bool = false,
        windows: [WindowInfo] = [],
        axStages: [[WindowID]] = [],
        activeStage: [WindowID] = [],
        appFrontOrder: [AppID] = [],
        spaceOrder: [SpaceID] = [],
        looseWindows: [WindowInfo] = [],
        stageManagerEnabled: Bool = true
    ) {
        self.stageManagerEnabled = stageManagerEnabled
        self.looseWindows = looseWindows
        self.spaceOrder = spaceOrder
        self.currentSpaceID = currentSpaceID
        self.currentSpaceIsFullScreen = currentSpaceIsFullScreen
        self.windows = windows
        self.axStages = axStages
        self.activeStage = activeStage
        self.appFrontOrder = appFrontOrder
    }

    /// The first window with this id, if any.
    public func window(_ id: WindowID) -> WindowInfo? {
        windows.first { $0.id == id }
    }

    /// The window with this id among `windows` and `looseWindows`.
    public func anyWindow(_ id: WindowID) -> WindowInfo? {
        window(id) ?? looseWindows.first { $0.id == id }
    }

    /// Windows keyed by id (first occurrence wins on duplicates).
    public var windowsByID: [WindowID: WindowInfo] {
        Dictionary(windows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Windows whose `spaceID == currentSpaceID`, in `windows` order (minimized included).
    public var currentSpaceWindows: [WindowInfo] {
        windows.filter { $0.spaceID == currentSpaceID }
    }

    /// All windows of one app on every Space, in `windows` order (minimized included).
    public func windows(of appID: AppID) -> [WindowInfo] {
        windows.filter { $0.appID == appID }
    }

    /// The full-screen windows, in `windows` order.
    public var fullScreenWindows: [WindowInfo] {
        windows.filter { $0.spaceKind == .fullscreen }
    }

    /// Rule 18: the snapshot as the app items see it when full-screen windows are items of
    /// their own — the same, minus those windows.
    public func withoutFullScreenWindows() -> SystemSnapshot {
        var copy = self
        copy.windows.removeAll { $0.spaceKind == .fullscreen }
        return copy
    }

    /// Index of `appID` in `appFrontOrder` (0 = frontmost), or nil if absent.
    public func frontRank(of appID: AppID) -> Int? {
        appFrontOrder.firstIndex(of: appID)
    }
}

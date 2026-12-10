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
    /// The Spaces of `spaceOrder` that are full-screen Spaces; the others are desktops. A
    /// desktop without a window can only be told from one by this (rule 29).
    public var fullScreenSpaces: Set<SpaceID>
    /// Rule 17: windows without a stage, on any desktop, the current one first: real windows of
    /// apps that are not regular ones, and floating panels of any app. Never part of `windows`.
    public var looseWindows: [WindowInfo]
    /// Rule 3a: whether Stage Manager is on. True when the system layer cannot tell.
    public var stageManagerEnabled: Bool
    /// Rule 13b: where the Dock is. The system's defaults when the system layer cannot tell.
    public var dock: DockPlacement

    public init(
        currentSpaceID: SpaceID,
        currentSpaceIsFullScreen: Bool = false,
        windows: [WindowInfo] = [],
        axStages: [[WindowID]] = [],
        activeStage: [WindowID] = [],
        appFrontOrder: [AppID] = [],
        spaceOrder: [SpaceID] = [],
        looseWindows: [WindowInfo] = [],
        stageManagerEnabled: Bool = true,
        dock: DockPlacement = DockPlacement(),
        fullScreenSpaces: Set<SpaceID> = []
    ) {
        self.fullScreenSpaces = fullScreenSpaces
        self.stageManagerEnabled = stageManagerEnabled
        self.dock = dock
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

    /// Rule 9, one group per desktop: a window that follows the desktop being shown
    /// (`followsActiveSpace`) counts on the desktop of its app's other windows, behind them,
    /// so the app does not get a second item wherever the user happens to be. Unchanged while
    /// one of those windows shares its desktop, or when the app has no other desktop window.
    public func homingFollowers() -> SystemSnapshot {
        guard windows.contains(where: \.followsActiveSpace) else { return self }
        var copy = self
        for index in windows.indices where windows[index].followsActiveSpace && windows[index].spaceKind == .user {
            let follower = windows[index]
            let others = windows.filter {
                $0.appID == follower.appID && !$0.followsActiveSpace && $0.spaceKind == .user
            }
            guard !others.contains(where: { $0.spaceID == follower.spaceID }),
                  let home = others.min(by: {
                      ($0.spaceIndex ?? Int.max, $0.spaceID, $0.order, $0.id)
                          < ($1.spaceIndex ?? Int.max, $1.spaceID, $1.order, $1.id)
                  })
            else { continue }
            copy.windows[index].spaceID = home.spaceID
            copy.windows[index].spaceIndex = home.spaceIndex
            copy.windows[index].order = (windows.filter { $0.spaceID == home.spaceID }.map(\.order).max() ?? 0) + 1
        }
        return copy
    }
}

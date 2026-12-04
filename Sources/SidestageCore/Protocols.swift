// Interfaces the future SidestageSystem layer implements. Declarations only; the core never
// calls them. All are main-actor isolated because AX, NSWorkspace and window-server calls are
// made from the main thread.

/// Description of a Space.
public struct SpaceInfo: Sendable, Hashable, Codable {
    public var id: SpaceID
    public var kind: SpaceKind

    public init(id: SpaceID, kind: SpaceKind) {
        self.id = id
        self.kind = kind
    }
}

/// Spaces and the real-window inventory (DESIGN.md "Window inventory").
@MainActor
public protocol WindowInventoryProvider: AnyObject {
    /// The Space currently shown on the main display, or nil if it cannot be determined.
    func currentSpace() -> SpaceInfo?
    /// Every real window on every Space (inventory filter applied, own pid dropped).
    /// `order` must be the front-to-back index within each window's Space.
    func allWindows() -> [WindowInfo]
    /// Ids of every Space in Mission Control order (left to right, full-screen Spaces included).
    func spaceOrder() -> [SpaceID]
    /// Rule 17: windows without a stage on every desktop, the current one first: real windows
    /// of apps that are not regular ones (Sidestage's own included) and floating panels of any
    /// app. Empty on a full-screen Space.
    func looseWindows() -> [WindowInfo]
}

extension WindowInventoryProvider {
    public func looseWindows() -> [WindowInfo] { [] }
}

/// Stage membership from the WindowManager AX tree (DESIGN.md "Stage membership").
@MainActor
public protocol StageReader: AnyObject {
    /// Whether Stage Manager is on; nil when unreadable.
    var isStageManagerEnabled: Bool? { get }
    /// Window ids of each parked stage AX lists for the current Space (visible ones only).
    func parkedStages() -> [[WindowID]]
    /// Window ids of the active stage: on-screen current-Space windows not in any AX stage.
    /// Empty when there is no active stage. `parked` is the result of `parkedStages()`.
    /// Without Stage Manager (rule 3a): the on-screen windows of the frontmost app.
    func activeStage(
        currentSpaceWindows: [WindowInfo], parked: [[WindowID]], stageManagerEnabled: Bool
    ) -> [WindowID]
}

/// System front-to-back application order.
@MainActor
public protocol FrontOrderSource: AnyObject {
    /// App ids, frontmost first.
    func frontToBackAppIDs() -> [AppID]
}

/// Brings a window and its stage to the front (DESIGN.md "Activation").
@MainActor
public protocol WindowActivator: AnyObject {
    /// Activates the window; returns true when the app was verified frontmost afterwards.
    func activate(windowID: WindowID, appID: AppID) async -> Bool
}

/// Native App Exposé (DESIGN.md "App Exposé").
@MainActor
public protocol ExposeTrigger: AnyObject {
    /// Shows App Exposé for the app. Returns false when the Dock item or action is missing.
    @discardableResult
    func showExpose(for appID: AppID) -> Bool
}

/// Events that should cause a fresh snapshot.
public enum WorkspaceEvent: Sendable, Hashable {
    case activeSpaceChanged
    case applicationLaunched(AppID)
    case applicationTerminated(AppID)
    case applicationActivated(AppID)
    /// Windows were created, destroyed, moved, minimized or restored.
    case windowsChanged
    /// Stage Manager reported a stage change (AX notification).
    case stagesChanged
}

/// Source of workspace events (NSWorkspace notifications, AX observers).
@MainActor
public protocol WorkspaceEventSource: AnyObject {
    /// Starts delivering events on the main actor. Calling `start` again replaces the handler.
    func start(_ handler: @escaping @MainActor (WorkspaceEvent) -> Void)
    /// Stops delivering events. Idempotent.
    func stop()
}

/// Which apps hold the microphone (rule 25): per-process audio input, each process mapped to
/// the regular app it belongs to.
@MainActor
public protocol MicrophoneUsageSource: AnyObject {
    /// Starts delivering the set of app ids currently holding the microphone: once on start
    /// (synchronously, possibly empty), then whenever the set changes. Calling `start` again
    /// replaces the handler.
    func start(_ handler: @escaping @MainActor (Set<AppID>) -> Void)
    /// Stops delivering. Idempotent.
    func stop()
}

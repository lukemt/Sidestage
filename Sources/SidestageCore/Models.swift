// Shared value types of SidestageCore. Vocabulary follows DESIGN.md ("Vocabulary").

/// CoreGraphics window number of a real app window (see DESIGN.md "Window").
public typealias WindowID = UInt32

/// Bundle identifier of an application, e.g. `com.google.Chrome`.
/// Invariant: never contains `+` (that character separates app ids in an `ItemKey`).
public typealias AppID = String

/// Managed Space identifier as reported by the window server.
public typealias SpaceID = UInt64

/// Kind of a Space.
public enum SpaceKind: String, Sendable, Hashable, Codable, CaseIterable {
    /// A normal desktop Space (Stage Manager works here).
    case user
    /// A full-screen app Space (`type == 4`). The strip shows nothing here (rule 13).
    case fullscreen
}

/// One real app window, as delivered by the system layer's inventory.
///
/// Invariants:
/// - `id` is unique within one `SystemSnapshot`.
/// - `order` is the front-to-back index within the window's own Space: 0 is frontmost,
///   larger is further back. Values are only comparable between windows of the same Space.
public struct WindowInfo: Sendable, Hashable, Codable, Identifiable {
    public var id: WindowID
    public var appID: AppID
    /// Localized app display name (for UI and window lists only; never used for identity).
    public var appName: String
    public var spaceID: SpaceID
    public var spaceKind: SpaceKind
    /// Front-to-back index within `spaceID`; 0 = frontmost.
    public var order: Int
    public var isMinimized: Bool
    /// 1-based desktop number of `spaceID` among user Spaces, when the system layer knows it.
    public var spaceIndex: Int?
    /// Cached window title (AX), when known.
    public var title: String?

    public init(
        id: WindowID,
        appID: AppID,
        appName: String,
        spaceID: SpaceID,
        spaceKind: SpaceKind = .user,
        order: Int,
        isMinimized: Bool = false,
        spaceIndex: Int? = nil,
        title: String? = nil
    ) {
        self.spaceIndex = spaceIndex
        self.title = title
        self.id = id
        self.appID = appID
        self.appName = appName
        self.spaceID = spaceID
        self.spaceKind = spaceKind
        self.order = order
        self.isMinimized = isMinimized
    }
}

extension WindowInfo {
    /// Chooser label: the cached title, else "App — Full screen" / "App — Desktop n" (DESIGN.md "Window titles").
    public var chooserLabel: String {
        if let title, title.contains(where: { !$0.isWhitespace }) { return title }
        if spaceKind == .fullscreen { return "\(appName) — Full screen" }
        if let spaceIndex { return "\(appName) — Desktop \(spaceIndex)" }
        return appName
    }
}

/// Identity of an item: the sorted, de-duplicated set of its app ids joined with `+`,
/// e.g. `com.google.Chrome` or `com.apple.iCal+com.microsoft.Outlook`.
/// Used for pins, ordering and animation (DESIGN.md "Item key").
///
/// Invariant: `rawValue` is always normalized — components sorted ascending (String `<`),
/// duplicates and empty components removed. Two keys are equal iff their app sets are equal.
public struct ItemKey: RawRepresentable, Sendable, Hashable, Comparable, Codable,
    CustomStringConvertible
{
    public let rawValue: String

    /// Builds the key for an app set. Order and duplicates in `appIDs` do not matter.
    public init<S: Sequence>(appIDs: S) where S.Element == AppID {
        let parts = Set(appIDs.filter { !$0.isEmpty }).sorted()
        self.rawValue = parts.joined(separator: "+")
    }

    /// Parses (and normalizes) a stored key string.
    public init(rawValue: String) {
        self.init(appIDs: rawValue.split(separator: "+").map(String.init))
    }

    /// Single-app key.
    public init(_ appID: AppID) {
        self.init(appIDs: [appID])
    }

    /// The app ids of the key, sorted ascending. Empty only for the empty key.
    public var appIDs: [AppID] {
        rawValue.isEmpty ? [] : rawValue.split(separator: "+").map(String.init)
    }

    public var description: String { rawValue }

    public static func < (lhs: ItemKey, rhs: ItemKey) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(rawValue: try container.decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

extension ItemKey {
    /// Prefix of the app id given to an app without a bundle identifier (`pid:<n>`). Such an
    /// id is only good for as long as the process runs.
    public static let transientAppPrefix = "pid:"

    /// One of the apps has an id that does not outlive its process, so the key is not worth
    /// remembering once its item has gone.
    public var isTransient: Bool {
        appIDs.contains { $0.hasPrefix(Self.transientAppPrefix) }
    }
}

/// What a pin guarantees for an item key (rule 11). A pin says nothing about the place.
public enum PinLevel: String, Sendable, Hashable, Codable, CaseIterable {
    /// "Keep in Strip": never hidden.
    case small
    /// "Keep Large": never small or hidden.
    case large
}

/// How an item is drawn (rule 9a).
public enum ItemSize: Sendable, Hashable {
    case large
    case small
    case hidden
}

extension ItemKey: CodingKeyRepresentable {
    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    public var codingKey: any CodingKey { Key(stringValue: rawValue) }

    public init?<T: CodingKey>(codingKey: T) {
        self.init(rawValue: codingKey.stringValue)
    }
}

/// A resolved stage: a set of windows Stage Manager shows together (always one Space).
///
/// Invariants:
/// - `windowIDs` is non-empty, has no duplicates, and is sorted front-to-back
///   (ascending `WindowInfo.order`, ties by ascending id).
/// - In any `[StageGroup]` produced by the core, no window id appears in two stages and
///   at most one stage has `isActive == true`.
public struct StageGroup: Sendable, Hashable, Codable {
    public var windowIDs: [WindowID]
    /// True for the stage Stage Manager currently shows in the centre (rule 1).
    public var isActive: Bool

    public init(windowIDs: [WindowID], isActive: Bool = false) {
        self.windowIDs = windowIDs
        self.isActive = isActive
    }
}

/// A one-or-more-icon item built from stages with an identical app set (rules 4-7).
///
/// Invariants:
/// - `key == ItemKey(appIDs: appIDs)`.
/// - `appIDs` is non-empty, unique, ordered by window recency, most recent first (rule 5).
/// - `stages` is ordered most recent first (the stage holding the frontmost window first);
///   each stage obeys the `StageGroup` invariants. `stages` is empty only for an item whose
///   windows are all on other Spaces (rule 12).
/// - `isActive` is true iff one of `stages` is active (rule 7).
public struct AppGroupItem: Sendable, Hashable, Codable, Identifiable {
    public var key: ItemKey
    public var appIDs: [AppID]
    public var stages: [StageGroup]
    public var isActive: Bool
    /// Rule 6: more than one stage on its Space, or (for items of other Spaces) more than one
    /// window there. With other Spaces hidden, also a single-app item whose app has windows
    /// elsewhere.
    public var hasMultiWindowLook: Bool
    /// Rule 6a: how many windows the multi-window look stands for (0 when it does not apply).
    public var multiWindowCount: Int = 0
    /// For an item of another Space (`stages` empty): its windows there, most relevant first.
    /// Empty for current-Space items.
    public var elsewhereWindowIDs: [WindowID]
    /// Rule 9: the desktop the item stands for. The same app has an item on every desktop
    /// where it has windows; nil for items not tied to one desktop.
    public var spaceID: SpaceID?

    public var id: ItemKey { key }

    public init(
        key: ItemKey,
        appIDs: [AppID],
        stages: [StageGroup],
        isActive: Bool,
        hasMultiWindowLook: Bool,
        elsewhereWindowIDs: [WindowID] = [],
        spaceID: SpaceID? = nil
    ) {
        self.spaceID = spaceID
        self.elsewhereWindowIDs = elsewhereWindowIDs
        self.key = key
        self.appIDs = appIDs
        self.stages = stages
        self.isActive = isActive
        self.hasMultiWindowLook = hasMultiWindowLook
    }
}

/// Rule 17: the windows of one app that has no stage, as one ghost item beside the strip.
///
/// Invariant: `windowIDs` is non-empty, front to back.
public struct LooseWindowItem: Sendable, Hashable, Codable, Identifiable {
    public var appID: AppID
    public var appName: String
    public var windowIDs: [WindowID]

    /// `"loose:" + appID`; never collides with a `StripItem.id`.
    public var id: String { "loose:" + appID }

    public init(appID: AppID, appName: String, windowIDs: [WindowID]) {
        self.appID = appID
        self.appName = appName
        self.windowIDs = windowIDs
    }
}

/// Rule 18: one full-screen window, drawn as an item of its own at the place of its Space.
public struct FullScreenItem: Sendable, Hashable, Codable, Identifiable {
    public var windowID: WindowID
    public var appID: AppID
    public var appName: String
    public var spaceID: SpaceID
    /// Cached window title, when known.
    public var title: String?

    /// `"fullscreen:" + windowID`; never collides with another `StripItem.id`.
    public var id: String { "fullscreen:\(windowID)" }

    public init(windowID: WindowID, appID: AppID, appName: String, spaceID: SpaceID, title: String? = nil) {
        self.windowID = windowID
        self.appID = appID
        self.appName = appName
        self.spaceID = spaceID
        self.title = title
    }
}

/// Rule 22: an app with a `keep` or `top` status and no window, drawn as its icon in the live
/// section.
public struct StatusItem: Sendable, Hashable, Codable, Identifiable {
    public var appID: AppID
    /// Localized app name when the core knows one (from a loose window); may be empty.
    public var appName: String

    /// `"status:" + appID`; never collides with another `StripItem.id`.
    public var id: String { "status:" + appID }

    public init(appID: AppID, appName: String = "") {
        self.appID = appID
        self.appName = appName
    }
}

/// Something the strip draws. Separators, buttons and widgets will be added as further cases
/// (DESIGN.md "Later"). Switch with a `default` branch in UI.
public enum StripItem: Sendable, Hashable, Identifiable {
    case appGroup(AppGroupItem)
    case fullScreen(FullScreenItem)
    case status(StatusItem)

    /// Stable identity for diffing/animation. For `.appGroup` it is `"app:" + key.rawValue`,
    /// plus `"@" + spaceID` for an item tied to a desktop, in every section, so an item moving
    /// into or out of the live section animates and stays itself across desktop switches.
    public var id: String {
        switch self {
        case .appGroup(let item): "app:" + item.key.rawValue + (item.spaceID.map { "@\($0)" } ?? "")
        case .fullScreen(let item): item.id
        case .status(let item): item.id
        }
    }

    /// The app group, if this item is one.
    public var appGroup: AppGroupItem? {
        if case .appGroup(let item) = self { return item }
        return nil
    }

    /// The full-screen window item, if this item is one.
    public var fullScreen: FullScreenItem? {
        if case .fullScreen(let item) = self { return item }
        return nil
    }

    /// The status item (rule 22), if this item is one.
    public var statusItem: StatusItem? {
        if case .status(let item) = self { return item }
        return nil
    }
}

/// The composed strip: live section on top, then one group per desktop (rules 9, 10, 20).
///
/// Invariants:
/// - No item id appears twice across live and pinned. An item key appears at most once per
///   desktop.
/// - `pinned` holds the desktop groups: each group's pinned items, then its other items (ids in
///   `unpinned`), of which at most `max(0, settings.maxRecent)` have no `keep` (or higher)
///   status (rule 21).
/// - Full-screen window items (rule 18) are in `pinned` or `live` only, never in a group with
///   app items. Status items (rule 22) are in `live` only.
public struct Strip: Sendable, Hashable {
    /// Rule 20: items of apps with a `top` status and status items (rule 22), oldest status
    /// first. Above the pinned part, separated by the section gap.
    public var live: [StripItem]
    /// Rule 9: the desktop groups, one after the other.
    public var pinned: [StripItem]
    /// Rule 9: indices in `pinned` where the group of another Space begins. Ascending, never 0.
    /// Full-screen window items of neighbouring Spaces share one group.
    public var pinnedGroupStarts: [Int]
    /// Rule 10: ids of the items in `pinned` that are not pinned (each desktop's recency tail).
    public var unpinned: Set<String>
    /// Rule 17: one item per app with loose windows, the app with the front window first.
    /// Drawn outside the strip proper; not part of `allItems`.
    public var loose: [LooseWindowItem]
    /// Rule 9a: ids of the items drawn small (runs of at least two idle items within the pinned
    /// part or the recency tail of one desktop group). A subset of the ids in `pinned`; empty
    /// when `shrinkIdlePins` is off.
    public var smallItems: Set<String>

    public init(
        live: [StripItem] = [],
        pinned: [StripItem] = [], pinnedGroupStarts: [Int] = [],
        loose: [LooseWindowItem] = [], smallItems: Set<String> = [], unpinned: Set<String> = []
    ) {
        self.unpinned = unpinned
        self.smallItems = smallItems
        self.live = live
        self.loose = loose
        self.pinned = pinned
        self.pinnedGroupStarts = pinnedGroupStarts
    }

    /// Bounds in `pinned` of the Space group that holds `index`.
    public func pinnedGroupRange(containing index: Int) -> Range<Int> {
        let lower = pinnedGroupStarts.last { $0 <= index } ?? 0
        let upper = pinnedGroupStarts.first { $0 > index } ?? pinned.count
        return lower..<upper
    }

    public static let empty = Strip()

    public var isEmpty: Bool { live.isEmpty && pinned.isEmpty && loose.isEmpty }

    /// The pinned items of every desktop group (and full-screen items), in strip order.
    public var pinnedItems: [StripItem] { pinned.filter { !unpinned.contains($0.id) } }
    /// Every desktop group's recency tail (rule 10), in strip order.
    public var tailItems: [StripItem] { pinned.filter { unpinned.contains($0.id) } }

    /// Live items, then the desktop groups.
    public var allItems: [StripItem] { live + pinned }
}

/// What a click on an item should do (rules 14-16). Executed by the system layer.
public enum ClickAction: Sendable, Hashable {
    /// Nothing to do (already active, or nothing left to act on).
    case none
    /// Bring this window (and therefore its stage) to the front.
    case activateWindow(WindowID)
    /// Open native App Exposé (`AXShowExpose` on its Dock item) for this app.
    case nativeExpose(AppID)
    /// Show Sidestage's own chooser listing these windows of the app. `windows` is non-empty.
    case windowList(appID: AppID, windows: [WindowInfo])
}

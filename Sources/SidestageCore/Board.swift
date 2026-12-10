/// Rule 29: the board, every window of every Space at once. One column per Space, each with
/// the windows whose item the strip draws and, below the line, those whose item is hidden.
public struct Board: Sendable, Hashable {
    public struct Column: Sendable, Hashable, Identifiable {
        public var spaceID: SpaceID
        public var kind: SpaceKind
        /// 1-based number of a desktop; nil for a full-screen Space.
        public var desktopNumber: Int?
        public var isCurrent: Bool
        /// Above the line: windows whose item is drawn, in the fixed order (rule 11).
        public var shown: [WindowInfo]
        /// Below the line: windows whose item is hidden (rule 9a), in the fixed order.
        public var hidden: [WindowInfo]

        public var id: SpaceID { spaceID }

        public init(
            spaceID: SpaceID, kind: SpaceKind = .user, desktopNumber: Int? = nil, isCurrent: Bool = false,
            shown: [WindowInfo] = [], hidden: [WindowInfo] = []
        ) {
            self.spaceID = spaceID
            self.kind = kind
            self.desktopNumber = desktopNumber
            self.isCurrent = isCurrent
            self.shown = shown
            self.hidden = hidden
        }
    }

    /// The Spaces in Mission Control order; a desktop without windows has a column too.
    public var columns: [Column]
    /// The apps with a window in a column. Every other app belongs to the third area.
    public var appsWithWindows: Set<AppID>

    public init(columns: [Column] = [], appsWithWindows: Set<AppID> = []) {
        self.columns = columns
        self.appsWithWindows = appsWithWindows
    }

    public static let empty = Board()
}

public enum BoardBuilder {
    /// Builds the board from what the engine made of `snapshot` (the snapshot it was given).
    ///
    /// A window follows the item that stands for it: an item of the current Space for the
    /// windows of its stages, an item of another Space for its windows there; any other window
    /// (a minimized one beside visible windows of its app, say) the item of its app. A
    /// full-screen window that is an item of its own (rule 18) is never hidden. Loose windows
    /// (rule 17) are above the line while the strip shows loose items, after the app windows.
    ///
    /// `order` is the fixed order (rule 11): within a band the windows stand by the place of
    /// their item, the windows of one item together, front to back.
    public static func build(
        output: StripEngine.Output, snapshot: SystemSnapshot, settings: SidestageSettings,
        order: [ItemKey]
    ) -> Board {
        let grouped = settings.groupByDesktop
        let here = snapshot.currentSpaceID
        var itemOf: [WindowID: (id: String, key: ItemKey)] = [:]
        for item in output.items {
            let id = StripItem.appGroupID(key: item.key, space: grouped ? here : nil)
            for window in item.stages.flatMap(\.windowIDs) where itemOf[window] == nil {
                itemOf[window] = (id, item.key)
            }
        }
        for item in output.elsewhere {
            let id = StripItem.appGroupID(key: item.key, space: grouped ? item.spaceID : nil)
            for window in item.elsewhereWindowIDs where itemOf[window] == nil {
                itemOf[window] = (id, item.key)
            }
        }
        let hiddenIDs = Set(output.strip.hidden)
        var place: [ItemKey: Int] = [:]
        for (index, key) in order.enumerated() where place[key] == nil { place[key] = index }

        struct Entry {
            var window: WindowInfo
            var isHidden: Bool
            var rank: (Int, ItemKey, Int, Int, WindowID)
        }
        var entries: [SpaceID: [Entry]] = [:]
        var seen = Set<WindowID>()
        for window in snapshot.windows where !window.appID.isEmpty && seen.insert(window.id).inserted {
            let own = settings.showFullScreenWindows && window.spaceKind == .fullscreen
            let key = own ? ItemKey(window.appID) : itemOf[window.id]?.key ?? ItemKey(window.appID)
            let id = own
                ? "fullscreen:\(window.id)"
                : itemOf[window.id]?.id
                    ?? StripItem.appGroupID(key: key, space: grouped ? window.spaceID : nil)
            entries[window.spaceID, default: []].append(
                Entry(
                    window: window, isHidden: hiddenIDs.contains(id),
                    rank: (0, key, place[key] ?? Int.max, window.order, window.id)))
        }
        for window in snapshot.looseWindows where !window.appID.isEmpty && seen.insert(window.id).inserted {
            entries[window.spaceID, default: []].append(
                Entry(
                    window: window, isHidden: !settings.showLooseWindows,
                    rank: (1, ItemKey(window.appID), 0, window.order, window.id)))
        }
        func precedes(_ a: Entry, _ b: Entry) -> Bool {
            // Loose windows last; then the place of the item, keys without a place by key.
            (a.rank.0, a.rank.2, a.rank.1, a.rank.3, a.rank.4) < (b.rank.0, b.rank.2, b.rank.1, b.rank.3, b.rank.4)
        }

        // The Spaces: Mission Control order, then any Space a window names besides.
        var spaces = [SpaceID]()
        var known = Set<SpaceID>()
        for space in snapshot.spaceOrder where known.insert(space).inserted { spaces.append(space) }
        if known.insert(here).inserted, here != 0 { spaces.append(here) }
        for space in entries.keys.sorted() where known.insert(space).inserted { spaces.append(space) }

        var desktops = 0
        let columns = spaces.map { space -> Board.Column in
            let all = (entries[space] ?? []).sorted(by: precedes)
            let fullScreen = snapshot.fullScreenSpaces.contains(space)
                || all.contains { $0.window.spaceKind == .fullscreen }
                || (space == here && snapshot.currentSpaceIsFullScreen)
            if !fullScreen { desktops += 1 }
            return Board.Column(
                spaceID: space, kind: fullScreen ? .fullscreen : .user,
                desktopNumber: fullScreen ? nil : desktops, isCurrent: space == here,
                shown: all.filter { !$0.isHidden }.map(\.window),
                hidden: all.filter(\.isHidden).map(\.window))
        }
        return Board(columns: columns, appsWithWindows: Set(entries.values.flatMap { $0.map(\.window.appID) }))
    }
}

/// An item key on one desktop (rule 8).
public struct PlacedKey: Sendable, Hashable, Codable {
    public var key: ItemKey
    public var space: SpaceID
    public init(key: ItemKey, space: SpaceID) {
        self.key = key
        self.space = space
    }
}

/// Rule 8: each time the active item changes (or the same item becomes active on
/// another desktop) that placed item gets the next value of a counter.
public struct PlacedRecency: Sendable, Hashable {
    public private(set) var counter: UInt64 = 0
    public private(set) var stamps: [PlacedKey: UInt64] = [:]
    public private(set) var lastActive: PlacedKey?
    public init() {}

    /// Call once per snapshot with the active item on the current desktop (nil when none).
    /// Returns true if a new stamp was issued.
    @discardableResult
    public mutating func observe(active: PlacedKey?) -> Bool {
        let isNew = active != nil && active != lastActive
        lastActive = active
        guard isNew, let active else { return false }
        counter += 1
        stamps[active] = counter
        return true
    }

    /// Drops every stamp whose key contains an app with no window left.
    public mutating func retain(apps liveApps: Set<AppID>) {
        stamps = stamps.filter { $0.key.key.appIDs.allSatisfy(liveApps.contains) }
        if let last = lastActive, !last.key.appIDs.allSatisfy(liveApps.contains) { lastActive = nil }
    }
}

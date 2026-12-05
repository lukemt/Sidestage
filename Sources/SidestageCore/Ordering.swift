/// Recency counter (DESIGN.md rule 8, the stamp half). Ordering items by stamp is `StripComposer`'s job.
public struct RecencyTracker: Sendable, Hashable, Codable {
    public private(set) var counter: UInt64
    public private(set) var stamps: [ItemKey: UInt64]
    public private(set) var lastActiveKey: ItemKey?
    public init() { counter = 0; stamps = [:]; lastActiveKey = nil }

    /// Call once per snapshot with the key of the active item (nil when none). Returns true if a new stamp was issued.
    @discardableResult
    public mutating func observe(activeKey: ItemKey?) -> Bool {
        let isNewStage = activeKey != nil && activeKey != lastActiveKey
        lastActiveKey = activeKey
        guard isNewStage, let activeKey else { return false }
        counter += 1
        stamps[activeKey] = counter
        return true
    }

    public func stamp(for key: ItemKey) -> UInt64? {
        stamps[key]
    }

    /// Drops every stamp whose key contains an app that is not live (no window in the snapshot),
    /// so the tracker cannot grow without bound and relaunched apps start unstamped.
    public mutating func retain(apps liveApps: Set<AppID>) {
        retain { key in key.appIDs.allSatisfy(liveApps.contains) }
    }

    public mutating func retain(where isLive: (ItemKey) -> Bool) {
        stamps = stamps.filter { isLive($0.key) }
        if let last = lastActiveKey, !isLive(last) { lastActiveKey = nil }
    }

    public mutating func forget(_ key: ItemKey) {
        stamps.removeValue(forKey: key)
        if lastActiveKey == key { lastActiveKey = nil }
    }
}

/// An item key on one desktop (rule 8 per desktop, rule 10).
public struct PlacedKey: Sendable, Hashable, Codable {
    public var key: ItemKey
    public var space: SpaceID
    public init(key: ItemKey, space: SpaceID) {
        self.key = key
        self.space = space
    }
}

/// Rule 8 per desktop: each time the active item changes (or the same item becomes active on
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

/// Fractional ranks of pinned items (DESIGN.md rule 11). Lower rank sits higher in the strip.
///
/// Invariants (kept by every operation):
/// - `ranks` is sorted by (rank ascending, key ascending), keys are unique, ranks are finite,
///   and consecutive ranks are strictly increasing.
public struct RankStore: Sendable, Hashable, Codable {
    public static let step: Double = 1.0
    public static let minimumGap: Double = 1.0 / 1_048_576
    public private(set) var ranks: [PinnedRank]
    public init() { ranks = [] }

    /// Normalizes arbitrary input: drops non-finite ranks, keeps the lowest rank of duplicate keys,
    /// sorts, and renumbers when two entries share a rank.
    public init(ranks: [PinnedRank]) {
        var best: [ItemKey: Double] = [:]
        for entry in ranks where entry.rank.isFinite {
            if let current = best[entry.key], current <= entry.rank { continue }
            best[entry.key] = entry.rank
        }
        var normalized = best.map { PinnedRank(key: $0.key, rank: $0.value) }
        normalized.sort { lhs, rhs in
            lhs.rank != rhs.rank ? lhs.rank < rhs.rank : lhs.key < rhs.key
        }
        self.ranks = normalized
        if zip(normalized, normalized.dropFirst()).contains(where: { $1.rank <= $0.rank }) {
            renumber()
        }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(ranks: try container.decode([PinnedRank].self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(ranks)
    }

    public var orderedKeys: [ItemKey] { ranks.map(\.key) }

    public var count: Int { ranks.count }

    public func contains(_ key: ItemKey) -> Bool {
        index(of: key) != nil
    }

    public func rank(of key: ItemKey) -> Double? {
        ranks.first { $0.key == key }?.rank
    }

    public func index(of key: ItemKey) -> Int? {
        ranks.firstIndex { $0.key == key }
    }

    /// Pins (or moves, if already pinned) `key` so that it ends up at `index` in orderedKeys; nil appends.
    public mutating func pin(_ key: ItemKey, at index: Int? = nil) {
        var list = ranks.filter { $0.key != key }
        let target = min(max(index ?? list.count, 0), list.count)
        var rank = Self.insertionRank(in: list, at: target)
        if rank == nil {
            list = Self.renumbered(list)
            rank = Self.insertionRank(in: list, at: target)
        }
        guard let newRank = rank else { return }
        list.insert(PinnedRank(key: key, rank: newRank), at: target)
        ranks = list
    }

    public mutating func unpin(_ key: ItemKey) {
        ranks.removeAll { $0.key == key }
    }

    public mutating func move(_ key: ItemKey, to index: Int) {
        guard contains(key) else { return }
        pin(key, at: index)
    }

    public mutating func renumber() {
        ranks = Self.renumbered(ranks)
    }

    /// Rank that places a new entry at `index` in `list`, or nil when the precision is exhausted.
    private static func insertionRank(in list: [PinnedRank], at index: Int) -> Double? {
        let lower = index > 0 ? list[index - 1].rank : nil
        let upper = index < list.count ? list[index].rank : nil
        switch (lower, upper) {
        case (nil, nil):
            return Self.step
        case (nil, let b?):
            let candidate = b - Self.step
            return candidate.isFinite && candidate < b ? candidate : nil
        case (let a?, nil):
            let candidate = a + Self.step
            return candidate.isFinite && candidate > a ? candidate : nil
        case (let a?, let b?):
            guard b - a > Self.minimumGap else { return nil }
            let midpoint = a + (b - a) / 2
            return a < midpoint && midpoint < b ? midpoint : nil
        }
    }

    /// Same order, ranks `step * (i + 1)`.
    private static func renumbered(_ list: [PinnedRank]) -> [PinnedRank] {
        list.enumerated().map { offset, entry in
            PinnedRank(key: entry.key, rank: Self.step * Double(offset + 1))
        }
    }
}

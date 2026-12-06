/// Rule 9a: which items are large, small or hidden. The place of an item plays no part.
public enum Sizing {
    /// One item in the recency order, with what it is guaranteed whatever its rank:
    /// `.large` = always large, `.small` = never hidden, `.hidden` = nothing.
    public struct Entry: Sendable, Hashable {
        public var id: String
        public var floor: ItemSize

        public init(id: String, floor: ItemSize = .hidden) {
            self.id = id
            self.floor = floor
        }
    }

    /// The size of every entry of `ranked` (most recently used first; an id listed twice
    /// counts once, at its first place).
    ///
    /// `largeCount` items are large: first the ones that must be, then the most recent of the
    /// others. The next `smallCount` are small: first the ones that must not be hidden, then
    /// the most recent of the rest. Everything else is hidden. Guaranteed items use up places,
    /// so they push the least recent ones out; more guaranteed items than places all keep
    /// their guarantee.
    public static func sizes(ranked: [Entry], largeCount: Int, smallCount: Int) -> [String: ItemSize] {
        var seen = Set<String>()
        let entries = ranked.filter { seen.insert($0.id).inserted }
        var result: [String: ItemSize] = [:]

        var largeLeft = max(0, largeCount) - entries.count { $0.floor == .large }
        var rest: [Entry] = []
        for entry in entries {
            if entry.floor == .large {
                result[entry.id] = .large
            } else if largeLeft > 0 {
                result[entry.id] = .large
                largeLeft -= 1
            } else {
                rest.append(entry)
            }
        }
        var smallLeft = max(0, smallCount) - rest.count { $0.floor == .small }
        for entry in rest {
            if entry.floor == .small {
                result[entry.id] = .small
            } else if smallLeft > 0 {
                result[entry.id] = .small
                smallLeft -= 1
            } else {
                result[entry.id] = .hidden
            }
        }
        return result
    }
}

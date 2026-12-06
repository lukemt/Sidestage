/// The fixed order of the strip (rule 11): one list of item keys. A key keeps its place for
/// good; only the user moves it. These are the few list operations that rule needs.
public enum ItemOrder {
    /// A stored list made usable: no empty key, no key twice (the first wins), no transient key.
    public static func normalized(_ keys: [ItemKey]) -> [ItemKey] {
        var seen = Set<ItemKey>()
        return keys.filter { !$0.rawValue.isEmpty && !$0.isTransient && seen.insert($0).inserted }
    }

    /// `order` with the keys of `seen` that it lacks. Known keys never move.
    ///
    /// A new single-app key goes to the end, the frontmost app first (`frontOrder`, then by
    /// key). A new multi-app key goes directly after the highest-placed of its apps, so a
    /// stage of two apps shows next to one of them; at the end when none has a place.
    /// Transient keys that are no longer seen are dropped. Returns `order` unchanged when
    /// there is nothing to do.
    public static func merging(seen: [ItemKey], into order: [ItemKey], frontOrder: [AppID]) -> [ItemKey] {
        let seenSet = Set(seen)
        var result = order.filter { !$0.isTransient || seenSet.contains($0) }
        var known = Set(result)
        let unseen = seenSet.filter { !$0.rawValue.isEmpty && !known.contains($0) }
        guard !unseen.isEmpty || result.count != order.count else { return order }

        var frontRank: [AppID: Int] = [:]
        for (index, app) in frontOrder.enumerated() where frontRank[app] == nil { frontRank[app] = index }
        func rank(_ key: ItemKey) -> Int { key.appIDs.map { frontRank[$0] ?? Int.max }.min() ?? Int.max }

        let single = unseen.filter { $0.appIDs.count == 1 }.sorted { (rank($0), $0) < (rank($1), $1) }
        result += single
        known.formUnion(single)
        // Descending, so that several keys inserted after the same app end up ascending.
        for key in unseen.filter({ $0.appIDs.count > 1 }).sorted(by: >) {
            let anchor = key.appIDs.compactMap { result.firstIndex(of: ItemKey($0)) }.min()
            result.insert(key, at: anchor.map { $0 + 1 } ?? result.count)
        }
        return result
    }

    /// `order` followed by the apps of the Dock that have no place yet, in Dock order.
    public static func seeded(_ order: [ItemKey], dock: [AppID]) -> [ItemKey] {
        normalized(order + dock.map { ItemKey($0) })
    }

    /// `order` with `key` directly after `anchor`. Unchanged when `anchor` is not in the list
    /// or is the key itself.
    public static func moving(_ key: ItemKey, after anchor: ItemKey, in order: [ItemKey]) -> [ItemKey] {
        moving(key, to: anchor, offset: 1, in: order)
    }

    /// `order` with `key` directly before `anchor`.
    public static func moving(_ key: ItemKey, before anchor: ItemKey, in order: [ItemKey]) -> [ItemKey] {
        moving(key, to: anchor, offset: 0, in: order)
    }

    private static func moving(_ key: ItemKey, to anchor: ItemKey, offset: Int, in order: [ItemKey]) -> [ItemKey] {
        guard key != anchor else { return order }
        var result = order.filter { $0 != key }
        guard let index = result.firstIndex(of: anchor) else { return order }
        result.insert(key, at: index + offset)
        return result
    }
}

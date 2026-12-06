/// Rule 9a: where the small items of one group stand. Small items take half a line, so two
/// share one; this decides which two and where their line goes.
public enum SmallPlacement {
    /// The lines of a group whose items, in their fixed order, are small or not (`small[i]`).
    /// Each line holds the index of one large item, or of one or two small items (left, right).
    ///
    /// Large items keep their order and never move. The small items are paired in order (first
    /// with second, third with fourth; an odd last one stays alone). A pair's line stands in
    /// the middle of the large items between its two members: after half of them, rounded
    /// down. So each small item crosses as few large ones as possible:
    /// order 1 2 3 4 with 2 and 4 small gives `1, [2 4], 3`; with 1 and 4 small `2, [1 4], 3`.
    public static func lines(small: [Bool]) -> [[Int]] {
        let large = small.indices.filter { !small[$0] }
        let smalls = small.indices.filter { small[$0] }
        /// Large items before index `i`.
        func largeBefore(_ i: Int) -> Int { large.count { $0 < i } }

        // slots[n]: the small lines standing directly before the n-th large item (the last
        // slot: after all of them).
        var slots = [[[Int]]](repeating: [], count: large.count + 1)
        var index = 0
        while index < smalls.count {
            let first = smalls[index]
            if index + 1 < smalls.count {
                let second = smalls[index + 1]
                let before = largeBefore(first)
                slots[before + (largeBefore(second) - before) / 2].append([first, second])
            } else {
                slots[largeBefore(first)].append([first])
            }
            index += 2
        }
        var result: [[Int]] = []
        for slot in slots.indices {
            result += slots[slot]
            if slot < large.count { result.append([large[slot]]) }
        }
        return result
    }
}

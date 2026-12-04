/// Resolves the stages of the current Space (DESIGN.md "Stages (current Space)", rules 1-3).
///
/// Stateful: it remembers which stage each window was last seen in, so that windows Stage
/// Manager does not list (overflow stages, or windows that were parked elsewhere) keep their
/// grouping. Memory is pruned only for windows that are gone from the inventory; windows on
/// other Spaces are kept so the user can switch back.
public struct StageTracker: Sendable, Hashable {
    /// Window id -> remembered stage token. Windows sharing a token were seen in one stage.
    private var memory: [WindowID: UInt64] = [:]
    /// Next token to hand out for a stage seen in an authoritative (AX or active) list.
    private var nextToken: UInt64 = 0
    /// Token of the stage last seen active on each Space.
    private var lastActive: [SpaceID: UInt64] = [:]

    public init() {}

    /// Applies rules 1-3 to the snapshot, updates the remembered membership, returns the stages of the current Space.
    public mutating func update(with snapshot: SystemSnapshot) -> [StageGroup] {
        // Step 1: forget windows that no longer exist anywhere. Windows on other Spaces stay.
        let existing = Set(snapshot.windows.map(\.id))
        memory = memory.filter { existing.contains($0.key) }

        // Step 2 (rule 13): a full-screen Space has no stages. Its window is the active one;
        // the memory stays as it was.
        guard !snapshot.currentSpaceIsFullScreen else {
            var seen = Set<WindowID>()
            let ids = snapshot.windows
                .filter { $0.spaceID == snapshot.currentSpaceID && !$0.isMinimized }
                .sorted { ($0.order, $0.id) < ($1.order, $1.id) }
                .compactMap { seen.insert($0.id).inserted ? $0.id : nil }
            return ids.isEmpty ? [] : [StageGroup(windowIDs: ids, isActive: true)]
        }

        // Step 3: current-Space windows by id, first occurrence wins.
        var cur: [WindowID: WindowInfo] = [:]
        for window in snapshot.windows where window.spaceID == snapshot.currentSpaceID {
            if cur[window.id] == nil { cur[window.id] = window }
        }

        // Rule 3a: without Stage Manager each app is one group and the memory stays as it was,
        // ready for when Stage Manager comes back.
        guard snapshot.stageManagerEnabled else {
            return Self.perAppGroups(cur, active: Set(snapshot.activeStage))
        }

        // Step 4 (rule 1): authoritative lists, active stage first so it wins overlaps.
        var claimed: Set<WindowID> = []
        var groups: [(ids: [WindowID], isActive: Bool)] = []
        let authoritative: [(ids: [WindowID], isActive: Bool)] =
            [(snapshot.activeStage, true)] + snapshot.axStages.map { ($0, false) }
        for (list, isActive) in authoritative {
            var kept: [WindowID] = []
            for id in list where cur[id] != nil && !claimed.contains(id) {
                claimed.insert(id)
                kept.append(id)
            }
            guard !kept.isEmpty else { continue }
            let token = nextToken
            nextToken &+= 1
            for id in kept { memory[id] = token }
            if isActive { lastActive[snapshot.currentSpaceID] = token }
            groups.append((kept, isActive))
        }

        // Steps 5 and 6 (rules 2 and 3) for every unclaimed current-Space window.
        // Minimized windows take part in rule 2 (so a restored window rejoins its stage) but
        // are not started as new per-app stages by rule 3.
        var byToken: [UInt64: [WindowID]] = [:]
        var byApp: [AppID: [WindowID]] = [:]
        for (id, window) in cur where !claimed.contains(id) {
            if let token = memory[id] {
                byToken[token, default: []].append(id)
            } else if !window.isMinimized {
                byApp[window.appID, default: []].append(id)
            }
        }
        for ids in byToken.values { groups.append((ids, false)) }
        for ids in byApp.values { groups.append((ids, false)) }

        // Step 7: minimized windows leave the output; drop groups that become empty.
        // Step 8: sort inside groups and sort groups by their frontmost window.
        func frontKey(_ id: WindowID) -> (Int, WindowID) {
            (cur[id]?.order ?? Int.max, id)
        }
        var result: [StageGroup] = []
        for (ids, isActive) in groups {
            let visible = ids
                .filter { cur[$0]?.isMinimized == false }
                .sorted { frontKey($0) < frontKey($1) }
            guard !visible.isEmpty else { continue }
            result.append(StageGroup(windowIDs: visible, isActive: isActive))
        }
        result.sort { frontKey($0.windowIDs[0]) < frontKey($1.windowIDs[0]) }
        return result
    }

    /// Rule 3a: one group per app of the non-minimized windows, front-to-back inside and between
    /// groups; the group holding a window of `active` is the active one.
    private static func perAppGroups(
        _ cur: [WindowID: WindowInfo], active: Set<WindowID>
    ) -> [StageGroup] {
        var byApp: [AppID: [WindowInfo]] = [:]
        for window in cur.values where !window.isMinimized {
            byApp[window.appID, default: []].append(window)
        }
        return byApp.values
            .map { $0.sorted { ($0.order, $0.id) < ($1.order, $1.id) } }
            .sorted { ($0[0].order, $0[0].id) < ($1[0].order, $1[0].id) }
            .map { windows in
                StageGroup(
                    windowIDs: windows.map(\.id),
                    isActive: windows.contains { active.contains($0.id) })
            }
    }

    /// Remembered stages on other user Spaces: windows last seen together in one stage and
    /// still together on one Space. Only groups of two or more windows; each sorted
    /// front-to-back. Spaces not visited since launch have no remembered stages.
    public func rememberedStagesElsewhere(in snapshot: SystemSnapshot) -> [[WindowID]] {
        // Rule 3a: without Stage Manager there are no stages anywhere.
        guard snapshot.stageManagerEnabled else { return [] }
        struct Slot: Hashable { var token: UInt64; var space: SpaceID }
        var bySlot: [Slot: [WindowInfo]] = [:]
        var seen = Set<WindowID>()
        for window in snapshot.windows
        where window.spaceID != snapshot.currentSpaceID && window.spaceKind == .user
            && !window.isMinimized && seen.insert(window.id).inserted
        {
            guard let token = memory[window.id] else { continue }
            bySlot[Slot(token: token, space: window.spaceID), default: []].append(window)
        }
        return bySlot.values
            .filter { $0.count > 1 }
            .map { $0.sorted { ($0.order, $0.id) < ($1.order, $1.id) }.map(\.id) }
            .sorted { $0[0] < $1[0] }
    }

    /// The stages this tracker remembers for the snapshot's current Space, ignoring what the
    /// snapshot itself reports. `activeHint` names a window whose stage should be the active one;
    /// otherwise the stage last seen active on that Space is. Nil when nothing is remembered.
    public func rememberedStages(
        for snapshot: SystemSnapshot, activeHint: WindowID? = nil
    ) -> (active: [WindowID], parked: [[WindowID]])? {
        var byToken: [UInt64: [WindowInfo]] = [:]
        for window in snapshot.currentSpaceWindows where !window.isMinimized {
            if let token = memory[window.id] { byToken[token, default: []].append(window) }
        }
        guard !byToken.isEmpty else { return nil }
        let activeToken = activeHint.flatMap { memory[$0] }.flatMap { byToken[$0] == nil ? nil : $0 }
            ?? lastActive[snapshot.currentSpaceID]
        func ids(_ windows: [WindowInfo]) -> [WindowID] {
            windows.sorted { ($0.order, $0.id) < ($1.order, $1.id) }.map(\.id)
        }
        var active: [WindowID] = []
        var parked: [[WindowID]] = []
        for (token, windows) in byToken {
            if token == activeToken { active = ids(windows) } else { parked.append(ids(windows)) }
        }
        return (active, parked.sorted { $0[0] < $1[0] })
    }

    /// True when the snapshot's active stage holds windows remembered in different stages.
    /// Stage Manager reports exactly that while it animates (no parked stages, every window on
    /// screen), so such a reading needs confirmation before it is believed.
    public func mergesRememberedStages(_ snapshot: SystemSnapshot) -> Bool {
        guard snapshot.stageManagerEnabled else { return false }
        return Set(snapshot.activeStage.compactMap { memory[$0] }).count > 1
    }

    /// Number of window ids that currently have a remembered stage (diagnostics/tests).
    public var rememberedWindowCount: Int { memory.count }

    /// Forgets all remembered membership.
    public mutating func reset() {
        memory = [:]
        lastActive = [:]
    }
}

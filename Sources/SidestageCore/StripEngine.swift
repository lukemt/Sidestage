/// Wires the rules together: stage tracking, item building, recency stamping (rule 8) and strip
/// composition. The system layer calls `update` once per snapshot.
public struct StripEngine: Sendable, Hashable {
    public var tracker: StageTracker
    public var recency: RecencyTracker
    /// Rule 8 per desktop: orders each desktop's recency tail (rule 10).
    public var placedRecency = PlacedRecency()

    public init(tracker: StageTracker = StageTracker(), recency: RecencyTracker = RecencyTracker()) {
        self.tracker = tracker
        self.recency = recency
    }

    public struct Output: Sendable, Hashable {
        public var items: [AppGroupItem]
        public var strip: Strip
        /// The snapshot the app items were built from: the given one, without the full-screen
        /// windows when those are items of their own (rule 18). Clicks resolve against it.
        public var itemSnapshot: SystemSnapshot
    }

    /// Order matters: the active item is stamped before composing so it is first in the same pass.
    /// Pinned order comes from `settings.pinnedRanks`. `statuses` are the resolved app statuses
    /// (`StatusBook.resolved()`, rule 19) that fill the live section (rules 20-22).
    ///
    /// Running it again with an unchanged snapshot (when only a status changed) is safe: no
    /// recency stamp is issued and the remembered stages keep their grouping.
    public mutating func update(
        snapshot full: SystemSnapshot, settings: SidestageSettings,
        statuses: [AppID: AppStatus] = [:]
    ) -> Output {
        let stages = tracker.update(with: full)
        // Rule 18: full-screen windows that are items of their own are no app windows.
        let own = settings.showFullScreenWindows
        let snapshot = own ? full.withoutFullScreenWindows() : full
        let items = ItemBuilder.build(stages: stages, snapshot: snapshot)
        let liveApps = Set(full.windows.map(\.appID))
        recency.retain(apps: liveApps)
        placedRecency.retain(apps: liveApps)
        let activeKey = snapshot.currentSpaceIsFullScreen ? nil : items.first(where: \.isActive)?.key
        recency.observe(activeKey: activeKey)
        placedRecency.observe(active: activeKey.map { PlacedKey(key: $0, space: full.currentSpaceID) })
        let strip = StripComposer.compose(
            items: items, snapshot: snapshot,
            recencyStamps: recency.stamps,
            pinnedKeys: RankStore(ranks: settings.pinnedRanks).orderedKeys,
            settings: settings,
            elsewhereStages: tracker.rememberedStagesElsewhere(in: snapshot),
            fullScreenWindows: own ? full.fullScreenWindows : [],
            statuses: settings.callsAtTop ? statuses : Self.demotingCalls(statuses),
            placedStamps: placedRecency.stamps)
        return Output(items: items, strip: strip, itemSnapshot: snapshot)
    }

    /// Rule 25 with `callsAtTop` off: a `call` status asking for the top is placed as `keep`,
    /// whoever set it (the microphone detector, or a helper through the API).
    public static func demotingCalls(_ statuses: [AppID: AppStatus]) -> [AppID: AppStatus] {
        statuses.mapValues { status in
            guard status.state == "call", status.prominence == .top else { return status }
            var kept = status
            kept.prominence = .keep
            return kept
        }
    }
}

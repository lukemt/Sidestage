/// Wires the rules together: stage tracking, item building, recency stamping (rule 8) and strip
/// composition. The system layer calls `update` once per snapshot.
public struct StripEngine: Sendable, Hashable {
    public var tracker: StageTracker
    public var recency: RecencyTracker

    public init(tracker: StageTracker = StageTracker(), recency: RecencyTracker = RecencyTracker()) {
        self.tracker = tracker
        self.recency = recency
    }

    public struct Output: Sendable, Hashable {
        public var items: [AppGroupItem]
        public var strip: Strip
    }

    /// Order matters: the active item is stamped before composing so it is first in the same pass.
    /// Pinned order comes from `settings.pinnedRanks`.
    public mutating func update(snapshot: SystemSnapshot, settings: SidestageSettings) -> Output {
        let stages = tracker.update(with: snapshot)
        let items = ItemBuilder.build(stages: stages, snapshot: snapshot)
        recency.retain(apps: Set(snapshot.windows.map(\.appID)))
        let activeKey = snapshot.currentSpaceIsFullScreen ? nil : items.first(where: \.isActive)?.key
        recency.observe(activeKey: activeKey)
        let strip = StripComposer.compose(
            items: items, snapshot: snapshot,
            recencyStamps: recency.stamps,
            pinnedKeys: RankStore(ranks: settings.pinnedRanks).orderedKeys,
            settings: settings,
            elsewhereStages: tracker.rememberedStagesElsewhere(in: snapshot))
        return Output(items: items, strip: strip)
    }
}
